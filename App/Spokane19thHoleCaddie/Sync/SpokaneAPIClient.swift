import Foundation
import SpokaneGolfCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// The only place in the app that talks to the network (guardrail: URLSession and URLRequest live in this folder only).
// async/await over URLSession, Bearer token, JSON in and out, using the wire models in SpokaneGolfCore/Sync.

/// What a request can run into, with a plain sentence for each.
enum SpokaneAPIError: Error, Equatable, Sendable {
    /// No `SpokaneAPIBaseURL` is set: this build is local only.
    case notConfigured
    case notSignedIn
    /// No connection, or the server could not be reached.
    case offline
    case server(status: Int, code: String, message: String)
    case invalidResponse
    case unsupportedSchema(Int)

    var message: String {
        switch self {
        case .notConfigured: return "Sharing is not turned on in this version of the app."
        case .notSignedIn: return "Sign in to share scores."
        case .offline: return "No connection right now. Your scores are saved and will go up when you are back online."
        case let .server(_, _, message): return message
        case .invalidResponse: return "The server sent something the app could not read. Try again in a moment."
        case .unsupportedSchema: return "This version of the app is out of step with the server. Update the app and try again."
        }
    }

    /// True when retrying the same request can never work (the server understood it and said no). 401, 408, 429 and 5xx
    /// are not permanent: the golfer may sign in again, or the server may recover.
    var isPermanentRejection: Bool {
        if case let .server(status, _, _) = self { return (400..<500).contains(status) && ![401, 408, 429].contains(status) }
        return false
    }
}

/// A request in plain terms, so everything outside this file (and the tests) never touches URL loading types.
struct SpokaneHTTPRequest: Equatable, Sendable {
    let method: String
    let url: URL
    let headers: [String: String]
    let body: Data?
}

struct SpokaneHTTPResponse: Sendable {
    let status: Int
    let body: Data
}

/// The server could not be reached: no connection, a timeout, a DNS failure. Thrown by a transport, read as "offline".
enum SpokaneTransportFailure: Error, Equatable, Sendable {
    case unreachable
}

/// One round trip. A protocol so tests can script the server.
protocol SpokaneHTTPTransport: Sendable {
    func send(_ request: SpokaneHTTPRequest) async throws -> SpokaneHTTPResponse
}

struct URLSessionTransport: SpokaneHTTPTransport {
    private let session: URLSession

    /// An ephemeral session: nothing the API sends is written to a disk cache or a cookie jar.
    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 30
            configuration.httpCookieStorage = nil
            self.session = URLSession(configuration: configuration)
        }
    }

    func send(_ request: SpokaneHTTPRequest) async throws -> SpokaneHTTPResponse {
        var urlRequest = URLRequest(url: request.url, timeoutInterval: 15)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        urlRequest.httpShouldHandleCookies = false
        for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }
        do {
            let (data, response) = try await session.data(for: urlRequest)
            guard let http = response as? HTTPURLResponse else { throw SpokaneAPIError.invalidResponse }
            return SpokaneHTTPResponse(status: http.statusCode, body: data)
        } catch let error as URLError where error.code != .cancelled && error.code != .badURL {
            throw SpokaneTransportFailure.unreachable
        }
    }
}

final class SpokaneAPIClient: Sendable {
    private let configuration: SpokaneAPIConfiguration
    private let transport: SpokaneHTTPTransport
    private let tokens: SpokaneTokenStore

    init(configuration: SpokaneAPIConfiguration, tokens: SpokaneTokenStore, transport: SpokaneHTTPTransport = URLSessionTransport()) {
        self.configuration = configuration
        self.tokens = tokens
        self.transport = transport
    }

    var isSignedIn: Bool { tokens.session() != nil }

    /// The golfer and tenant the stored session belongs to.
    var identity: (golferId: String, tenantId: String)? {
        tokens.session().map { ($0.golferId, $0.tenantId) }
    }

    /// The link friends open to join an outing: this server's address, /join/, and the code. The web page there
    /// reads the code from the address, so the link works on any phone, app or no app.
    func joinLink(forCode code: String) -> URL? {
        configuration.joinLink(forCode: code)
    }

    private func store(_ session: SyncAuthSession) {
        tokens.save(SpokaneStoredSession(token: session.token, golferId: session.golferId, tenantId: session.tenantId))
    }

