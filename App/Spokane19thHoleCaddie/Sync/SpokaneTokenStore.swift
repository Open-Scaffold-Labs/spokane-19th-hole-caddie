import Foundation
#if canImport(Security)
import Security
#endif

/// Who is signed in on this phone: the bearer token plus the golfer and tenant it belongs to.
struct SpokaneStoredSession: Codable, Equatable, Sendable {
    let token: String
    let golferId: String
    let tenantId: String
}

/// Holds the API session and any sign-out the server has not confirmed yet. On a phone this is the Keychain; tests use
/// the in-memory one. Tokens are secrets: nothing here logs or prints them.
protocol SpokaneTokenStore: Sendable {
    func session() -> SpokaneStoredSession?
    func save(_ session: SpokaneStoredSession)
    func clear()
    /// Tokens of sessions the golfer signed out of locally but the server has not confirmed revoking.
    func pendingRevocations() -> [String]
    /// Must really persist (or throw): the caller clears the active session only after this succeeds.
    func addPendingRevocation(_ token: String) throws
    func removePendingRevocation(_ token: String)
}

enum SpokaneTokenStoreError: Error, Equatable, Sendable {
    case couldNotSave
}

extension SpokaneTokenStore {
    func token() -> String? { session()?.token }
}

final class InMemoryTokenStore: SpokaneTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SpokaneStoredSession?
    private var pending: [String] = []

    init(session: SpokaneStoredSession? = nil) {
        stored = session
    }

    func session() -> SpokaneStoredSession? { lock.withLock { stored } }
    func save(_ session: SpokaneStoredSession) { lock.withLock { stored = session } }
    func clear() { lock.withLock { stored = nil } }
    func pendingRevocations() -> [String] { lock.withLock { pending } }
    func addPendingRevocation(_ token: String) throws { lock.withLock { if !pending.contains(token) { pending.append(token) } } }
    func removePendingRevocation(_ token: String) { lock.withLock { pending.removeAll { $0 == token } } }
}

#if canImport(Security)
/// The session and the pending revocations live in the Keychain, readable after the first unlock, never synced to
/// iCloud or backed up to a new device.
struct KeychainTokenStore: SpokaneTokenStore {
    let service: String

    init(service: String = "com.openscaffoldlabs.spokanegolf.api") {
        self.service = service
    }

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    private func read(_ account: String) -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    @discardableResult
    private func write(_ account: String, _ data: Data) -> Bool {
        SecItemDelete(query(account) as CFDictionary)
        var item = query(account)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func session() -> SpokaneStoredSession? {
        read("api-session").flatMap { try? JSONDecoder().decode(SpokaneStoredSession.self, from: $0) }
    }

    func save(_ session: SpokaneStoredSession) {
        if let data = try? JSONEncoder().encode(session) { write("api-session", data) }
    }

    func clear() {
        SecItemDelete(query("api-session") as CFDictionary)
    }

    func pendingRevocations() -> [String] {
        read("api-pending-revocations").flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
    }

    private func savePending(_ tokens: [String]) throws {
        if tokens.isEmpty {
            SecItemDelete(query("api-pending-revocations") as CFDictionary)
        } else {
            guard let data = try? JSONEncoder().encode(tokens), write("api-pending-revocations", data) else { throw SpokaneTokenStoreError.couldNotSave }
        }
    }

    func addPendingRevocation(_ token: String) throws {
        var tokens = pendingRevocations()
        if !tokens.contains(token) { tokens.append(token) }
        try savePending(tokens)
    }

    func removePendingRevocation(_ token: String) {
        try? savePending(pendingRevocations().filter { $0 != token })
    }
}
#endif
