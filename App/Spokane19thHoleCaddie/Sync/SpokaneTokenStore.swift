import Foundation
#if canImport(Security)
import Security
#endif

/// Holds the API bearer token. On a phone this is the Keychain; tests use the in-memory one.
protocol SpokaneTokenStore: Sendable {
    func token() -> String?
    func save(_ token: String)
    func clear()
}

final class InMemoryTokenStore: SpokaneTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    init(token: String? = nil) {
        value = token
    }

    func token() -> String? { lock.withLock { value } }
    func save(_ token: String) { lock.withLock { value = token } }
    func clear() { lock.withLock { value = nil } }
}

#if canImport(Security)
/// The token lives in the Keychain, readable after the first unlock, never synced to iCloud or backed up to a new device.
struct KeychainTokenStore: SpokaneTokenStore {
    let service: String
    private let account = "api-session-token"

    init(service: String = "com.openscaffoldlabs.spokanegolf.api") {
        self.service = service
    }

    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func token() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func save(_ token: String) {
        clear()
        var item = baseQuery
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }
}
#endif