    // MARK: Accounts

    func register(_ request: SyncRegisterRequest) async throws -> SyncAuthSession {
        let session: SyncAuthSession = try await send("POST", "/api/v1/auth/register", body: request, authorized: false).data
        store(session)
        return session
    }

    func login(_ request: SyncLoginRequest) async throws -> SyncAuthSession {
        let session: SyncAuthSession = try await send("POST", "/api/v1/auth/login", body: request, authorized: false).data
        store(session)
        return session
    }

    /// What `logout()` managed to do. The phone is always signed out locally; these say what happened to the server side.
    struct LogoutOutcome: Equatable, Sendable {
        /// The server confirmed the session is revoked.
        let serverRevoked: Bool
        /// False only when the server could not be told AND the token could not be saved for a later retry (a Keychain
        /// failure). The session may stay valid on the server until it expires, and the golfer should be told.
        let revocationSaved: Bool
    }

    /// Signs out. The pending revocation is saved BEFORE the active session is cleared, so quitting or crashing in
    /// between cannot lose the token. If saving fails the session is still cleared locally and the revocation is
    /// attempted at once; the outcome says whether the token ended up safe. The server is told right away, and when it
    /// cannot be (offline) `retryPendingRevocations()` tells it later.
    @discardableResult
    func logout() async -> LogoutOutcome {
        guard let token = tokens.token() else { return LogoutOutcome(serverRevoked: true, revocationSaved: true) }
        var saved = true
        do {
            try tokens.addPendingRevocation(token)
        } catch {
            saved = false
        }
        tokens.clear()
        let revoked = await revoke(token)
        return LogoutOutcome(serverRevoked: revoked, revocationSaved: saved || revoked)
    }

    /// Tries again to revoke every token the server has not confirmed. Returns how many are still waiting.
    @discardableResult
    func retryPendingRevocations() async -> Int {
        for token in tokens.pendingRevocations() {
            let confirmed = await revoke(token)
            if !confirmed { break }
        }
        return tokens.pendingRevocations().count
    }

    var pendingRevocationCount: Int { tokens.pendingRevocations().count }

    /// Revokes one token with its own Authorization header. Success, or a 401 (already dead), clears the pending record.
    private func revoke(_ token: String) async -> Bool {
        do {
            let _: SpokaneSyncEnvelope<SyncSignOutResult> = try await send("POST", "/api/v1/auth/logout", body: Optional<SyncSignOutResult>.none, authorized: true, bearer: token)
            tokens.removePendingRevocation(token)
            return true
        } catch let error as SpokaneAPIError {
            if case .server(401, _, _) = error {
                tokens.removePendingRevocation(token)
                return true
            }
            return false
        } catch {
            return false
        }
    }

    func me() async throws -> SyncMe {
        try await send("GET", "/api/v1/auth/me", body: Optional<SyncMe>.none, authorized: true).data
    }

    // MARK: Profile and courses

    func profile() async throws -> SyncProfile {
        try await send("GET", "/api/v1/profile", body: Optional<SyncProfile>.none, authorized: true).data
    }

    func saveProfile(_ profile: SyncProfile) async throws -> SyncProfile {
        try await send("PUT", "/api/v1/profile", body: profile, authorized: true).data
    }

    func courses() async throws -> [SyncCourse] {
        let list: SyncCourseList = try await send("GET", "/api/v1/courses", body: Optional<SyncCourseList>.none, authorized: false).data
        return list.courses
    }

    // MARK: Outings

    func createOuting(course: SpokaneCourse) async throws -> SyncOutingView {
        try await send("POST", "/api/v1/outings", body: SyncCreateOutingRequest(courseSlug: course), authorized: true).data
    }

    func join(outingCode: OutingCode) async throws -> SyncOutingView {
        try await send("POST", try outingPath(outingCode, "/join"), body: Optional<SyncScoreRequest>.none, authorized: true).data
    }

    func outing(code: OutingCode) async throws -> SyncOutingView {
        try await send("GET", try outingPath(code, ""), body: Optional<SyncScoreRequest>.none, authorized: true).data
    }

    func putScore(code: OutingCode, _ score: SyncScoreRequest) async throws -> SyncOutingView {
        try await send("PUT", try outingPath(code, "/scores"), body: score, authorized: true).data
    }

    /// Clears a score: the server keeps it as a tombstone on the outing's record and stops counting it. Re-entering
    /// the hole restores it. A refused clear (someone else's score, or nothing to clear) comes back as a server error
    /// with the server's plain message.
    func clearScore(code: OutingCode, _ clear: SyncScoreClearRequest) async throws -> SyncOutingView {
        try await send("DELETE", try outingPath(code, "/scores"), body: clear, authorized: true).data
    }

    /// The stored session, read once. Callers that must send under one specific account take this snapshot (token,
    /// golfer and tenant together) and pass it to `putScore(code:_:using:)`, never re-reading the token later.
    func currentSession() -> SpokaneStoredSession? { tokens.session() }

    /// Sends a score with exactly this session's token, whatever the stored session is by the time the request goes out.
    func putScore(code: OutingCode, _ score: SyncScoreRequest, using session: SpokaneStoredSession) async throws -> SyncOutingView {
        try await send("PUT", try outingPath(code, "/scores"), body: score, authorized: true, bearer: session.token).data
    }

    func putGames(code: OutingCode, _ games: SyncGamesRequest) async throws -> SyncOutingView {
        try await send("PUT", try outingPath(code, "/games"), body: games, authorized: true).data
    }

    func finalize(code: OutingCode, voidGames: [GameKind]? = nil) async throws -> SyncOutingView {
        try await send("POST", try outingPath(code, "/finalize"), body: voidGames.map { SyncFinalizeRequest(voidGames: $0) }, authorized: true).data
    }

    // MARK: Plumbing

    private func outingPath(_ code: OutingCode, _ suffix: String) throws -> String {
        // The server needs the full 6-character code; OutingCode has already cleaned it to letters and digits.
        guard code.value.count == OutingCode.length else { throw SpokaneAPIError.invalidResponse }
        return "/api/v1/outings/\(code.value)\(suffix)"
    }

    // Internal (not private) so the course-survey calls in CourseSurveySync.swift — this same folder, same guardrail —
    // can ride the same request pipeline. Still invisible outside the app target.
    func send<Body: Encodable, Out: Codable & Equatable & Sendable>(
        _ method: String, _ path: String, body: Body?, authorized: Bool, bearer: String? = nil
    ) async throws -> SpokaneSyncEnvelope<Out> {
        guard let url = configuration.url(for: path) else { throw SpokaneAPIError.notConfigured }
        var headers = ["Accept": "application/json"]
        if authorized {
            guard let token = bearer ?? tokens.token() else { throw SpokaneAPIError.notSignedIn }
            headers["Authorization"] = "Bearer \(token)"
        }
        var payload: Data?
        if let body {
            payload = try SpokaneSync.encoder().encode(body)
            headers["Content-Type"] = "application/json"
        }

        let response: SpokaneHTTPResponse
        do {
            response = try await transport.send(SpokaneHTTPRequest(method: method, url: url, headers: headers, body: payload))
        } catch let error as SpokaneAPIError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch is SpokaneTransportFailure {
            throw SpokaneAPIError.offline
        } catch {
            throw SpokaneAPIError.invalidResponse
        }
        let data = response.body

        guard (200..<300).contains(response.status) else {
            // A rejected token is dead (sessions only end by expiring or signing out), so forget it.
            if response.status == 401 && authorized && (bearer ?? tokens.token()) == tokens.token() { tokens.clear() }
            if let failure = try? SpokaneSync.decoder().decode(SpokaneSyncErrorEnvelope.self, from: data) {
                throw SpokaneAPIError.server(status: response.status, code: failure.error.code, message: failure.error.message)
            }
            throw SpokaneAPIError.server(status: response.status, code: "unknown", message: "The server could not do that. Try again in a moment.")
        }
        guard let envelope = try? SpokaneSync.decoder().decode(SpokaneSyncEnvelope<Out>.self, from: data) else { throw SpokaneAPIError.invalidResponse }
        guard envelope.schemaVersion == SpokaneSync.schemaVersion else { throw SpokaneAPIError.unsupportedSchema(envelope.schemaVersion) }
        return envelope
    }
}
