import XCTest
import SpokaneGolfCore
@testable import Spokane19thHoleCaddie

/// Phase 0 sync: configuration, the API client and the offline-first coordinator, against a scripted server. No network.
/// scripts/sync-compile-check.sh also builds and runs this file on Linux against the real Sync sources.
final class SpokaneSyncTests: XCTestCase {
    // MARK: Scripted server

    /// Replies in order, one per request, and records every request it saw.
    final class ScriptedTransport: SpokaneHTTPTransport, @unchecked Sendable {
        enum Step {
            case reply(status: Int, body: String)
            case fail
        }

        private let lock = NSLock()
        private var steps: [Step]
        private(set) var requests: [SpokaneHTTPRequest] = []
        /// Runs at the moment a request goes out, after the client has built it: lets a test change the signed-in session mid-send.
        var onSend: (@Sendable (Int) -> Void)?

        init(_ steps: [Step]) { self.steps = steps }

        func send(_ request: SpokaneHTTPRequest) async throws -> SpokaneHTTPResponse {
            let count = lock.withLock { requests.count + 1 }
            onSend?(count)
            let step: Step = lock.withLock {
                requests.append(request)
                return steps.isEmpty ? .reply(status: 500, body: "{}") : steps.removeFirst()
            }
            switch step {
            case .fail: throw SpokaneTransportFailure.unreachable
            case let .reply(status, body): return SpokaneHTTPResponse(status: status, body: Data(body.utf8))
            }
        }
    }

    private let config = SpokaneAPIConfiguration(baseURLString: "https://api.example.org/")!
    private let token = String(repeating: "T", count: 43)
    private var mySession: SpokaneStoredSession { SpokaneStoredSession(token: token, golferId: "golfer-a", tenantId: "tenant-1") }

    private func envelope(_ data: String, code: String? = "K7M2PQ") -> String {
        #"{"schemaVersion":1,\#(code.map { #""outingCode":"\#($0)","# } ?? "")"data":\#(data)}"#
    }

    private func error(_ code: String, _ message: String) -> String {
        #"{"schemaVersion":1,"error":{"code":"\#(code)","message":"\#(message)"}}"#
    }

    private func makeClient(_ steps: [ScriptedTransport.Step], signedIn: Bool = true) -> (SpokaneAPIClient, ScriptedTransport, InMemoryTokenStore) {
        let transport = ScriptedTransport(steps)
        let tokens = InMemoryTokenStore(session: signedIn ? mySession : nil)
        return (SpokaneAPIClient(configuration: config, tokens: tokens, transport: transport), transport, tokens)
    }

    /// The outing JSON a score write returns (the shared fixture has the full shape; the client only needs it to decode).
    private var outingBody: String {
        envelope(#"{"outing":{"code":"K7M2PQ","courseSlug":"downriver","courseName":"Downriver","status":"open","scoringBasis":"gross-stroke-index-pending","scoringBasisLabel":"Gross (stroke index pending)","createdByGolferId":"g1","createdAt":"2026-12-13T18:00:00Z"},"players":[],"scores":[],"games":[],"leaderboard":[],"settlement":{"scoringBasis":"gross-stroke-index-pending","scoringBasisLabel":"Gross (stroke index pending)","fromSnapshot":false,"games":[],"netCents":[],"transfers":[]}}"#)
    }

    // MARK: Configuration

    func testNoBaseURLMeansNotConfigured() {
        XCTAssertNil(SpokaneAPIConfiguration(baseURLString: nil))
        XCTAssertNil(SpokaneAPIConfiguration(baseURLString: ""))
        XCTAssertNil(SpokaneAPIConfiguration(baseURLString: "   "))
    }

    func testOnlySafeBaseURLsAreAccepted() {
        XCTAssertEqual(SpokaneAPIConfiguration(baseURLString: "https://api.example.org/")?.baseURL.absoluteString, "https://api.example.org")
        XCTAssertEqual(SpokaneAPIConfiguration(baseURLString: "https://api.example.org/v1//")?.baseURL.absoluteString, "https://api.example.org/v1")
        XCTAssertEqual(SpokaneAPIConfiguration(baseURLString: "http://localhost:8787")?.baseURL.absoluteString, "http://localhost:8787")
        for bad in ["http://api.example.org", "ftp://api.example.org", "api.example.org", "https://user:pw@api.example.org", "https://api.example.org?x=1", "https://api.example.org#f", "https://"] {
            XCTAssertNil(SpokaneAPIConfiguration(baseURLString: bad), bad)
        }
    }

    /// Phase 10: the dev server on the same desk or LAN may be plain http; anything routable must be https.
    func testPrivateLANAddressesMayUsePlainHTTP() {
        XCTAssertEqual(SpokaneAPIConfiguration(baseURLString: "http://192.168.1.192:8787")?.baseURL.absoluteString, "http://192.168.1.192:8787")
        XCTAssertEqual(SpokaneAPIConfiguration(baseURLString: "http://10.0.0.5:8787")?.baseURL.absoluteString, "http://10.0.0.5:8787")
        XCTAssertEqual(SpokaneAPIConfiguration(baseURLString: "http://172.16.5.4:8787")?.baseURL.absoluteString, "http://172.16.5.4:8787")
        XCTAssertEqual(SpokaneAPIConfiguration(baseURLString: "http://172.31.255.255")?.baseURL.absoluteString, "http://172.31.255.255")
        XCTAssertEqual(SpokaneAPIConfiguration(baseURLString: "http://127.0.0.2:8787")?.baseURL.absoluteString, "http://127.0.0.2:8787")
        // Near-misses that must stay rejected: just outside 172.16/12, routable lookalikes, malformed quads.
        for bad in ["http://172.15.0.1", "http://172.32.0.1", "http://193.168.1.1", "http://192.168.1", "http://192.168.1.300", "http://192.168.001.1", "http://192.168.1.x"] {
            XCTAssertNil(SpokaneAPIConfiguration(baseURLString: bad), bad)
        }
        // The same LAN addresses over https are of course fine.
        XCTAssertNotNil(SpokaneAPIConfiguration(baseURLString: "https://192.168.1.192:8787"))
    }

    /// Phase 11: a Bonjour name survives DHCP renumbering, so it is the preferred dev-server address.
    func testBonjourLocalNamesMayUsePlainHTTP() {
        XCTAssertEqual(SpokaneAPIConfiguration(baseURLString: "http://dales-macbook-pro-2.local:8787")?.baseURL.absoluteString,
                       "http://dales-macbook-pro-2.local:8787")
        XCTAssertEqual(SpokaneAPIConfiguration(baseURLString: "http://SERVER.local")?.baseURL.absoluteString, "http://server.local")
        // Multi-label .local names are not a machine's advertised name; anything else ending differently is public.
        for bad in ["http://a.b.local", "http://.local", "http://example.localdomain", "http://example.locally.com"] {
            XCTAssertNil(SpokaneAPIConfiguration(baseURLString: bad), bad)
        }
        XCTAssertNotNil(SpokaneAPIConfiguration(baseURLString: "https://dales-macbook-pro-2.local:8787"))
    }

    func testShippedInfoPlistIsLocalOnly() {
        // Only meaningful inside the app's test bundle; the Linux harness has no Info.plist and skips it.
        guard let value = Bundle.main.object(forInfoDictionaryKey: SpokaneAPIConfiguration.infoPlistKey) as? String else { return }
        XCTAssertEqual(value, "")
        XCTAssertNil(SpokaneAPIConfiguration.fromBundle())
    }

    func testTheJoinLinkIsTheServerAddressPlusTheCode() {
        let config = SpokaneAPIConfiguration(baseURLString: "https://golf.example.com/")!
        XCTAssertEqual(config.joinLink(forCode: "K7M2PQ")?.absoluteString, "https://golf.example.com/join/K7M2PQ")
        let local = SpokaneAPIConfiguration(baseURLString: "http://localhost:8787")!
        XCTAssertEqual(local.joinLink(forCode: "K7M2PQ")?.absoluteString, "http://localhost:8787/join/K7M2PQ")
    }

    // MARK: Client

    func testRegisterStoresTheTokenAndSendsJSON() async throws {
        let (client, transport, tokens) = makeClient([.reply(status: 201, body: envelope(#"{"token":"\#(token)","expiresAt":"2027-01-12T18:00:00Z","golferId":"g1","tenantId":"t1"}"#, code: nil))], signedIn: false)
        let session = try await client.register(SyncRegisterRequest(email: "a@example.org", password: "long enough password", name: "Dale"))
        XCTAssertEqual(session.golferId, "g1")
        XCTAssertEqual(tokens.token(), token)
        XCTAssertEqual(tokens.session()?.golferId, "g1")
        XCTAssertEqual(tokens.session()?.tenantId, "t1")
        XCTAssertEqual(client.identity?.tenantId, "t1")
        XCTAssertTrue(client.isSignedIn)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url.absoluteString, "https://api.example.org/api/v1/auth/register")
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.headers["Content-Type"], "application/json")
        XCTAssertNil(request.headers["Authorization"], "registering sends no token")
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.body)) as? NSDictionary)
        XCTAssertEqual(sent["name"] as? String, "Dale")
    }

    func testAuthorizedCallsSendTheBearerToken() async throws {
        let (client, transport, _) = makeClient([.reply(status: 200, body: outingBody)])
        let view = try await client.putScore(code: XCTUnwrap(OutingCode("k7m-2pq")), SyncScoreRequest(hole: 4, strokes: 5))
        XCTAssertEqual(view.outing.code, "K7M2PQ")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.url.absoluteString, "https://api.example.org/api/v1/outings/K7M2PQ/scores")
        XCTAssertEqual(request.method, "PUT")
        XCTAssertEqual(request.headers["Authorization"], "Bearer \(token)")
    }

    func testClearScoreSendsADeleteWithTheHole() async throws {
        let (client, transport, _) = makeClient([.reply(status: 200, body: outingBody)])
        let view = try await client.clearScore(code: XCTUnwrap(OutingCode("K7M2PQ")), SyncScoreClearRequest(hole: 3))
        XCTAssertEqual(view.outing.code, "K7M2PQ")
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.method, "DELETE")
        XCTAssertEqual(request.url.absoluteString, "https://api.example.org/api/v1/outings/K7M2PQ/scores")
        XCTAssertEqual(request.headers["Authorization"], "Bearer \(token)")
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.body)) as? NSDictionary)
        XCTAssertEqual(sent, ["hole": 3])
    }

    func testSignedOutCallsFailBeforeAnyRequest() async throws {
        let (client, transport, _) = makeClient([], signedIn: false)
        do {
            _ = try await client.profile()
            XCTFail("expected notSignedIn")
        } catch {
            XCTAssertEqual(error as? SpokaneAPIError, .notSignedIn)
        }
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testServerErrorsCarryTheServersPlainMessage() async throws {
        let (client, _, _) = makeClient([.reply(status: 409, body: error("outing_final", "This outing is finished, so it can no longer change."))])
        do {
            _ = try await client.putScore(code: XCTUnwrap(OutingCode("K7M2PQ")), SyncScoreRequest(hole: 1, strokes: 4))
            XCTFail("expected a server error")
        } catch let failure as SpokaneAPIError {
            XCTAssertEqual(failure, .server(status: 409, code: "outing_final", message: "This outing is finished, so it can no longer change."))
            XCTAssertTrue(failure.isPermanentRejection)
        }
    }

    func testARejectedTokenIsForgotten() async throws {
        let (client, _, tokens) = makeClient([.reply(status: 401, body: error("unauthorized", "Please sign in again."))])
        do {
            _ = try await client.me()
            XCTFail("expected 401")
        } catch let failure as SpokaneAPIError {
            XCTAssertFalse(failure.isPermanentRejection, "a 401 means sign in again, not give up on the score")
        }
        XCTAssertNil(tokens.token())
    }

    func testAWrongPasswordDoesNotTouchAStoredToken() async throws {
        let (client, _, tokens) = makeClient([.reply(status: 401, body: error("unauthorized", "That email or password is incorrect."))])
        tokens.save(SpokaneStoredSession(token: "kept", golferId: "g", tenantId: "t"))
        do {
            _ = try await client.login(SyncLoginRequest(email: "a@example.org", password: "nope"))
            XCTFail("expected 401")
        } catch {}
        XCTAssertEqual(tokens.token(), "kept")
    }

    func testUnreachableServerReadsAsOffline() async throws {
        let (client, _, _) = makeClient([.fail])
        do {
            _ = try await client.me()
            XCTFail("expected offline")
        } catch {
            XCTAssertEqual(error as? SpokaneAPIError, .offline)
            XCTAssertFalse((error as? SpokaneAPIError)?.isPermanentRejection ?? true)
        }
    }

    func testAnUnknownSchemaVersionIsRefused() async throws {
        let (client, _, _) = makeClient([.reply(status: 200, body: #"{"schemaVersion":2,"data":{"signedOut":true}}"#)])
        do {
            _ = try await client.me()
            XCTFail("expected a schema error")
        } catch {
            XCTAssertNotNil(error as? SpokaneAPIError)
        }
    }

    func testLogoutForgetsTheSessionAtOnceAndKeepsAPendingRevocationWhenOffline() async throws {
        let (client, transport, tokens) = makeClient([.fail])
        let outcome = await client.logout()
        XCTAssertFalse(outcome.serverRevoked)
        XCTAssertTrue(outcome.revocationSaved)
        XCTAssertNil(tokens.session(), "local sign-out happens immediately")
        XCTAssertFalse(client.isSignedIn)
        XCTAssertEqual(tokens.pendingRevocations(), [token], "the token waits in the secure store to be revoked")
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(transport.requests.first?.headers["Authorization"], "Bearer \(token)")
    }

    func testPendingRevocationIsRetriedAndClearedOnceTheServerConfirms() async throws {
        let (client, transport, tokens) = makeClient([.fail, .fail, .reply(status: 200, body: envelope(#"{"signedOut":true}"#, code: nil))])
        await client.logout()
        let stillWaiting = await client.retryPendingRevocations()
        XCTAssertEqual(stillWaiting, 1, "still offline: kept")
        XCTAssertEqual(tokens.pendingRevocations(), [token])
        let left = await client.retryPendingRevocations()
        XCTAssertEqual(left, 0)
        XCTAssertTrue(tokens.pendingRevocations().isEmpty)
        XCTAssertEqual(transport.requests.last?.headers["Authorization"], "Bearer \(token)", "revokes the OLD token, not whoever is signed in now")
    }

    func testAnAlreadyDeadTokenCountsAsRevoked() async throws {
        let (client, _, tokens) = makeClient([.fail, .reply(status: 401, body: error("unauthorized", "Please sign in again."))])
        await client.logout()
        let left = await client.retryPendingRevocations()
        XCTAssertEqual(left, 0)
        XCTAssertTrue(tokens.pendingRevocations().isEmpty)
    }

    func testRevokingAnOldTokenNeverSignsOutTheNewSession() async throws {
        let (client, _, tokens) = makeClient([.fail, .reply(status: 401, body: error("unauthorized", "Please sign in again."))])
        await client.logout()
        tokens.save(SpokaneStoredSession(token: "new-token", golferId: "golfer-b", tenantId: "tenant-1"))
        await client.retryPendingRevocations()
        XCTAssertEqual(tokens.token(), "new-token")
    }

    func testAConfirmedLogoutLeavesNothingPending() async throws {
        let (client, _, tokens) = makeClient([.reply(status: 200, body: envelope(#"{"signedOut":true}"#, code: nil))])
        let outcome = await client.logout()
        XCTAssertTrue(outcome.serverRevoked)
        XCTAssertTrue(tokens.pendingRevocations().isEmpty)
        XCTAssertNil(tokens.session())
    }

    // MARK: Coordinator

    private func makeCoordinator(_ steps: [ScriptedTransport.Step], signedIn: Bool = true) -> (SpokaneSyncCoordinator, ScriptedTransport, InMemoryOutboxStore) {
        let (client, transport, _) = makeClient(steps, signedIn: signedIn)
        let store = InMemoryOutboxStore()
        return (SpokaneSyncCoordinator(client: client, store: store), transport, store)
    }

    func testUnconfiguredCoordinatorDoesNothingAndQueuesNothing() async throws {
        let store = InMemoryOutboxStore()
        let coordinator = SpokaneSyncCoordinator(client: nil, store: store)
        let report = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4)
        XCTAssertEqual(report.skipped, .notConfigured)
        XCTAssertEqual(report.sent, 0)
        let pending = await coordinator.pendingCount
        XCTAssertEqual(pending, 0)
        XCTAssertTrue(store.load().isEmpty)
        let flushed = await coordinator.flush()
        XCTAssertEqual(flushed.skipped, .notConfigured)
    }

    func testSignedOutCoordinatorSendsNothingAndQueuesNothing() async throws {
        let (coordinator, transport, store) = makeCoordinator([], signedIn: false)
        let report = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4)
        XCTAssertEqual(report.skipped, .signedOut)
        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertTrue(store.load().isEmpty)
    }

    func testAScoreIsSentRightAwayWhenOnline() async throws {
        let (coordinator, transport, store) = makeCoordinator([.reply(status: 200, body: outingBody)])
        let report = try await coordinator.queueScore(outingCode: "k7m-2pq", hole: 7, strokes: 5)
        XCTAssertEqual(report.sent, 1)
        XCTAssertEqual(report.remaining, 0)
        XCTAssertNil(report.skipped)
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertTrue(store.load().isEmpty)
    }

    func testOfflineScoresWaitInOrderThenGoUpWhenBackOnline() async throws {
        let (coordinator, transport, store) = makeCoordinator([
            .fail,
            .reply(status: 200, body: outingBody), .reply(status: 200, body: outingBody),
        ])
        let first = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4)
        XCTAssertEqual(first.skipped, .offline)
        XCTAssertEqual(first.remaining, 1)
        XCTAssertEqual(store.load().count, 1, "the queue is saved to disk before any send")
        // Hole 1 was in flight and failed; hole 2 arrives; both are still queued, hole 1 first.
        let second = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 2, strokes: 6)
        XCTAssertEqual(second.sent, 2)
        XCTAssertEqual(second.remaining, 0)
        let bodies = try transport.requests.dropFirst().map { try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap($0.body)) as? NSDictionary) }
        XCTAssertEqual(bodies.map { $0["hole"] as? Int }, [1, 2])
        XCTAssertTrue(store.load().isEmpty)
    }

    func testACorrectionWhileOfflineReplacesTheWaitingScore() async throws {
        let (coordinator, transport, _) = makeCoordinator([.fail, .fail, .reply(status: 200, body: outingBody)])
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 3, strokes: 7)
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 3, strokes: 5)
        let pendingBefore = await coordinator.pendingCount
        XCTAssertEqual(pendingBefore, 1)
        let report = await coordinator.flush()
        XCTAssertEqual(report.sent, 1)
        let last = try XCTUnwrap(transport.requests.last?.body)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: last) as? NSDictionary)?["strokes"] as? Int, 5)
    }

    func testAPermanentRefusalIsDroppedSoItCannotJamTheQueue() async throws {
        let (coordinator, _, store) = makeCoordinator([
            .fail,
            .reply(status: 409, body: error("outing_final", "This outing is finished, so it can no longer change.")),
            .reply(status: 200, body: outingBody),
        ])
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4)
        let report = try await coordinator.queueScore(outingCode: "ABC234", hole: 2, strokes: 5)
        XCTAssertEqual(report.dropped.count, 1)
        XCTAssertEqual(report.dropped.first?.message, "This outing is finished, so it can no longer change.")
        XCTAssertEqual(report.sent, 1, "the next score still goes")
        XCTAssertTrue(store.load().isEmpty)
    }

    func testAnExpiredSessionKeepsTheScoresAndStops() async throws {
        let (coordinator, _, store) = makeCoordinator([.reply(status: 401, body: error("unauthorized", "Please sign in again."))])
        let report = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4)
        XCTAssertEqual(report.sent, 0)
        XCTAssertEqual(report.skipped, .signedOut)
        XCTAssertEqual(store.load().count, 1, "nothing is lost; it goes up after the golfer signs in again")
    }

    func testAServerHiccupKeepsTheScoreForLater() async throws {
        let (coordinator, _, store) = makeCoordinator([.reply(status: 503, body: "{}")])
        let report = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4)
        XCTAssertEqual(report.dropped.count, 0)
        XCTAssertEqual(store.load().count, 1)
    }

    func testBadScoresAreRejectedLocallyAndNeverQueued() async throws {
        let (coordinator, transport, store) = makeCoordinator([])
        do {
            _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 21)
            XCTFail("strokes above 20 must be refused")
        } catch {
            XCTAssertEqual(error as? ScoreOutboxError, .invalidStrokes(21))
        }
        XCTAssertTrue(store.load().isEmpty)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testOutboxFileStoreSurvivesARelaunch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("spokane-outbox.json")
        let store = FileOutboxStore(url: url)
        XCTAssertTrue(store.load().isEmpty, "no file yet means an empty queue")
        var outbox = SpokaneScoreOutbox()
        try outbox.enqueue(outingCode: "K7M2PQ", hole: 5, strokes: 4, authorGolferId: "golfer-a", tenantId: "tenant-1")
        try store.save(outbox)
        XCTAssertEqual(FileOutboxStore(url: url).load().pending.map(\.hole), [5])
        try Data("not json".utf8).write(to: url)
        let damaged = FileOutboxStore(url: url).loadResult()
        XCTAssertTrue(damaged.outbox.isEmpty, "a damaged file never crashes the app")
        XCTAssertNotNil(damaged.problem)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "the unreadable file is not left where a save would overwrite it")
        let kept = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
        XCTAssertEqual(kept.filter { $0.contains("unreadable-") }.count, 1, "the original bytes are quarantined for support/recovery")
    }

    private struct TestStorageError: Error {}

    private final class FailingOutboxStore: SpokaneOutboxStore, @unchecked Sendable {
        private var stored: SpokaneScoreOutbox
        init(_ stored: SpokaneScoreOutbox = SpokaneScoreOutbox()) { self.stored = stored }
        func load() -> SpokaneScoreOutbox { stored }
        func save(_ outbox: SpokaneScoreOutbox) throws { throw TestStorageError() }
    }

    func testAFailedQueueSaveRollsBackTheInMemoryScore() async throws {
        let (client, _, _) = makeClient([], signedIn: true)
        let store = FailingOutboxStore()
        let coordinator = SpokaneSyncCoordinator(client: client, store: store)
        do {
            _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4)
            XCTFail("the failed save must be surfaced")
        } catch {}
        let pending = await coordinator.pendingCount
        XCTAssertEqual(pending, 0, "a score that never reached disk is not silently kept as queued")
        XCTAssertTrue(store.load().isEmpty)
    }

    func testAFailedSignOutDiscardKeepsTheScoresAndSaysSo() async throws {
        var outbox = SpokaneScoreOutbox()
        try outbox.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 4, authorGolferId: "golfer-a", tenantId: "tenant-1")
        let (client, _, _) = makeClient([.reply(status: 200, body: envelope(#"{"signedOut":true}"#, code: nil))])
        let store = FailingOutboxStore(outbox)
        let coordinator = SpokaneSyncCoordinator(client: client, store: store)
        let report = await coordinator.signOut()
        XCTAssertEqual(report.discardedScores, 0)
        XCTAssertFalse(report.discardedScoresSaved)
        XCTAssertTrue(report.serverRevoked)
        XCTAssertEqual(store.load().count, 1, "the score is not lost when the discard cannot be persisted")
    }

    // MARK: Account switching

    private func makeSharedCoordinator(_ steps: [ScriptedTransport.Step]) -> (SpokaneSyncCoordinator, ScriptedTransport, InMemoryOutboxStore, InMemoryTokenStore) {
        let transport = ScriptedTransport(steps)
        let tokens = InMemoryTokenStore(session: mySession)
        let store = InMemoryOutboxStore()
        let client = SpokaneAPIClient(configuration: config, tokens: tokens, transport: transport)
        return (SpokaneSyncCoordinator(client: client, store: store), transport, store, tokens)
    }

    private func golferB(tenant: String = "tenant-1") -> SpokaneStoredSession {
        SpokaneStoredSession(token: String(repeating: "B", count: 43), golferId: "golfer-b", tenantId: tenant)
    }

    func testAQueuedScoreIsStampedWithItsAuthorAndTenant() async throws {
        let (coordinator, _, store, _) = makeSharedCoordinator([.fail])
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4)
        let post = try XCTUnwrap(store.load().pending.first)
        XCTAssertEqual(post.authorGolferId, "golfer-a")
        XCTAssertEqual(post.tenantId, "tenant-1")
    }

    func testAnotherGolferSigningInNeverSendsTheFirstGolfersScores() async throws {
        let (coordinator, transport, store, tokens) = makeSharedCoordinator([.fail])
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4) // A, offline
        tokens.save(golferB()) // B signs in on the same phone without A signing out
        let report = await coordinator.flush()
        XCTAssertEqual(report.sent, 0)
        XCTAssertEqual(report.remaining, 0, "B has nothing queued")
        XCTAssertEqual(transport.requests.count, 1, "nothing was sent for B")
        XCTAssertEqual(store.load().count, 1, "A's score is still safely queued")
    }

    func testTheFirstGolfersScoresGoUpWhenTheyReturn() async throws {
        let (coordinator, transport, store, tokens) = makeSharedCoordinator([.fail, .reply(status: 200, body: outingBody)])
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4)
        tokens.save(golferB())
        _ = await coordinator.flush()
        tokens.save(mySession)
        let report = await coordinator.flush()
        XCTAssertEqual(report.sent, 1)
        XCTAssertEqual(transport.requests.last?.headers["Authorization"], "Bearer \(token)")
        XCTAssertTrue(store.load().isEmpty)
    }

    func testTheSameGolferIdOnAnotherTenantIsADifferentAccount() async throws {
        let (coordinator, transport, store, tokens) = makeSharedCoordinator([.fail])
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4)
        tokens.save(SpokaneStoredSession(token: String(repeating: "C", count: 43), golferId: "golfer-a", tenantId: "tenant-2"))
        let report = await coordinator.flush()
        XCTAssertEqual(report.sent, 0)
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(store.load().count, 1)
    }

    func testTwoGolfersQueueSideBySideAndEachSendsOnlyTheirOwn() async throws {
        let (coordinator, transport, store, tokens) = makeSharedCoordinator([.fail, .fail, .reply(status: 200, body: outingBody)])
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4) // A
        tokens.save(golferB())
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 6) // B, same hole, offline
        XCTAssertEqual(store.load().count, 2, "B's score did not replace A's")
        let report = await coordinator.flush()
        XCTAssertEqual(report.sent, 1)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(transport.requests.last?.body)) as? NSDictionary)
        XCTAssertEqual(body["strokes"] as? Int, 6)
        XCTAssertEqual(transport.requests.last?.headers["Authorization"], "Bearer \(String(repeating: "B", count: 43))")
        XCTAssertEqual(store.load().pending.map(\.authorGolferId), ["golfer-a"])
    }

    func testExplicitSignOutDiscardsOnlyThatGolfersScoresAndSaysHowMany() async throws {
        let (coordinator, _, store, tokens) = makeSharedCoordinator([.fail, .fail, .fail, .fail, .reply(status: 200, body: envelope(#"{"signedOut":true}"#, code: nil))])
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4)
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 2, strokes: 5)
        tokens.save(golferB())
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 6)
        tokens.save(mySession)
        let report = await coordinator.signOut()
        XCTAssertEqual(report.discardedScores, 2)
        XCTAssertNil(tokens.session())
        XCTAssertEqual(store.load().pending.map(\.authorGolferId), ["golfer-b"], "B's queue is untouched")
    }

    func testSignOutWhileOfflineStillSignsOutAndRevokesLater() async throws {
        let (coordinator, transport, _, tokens) = makeSharedCoordinator([.fail, .fail, .reply(status: 200, body: envelope(#"{"signedOut":true}"#, code: nil))])
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4)
        let report = await coordinator.signOut()
        XCTAssertEqual(report.discardedScores, 1)
        XCTAssertFalse(report.serverRevoked)
        XCTAssertNil(tokens.session())
        XCTAssertEqual(tokens.pendingRevocations(), [token])
        let flushed = await coordinator.flush() // back online: signed out, but the revocation still goes out
        XCTAssertEqual(flushed.skipped, .signedOut)
        XCTAssertTrue(tokens.pendingRevocations().isEmpty)
        XCTAssertEqual(transport.requests.last?.url.path, "/api/v1/auth/logout")
    }

    func testSignOutWithNothingQueuedReportsZero() async throws {
        let (coordinator, _, _, _) = makeSharedCoordinator([.reply(status: 200, body: envelope(#"{"signedOut":true}"#, code: nil))])
        let report = await coordinator.signOut()
        XCTAssertEqual(report.discardedScores, 0)
        XCTAssertTrue(report.serverRevoked)
    }

    // MARK: In-flight account switch

    func testASessionSwitchBetweenTheIdentityCheckAndTheSendNeverSendsTheScoreUnderTheNewAccount() async throws {
        let store = RecordingTokenStore(session: mySession)
        let transport = ScriptedTransport([.fail, .fail, .reply(status: 200, body: outingBody)])
        let client = SpokaneAPIClient(configuration: config, tokens: store, transport: transport)
        let outbox = InMemoryOutboxStore()
        let coordinator = SpokaneSyncCoordinator(client: client, store: outbox)
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4) // A, offline
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 2, strokes: 5) // A, still offline
        let b = golferB()
        // flush reads the session once to capture it and once more in its per-score identity check. Golfer B signs in
        // right after that second read, before the request is built: exactly the window the review described.
        store.switchSession(afterReads: 2, to: b)
        let report = await coordinator.flush()
        XCTAssertEqual(report.sent, 1, "A's first score went")
        for request in transport.requests { XCTAssertNotEqual(request.headers["Authorization"], "Bearer \(b.token)", "nothing is ever sent under B") }
        XCTAssertEqual(transport.requests.last?.headers["Authorization"], "Bearer \(token)", "sent with exactly the token captured with A's identity")
        XCTAssertEqual(report.skipped, .signedOut, "the pass stops once the golfer changed")
        XCTAssertEqual(outbox.load().pending.map(\.hole), [2], "A's second score stays queued for A")
        XCTAssertEqual(store.session()?.golferId, "golfer-b")
    }

    func testTheTokenIsCapturedWithTheIdentityNotReReadLater() async throws {
        let (client, transport, tokens) = makeClient([.reply(status: 200, body: outingBody)])
        let captured = try XCTUnwrap(client.currentSession())
        tokens.save(SpokaneStoredSession(token: "other-account-token", golferId: "golfer-b", tenantId: "tenant-1"))
        _ = try await client.putScore(code: XCTUnwrap(OutingCode("K7M2PQ")), SyncScoreRequest(hole: 1, strokes: 4), using: captured)
        XCTAssertEqual(transport.requests.first?.headers["Authorization"], "Bearer \(token)")
        XCTAssertEqual(tokens.token(), "other-account-token", "a 401 or success for the captured token never touches the new session")
    }

    func testARejectedCapturedTokenDoesNotSignOutTheNewSession() async throws {
        let (client, _, tokens) = makeClient([.reply(status: 401, body: error("unauthorized", "Please sign in again."))])
        let captured = try XCTUnwrap(client.currentSession())
        tokens.save(SpokaneStoredSession(token: "new-token", golferId: "golfer-b", tenantId: "tenant-1"))
        do { _ = try await client.putScore(code: XCTUnwrap(OutingCode("K7M2PQ")), SyncScoreRequest(hole: 1, strokes: 4), using: captured) } catch {}
        XCTAssertEqual(tokens.token(), "new-token")
    }

    // MARK: Logout persistence

    /// A store that records the order of operations and can refuse to save a pending revocation.
    final class RecordingTokenStore: SpokaneTokenStore, @unchecked Sendable {
        private let inner: InMemoryTokenStore
        private let lock = NSLock()
        private var log: [String] = []
        var failAdd = false
        private var reads = 0
        private var switchAtRead: Int?
        private var switchTo: SpokaneStoredSession?

        init(session: SpokaneStoredSession?) { inner = InMemoryTokenStore(session: session) }

        /// After the `n`th `session()` read from now, replace the stored session: the read still returns the OLD value, so
        /// the switch lands exactly between a caller's identity check and whatever it does next.
        func switchSession(afterReads n: Int, to session: SpokaneStoredSession) {
            lock.withLock { reads = 0; switchAtRead = n; switchTo = session }
        }
        var events: [String] { lock.withLock { log } }
        private func note(_ e: String) { lock.withLock { log.append(e) } }

        func session() -> SpokaneStoredSession? {
            let value = inner.session()
            let replacement: SpokaneStoredSession? = lock.withLock {
                reads += 1
                if reads == switchAtRead { switchAtRead = nil; return switchTo }
                return nil
            }
            if let replacement { inner.save(replacement) }
            return value
        }
        func save(_ session: SpokaneStoredSession) { note("save"); inner.save(session) }
        func clear() { note("clear"); inner.clear() }
        func pendingRevocations() -> [String] { inner.pendingRevocations() }
        func addPendingRevocation(_ token: String) throws {
            if failAdd { note("add-failed"); throw SpokaneTokenStoreError.couldNotSave }
            note("add")
            try inner.addPendingRevocation(token)
        }
        func removePendingRevocation(_ token: String) { note("remove"); inner.removePendingRevocation(token) }
    }

    func testThePendingRevocationIsSavedBeforeTheSessionIsCleared() async throws {
        let store = RecordingTokenStore(session: mySession)
        let client = SpokaneAPIClient(configuration: config, tokens: store, transport: ScriptedTransport([.fail]))
        await client.logout()
        let events = store.events
        let add = try XCTUnwrap(events.firstIndex(of: "add"))
        let clear = try XCTUnwrap(events.firstIndex(of: "clear"))
        XCTAssertLessThan(add, clear, "persist first, then clear: a crash in between cannot lose the token")
    }

    func testWhenSavingFailsTheSessionIsStillClearedAndTheServerIsToldAtOnce() async throws {
        let store = RecordingTokenStore(session: mySession)
        store.failAdd = true
        let transport = ScriptedTransport([.reply(status: 200, body: envelope(#"{"signedOut":true}"#, code: nil))])
        let client = SpokaneAPIClient(configuration: config, tokens: store, transport: transport)
        let outcome = await client.logout()
        XCTAssertNil(store.session(), "signed out locally no matter what")
        XCTAssertEqual(transport.requests.count, 1, "immediate revocation attempt")
        XCTAssertEqual(transport.requests.first?.headers["Authorization"], "Bearer \(token)")
        XCTAssertTrue(outcome.serverRevoked)
        XCTAssertTrue(outcome.revocationSaved, "nothing is left to retry")
    }

    func testWhenSavingFailsAndTheServerIsUnreachableTheOutcomeSaysSo() async throws {
        let store = RecordingTokenStore(session: mySession)
        store.failAdd = true
        let client = SpokaneAPIClient(configuration: config, tokens: store, transport: ScriptedTransport([.fail]))
        let outcome = await client.logout()
        XCTAssertNil(store.session())
        XCTAssertFalse(outcome.serverRevoked)
        XCTAssertFalse(outcome.revocationSaved, "the caller must surface this: the server session may stay valid until it expires")
        XCTAssertTrue(store.pendingRevocations().isEmpty)
    }

    func testCoordinatorSignOutSurfacesAFailedRevocationSave() async throws {
        let store = RecordingTokenStore(session: mySession)
        store.failAdd = true
        let client = SpokaneAPIClient(configuration: config, tokens: store, transport: ScriptedTransport([.fail]))
        let coordinator = SpokaneSyncCoordinator(client: client, store: InMemoryOutboxStore())
        let report = await coordinator.signOut()
        XCTAssertFalse(report.revocationSaved)
        XCTAssertFalse(report.serverRevoked)
    }

    // MARK: Shared-outing screen model

    /// An outing view for the Shared-screen tests, with the knobs the trust rules care about.
    private func sharedViewJSON(
        creator: String = "golfer-a",
        status: String = "open",
        locked: Bool = false,
        gamesVersion: String = "v1",
        scores: String = "[]",
        games: String = "[]",
        settlementGames: String = "[]",
        transfers: String = "[]",
        scoreEvents: String = "[]"
    ) -> String {
        let lockFields = locked ? #", "gamesLocked": true, "gamesLockedAt": "2026-12-13T18:11:00Z""# : ""
        return envelope(#"{"gamesVersion":"\#(gamesVersion)","outing":{"code":"K7M2PQ","courseSlug":"downriver","courseName":"Downriver","status":"\#(status)","scoringBasis":"gross-stroke-index-pending","scoringBasisLabel":"Gross (stroke index pending)","createdByGolferId":"\#(creator)","createdAt":"2026-12-13T18:00:00Z"\#(lockFields)},"players":[{"golferId":"golfer-a","name":"Dale","joinedAt":"2026-12-13T18:00:00Z"},{"golferId":"golfer-b","name":"Mike","joinedAt":"2026-12-13T18:01:00Z"}],"scores":\#(scores),"scoreEvents":\#(scoreEvents),"games":\#(games),"leaderboard":[],"settlement":{"scoringBasis":"gross-stroke-index-pending","scoringBasisLabel":"Gross (stroke index pending)","fromSnapshot":false,"games":\#(settlementGames),"netCents":[],"transfers":\#(transfers)}}"#)
    }

    private var meBody: String {
        envelope(#"{"golferId":"golfer-a","tenantId":"tenant-1","email":"dale@example.org","name":"Dale"}"#, code: nil)
    }

    private var loginBody: String {
        envelope(#"{"token":"\#(token)","expiresAt":"2027-01-12T18:00:00Z","golferId":"golfer-a","tenantId":"tenant-1"}"#, code: nil)
    }

    @MainActor
    private func makeSharedModel(_ steps: [ScriptedTransport.Step], signedIn: Bool = true)
        -> (SharedOutingModel, ScriptedTransport, InMemoryOutboxStore, UserDefaults, SpokaneAPIClient) {
        let transport = ScriptedTransport(steps)
        let tokens = InMemoryTokenStore(session: signedIn ? mySession : nil)
        let client = SpokaneAPIClient(configuration: config, tokens: tokens, transport: transport)
        let store = InMemoryOutboxStore()
        let coordinator = SpokaneSyncCoordinator(client: client, store: store)
        let defaults = UserDefaults(suiteName: "shared-model-tests-\(UUID().uuidString)")!
        return (SharedOutingModel(client: client, coordinator: coordinator, defaults: defaults), transport, store, defaults, client)
    }

    @MainActor
    func testAModelWithoutAClientIsUnavailableAndDoesNothing() async {
        let defaults = UserDefaults(suiteName: "shared-model-tests-\(UUID().uuidString)")!
        let model = SharedOutingModel(client: nil, coordinator: nil, defaults: defaults)
        XCTAssertFalse(model.isAvailable)
        XCTAssertFalse(model.isSignedIn)
        await model.signIn(email: "dale@example.org", password: "0123456789")
        await model.join(codeText: "K7M2PQ")
        await model.appear()
        XCTAssertNil(model.view)
        XCTAssertNil(model.notice)
    }

    @MainActor
    func testJoinFollowsTheOutingAndTheCodeSurvivesARelaunch() async throws {
        let (model, transport, _, defaults, client) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .reply(status: 200, body: meBody),
            .reply(status: 200, body: sharedViewJSON()),
        ])
        await model.join(codeText: "k7m-2pq")
        XCTAssertEqual(model.view?.outing.code, "K7M2PQ")
        XCTAssertEqual(model.savedCode, "K7M2PQ")
        XCTAssertEqual(defaults.string(forKey: "spokane.sharedOutingCode.v1"), "K7M2PQ")
        let join = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(join.method, "POST")
        XCTAssertEqual(join.url.absoluteString, "https://api.example.org/api/v1/outings/K7M2PQ/join")
        // A relaunch (a fresh model over the same stores) re-reads the account and the outing on appear.
        let relaunched = SharedOutingModel(client: client, coordinator: nil, defaults: defaults)
        await relaunched.appear()
        XCTAssertEqual(relaunched.accountEmail, "dale@example.org")
        XCTAssertEqual(relaunched.view?.outing.code, "K7M2PQ")
        XCTAssertEqual(transport.requests.last?.method, "GET")
        XCTAssertEqual(transport.requests.last?.url.path, "/api/v1/outings/K7M2PQ")
    }

    @MainActor
    func testABadJoinCodeNeverTouchesTheNetwork() async {
        let (model, transport, _, _, _) = makeSharedModel([])
        await model.join(codeText: "!!!")
        XCTAssertEqual(model.notice, "That does not look like an outing code. Codes are 4 to 8 letters and digits.")
        XCTAssertTrue(transport.requests.isEmpty)
    }

    @MainActor
    func testAFailedJoinShowsTheServersMessageAndFollowsNothing() async {
        let (model, _, _, defaults, _) = makeSharedModel([.reply(status: 404, body: error("not_found", "No outing has that code."))])
        await model.join(codeText: "K7M2PQ")
        XCTAssertEqual(model.notice, "No outing has that code.")
        XCTAssertNil(model.view)
        XCTAssertNil(defaults.string(forKey: "spokane.sharedOutingCode.v1"))
    }

    @MainActor
    func testAVanishedOutingIsForgottenOnRefresh() async {
        let (model, _, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .reply(status: 200, body: meBody),
            .reply(status: 404, body: error("not_found", "That outing is no longer available.")),
        ])
        await model.join(codeText: "K7M2PQ")
        XCTAssertNotNil(model.view)
        await model.appear()
        XCTAssertNil(model.view)
        XCTAssertNil(model.savedCode)
        XCTAssertEqual(model.notice, "That outing is no longer available.")
    }

    @MainActor
    func testSignInLoadsTheAccountAndTheSavedOuting() async {
        let (model, _, _, defaults, _) = makeSharedModel([
            .reply(status: 200, body: loginBody),
            .reply(status: 200, body: meBody),
            .reply(status: 200, body: sharedViewJSON()),
        ], signedIn: false)
        defaults.set("K7M2PQ", forKey: "spokane.sharedOutingCode.v1")
        await model.signIn(email: "dale@example.org", password: "0123456789")
        XCTAssertTrue(model.isSignedIn)
        XCTAssertEqual(model.accountEmail, "dale@example.org")
        XCTAssertEqual(model.view?.outing.code, "K7M2PQ")
    }

    @MainActor
    func testARefusedSignInShowsTheServersMessage() async {
        let (model, _, _, _, _) = makeSharedModel([
            .reply(status: 401, body: error("unauthorized", "That email or password is incorrect.")),
        ], signedIn: false)
        await model.signIn(email: "dale@example.org", password: "wrong-password")
        XCTAssertEqual(model.notice, "That email or password is incorrect.")
        XCTAssertFalse(model.isSignedIn)
    }

    @MainActor
    func testRegisterValidationStaysLocal() async {
        let (model, transport, _, _, _) = makeSharedModel([], signedIn: false)
        await model.register(name: "Dale", email: "dale@example.org", password: "short")
        XCTAssertEqual(model.notice, "Passwords are at least 10 characters.")
        await model.register(name: "Dale", email: "not-an-email", password: "0123456789")
        XCTAssertEqual(model.notice, "That does not look like an email address.")
        await model.register(name: "   ", email: "dale@example.org", password: "0123456789")
        XCTAssertEqual(model.notice, "Enter your name so the group knows who you are.")
        XCTAssertTrue(transport.requests.isEmpty)
    }

    @MainActor
    func testRegisterSignsInRightAway() async throws {
        let (model, transport, _, _, _) = makeSharedModel([.reply(status: 201, body: loginBody)], signedIn: false)
        await model.register(name: "Dale", email: "dale@example.org", password: "0123456789")
        XCTAssertTrue(model.isSignedIn)
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(transport.requests.first?.body)) as? NSDictionary)
        XCTAssertEqual(sent["name"] as? String, "Dale")
        XCTAssertEqual(sent["email"] as? String, "dale@example.org")
    }

    @MainActor
    func testEnteringAScoreSendsItAndReloadsTheCard() async throws {
        let score = #"{"golferId":"golfer-a","hole":3,"strokes":5,"enteredByGolferId":"golfer-a","enteredAt":"2026-12-13T18:05:00Z"}"#
        let (model, transport, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
        ])
        await model.join(codeText: "K7M2PQ")
        await model.saveScore(hole: 3, strokes: 5)
        XCTAssertEqual(model.score(golferId: "golfer-a", hole: 3), 5)
        XCTAssertTrue(model.queued.isEmpty)
        XCTAssertEqual(transport.requests.count, 3)
        let put = transport.requests[1]
        XCTAssertEqual(put.method, "PUT")
        XCTAssertEqual(put.url.path, "/api/v1/outings/K7M2PQ/scores")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(put.body)) as? NSDictionary)
        XCTAssertEqual(body, ["hole": 3, "strokes": 5] as NSDictionary)
        XCTAssertEqual(transport.requests[2].method, "GET", "the card re-reads the outing after the score lands")
    }

    @MainActor
    func testAnOfflineScoreWaitsThenGoesUpOnRefresh() async throws {
        let score = #"{"golferId":"golfer-a","hole":3,"strokes":5,"enteredByGolferId":"golfer-a","enteredAt":"2026-12-13T18:05:00Z"}"#
        let (model, transport, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .fail,
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
        ])
        await model.join(codeText: "K7M2PQ")
        await model.saveScore(hole: 3, strokes: 5)
        XCTAssertEqual(model.queued.map(\.hole), [3])
        XCTAssertEqual(model.queuedLine, "hole 3 (5)")
        XCTAssertNil(model.score(golferId: "golfer-a", hole: 3), "the card never shows a score the group does not have")
        await model.refresh()
        XCTAssertTrue(model.queued.isEmpty)
        XCTAssertEqual(model.score(golferId: "golfer-a", hole: 3), 5)
        XCTAssertEqual(transport.requests.map(\.method), ["POST", "PUT", "PUT", "GET"], "the waiting score is retried before the re-read")
    }

    @MainActor
    func testClearingYourOwnScoreSendsADeleteWithoutAGolferId() async throws {
        let score = #"{"golferId":"golfer-a","hole":3,"strokes":5,"enteredByGolferId":"golfer-a","enteredAt":"2026-12-13T18:05:00Z"}"#
        let (model, transport, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
            .reply(status: 200, body: sharedViewJSON()),
        ])
        await model.join(codeText: "K7M2PQ")
        await model.clearScore(hole: 3, for: "golfer-a")
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "DELETE")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.body)) as? NSDictionary)
        XCTAssertEqual(body, ["hole": 3] as NSDictionary)
        XCTAssertNil(model.score(golferId: "golfer-a", hole: 3))
        XCTAssertEqual(model.notice, "Score cleared. It no longer counts, the clear is recorded in the outing's score history, and re-entering the hole brings the score back.")
    }

    @MainActor
    func testTheCreatorClearingAnothersScoreSendsTheirGolferId() async throws {
        let score = #"{"golferId":"golfer-b","hole":4,"strokes":6,"enteredByGolferId":"golfer-b","enteredAt":"2026-12-13T18:05:00Z"}"#
        let (model, transport, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
            .reply(status: 200, body: sharedViewJSON()),
        ])
        await model.join(codeText: "K7M2PQ")
        await model.clearScore(hole: 4, for: "golfer-b")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(transport.requests.last?.body)) as? NSDictionary)
        XCTAssertEqual(body, ["hole": 4, "golferId": "golfer-b"] as NSDictionary)
    }

    @MainActor
    func testANonCreatorCanNeverClearAnothersScore() async {
        let score = #"{"golferId":"golfer-a","hole":3,"strokes":5,"enteredByGolferId":"golfer-a","enteredAt":"2026-12-13T18:05:00Z"}"#
        let (model, transport, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON(creator: "golfer-b", scores: "[\(score)]")),
        ])
        await model.join(codeText: "K7M2PQ")
        XCTAssertFalse(model.canScore("golfer-b"), "not my card, not my outing")
        XCTAssertTrue(model.canScore("golfer-a"), "my own card")
        await model.clearScore(hole: 3, for: "golfer-b")
        await model.saveScore(hole: 3, strokes: 4, for: "golfer-b")
        XCTAssertEqual(transport.requests.count, 1, "only the join went out; the refused writes stayed local")
        XCTAssertEqual(model.score(golferId: "golfer-a", hole: 3), 5)
    }

    @MainActor
    func testSavingAGameSendsJustThatGameWithTheBaseVersion() async throws {
        let (model, transport, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .reply(status: 200, body: sharedViewJSON(games: #"[{"gameKind":"skins","stakeCents":200,"enabled":true,"skinsCarryover":false,"nassauAutoPress":false}]"#)),
        ])
        await model.join(codeText: "K7M2PQ")
        await model.saveGame(SyncGameInput(gameKind: .skins, stakeCents: 200, enabled: true, skinsCarryover: false))
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "PUT")
        XCTAssertEqual(request.url.path, "/api/v1/outings/K7M2PQ/games")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.body)) as? NSDictionary)
        XCTAssertEqual(body["baseVersion"] as? String, "v1", "the save says which terms it was based on")
        let games = try XCTUnwrap(body["games"] as? [NSDictionary])
        XCTAssertEqual(games, [["gameKind": "skins", "stakeCents": 200, "enabled": true, "skinsCarryover": false] as NSDictionary])
    }

    @MainActor
    func testAStaleGamesSaveShowsTheRefusalAndReloadsTheTerms() async {
        let (model, transport, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .reply(status: 409, body: error("games_changed", "Someone changed the stakes while you were editing. Nothing was saved. Choose which values to keep, then save again.")),
            .reply(status: 200, body: sharedViewJSON(gamesVersion: "v2")),
        ])
        await model.join(codeText: "K7M2PQ")
        await model.saveGame(SyncGameInput(gameKind: .skins, stakeCents: 300, enabled: true))
        XCTAssertEqual(model.notice, "Someone changed the stakes while you were editing. Nothing was saved. Choose which values to keep, then save again.")
        XCTAssertEqual(transport.requests.last?.method, "GET", "a refused save re-reads the terms everyone sees")
        XCTAssertEqual(model.view?.gamesVersion, "v2")
    }

    @MainActor
    func testGamesEditBlockMirrorsTheTrustRules() async {
        let guest = makeSharedModel([.reply(status: 200, body: sharedViewJSON(creator: "golfer-b"))]).0
        await guest.join(codeText: "K7M2PQ")
        XCTAssertEqual(guest.gamesEditBlock, "Only the person who started the outing can set its games. Everyone sees the same terms.")
        let locked = makeSharedModel([.reply(status: 200, body: sharedViewJSON(locked: true))]).0
        await locked.join(codeText: "K7M2PQ")
        XCTAssertEqual(locked.gamesEditBlock, "The games locked when the first score was posted. Everyone is playing the terms shown here.")
        let finished = makeSharedModel([.reply(status: 200, body: sharedViewJSON(status: "final"))]).0
        await finished.join(codeText: "K7M2PQ")
        XCTAssertEqual(finished.gamesEditBlock, "The outing is finished, so its games are settled.")
        let open = makeSharedModel([.reply(status: 200, body: sharedViewJSON())]).0
        await open.join(codeText: "K7M2PQ")
        XCTAssertNil(open.gamesEditBlock, "the creator edits until the first score")
    }

    @MainActor
    func testFinishingVoidsTheGamesThatCannotSettle() async throws {
        let settlementGames = #"[{"gameKind":"nassau","stakeCents":500,"status":"settled","netCents":[]},{"gameKind":"wolf","stakeCents":100,"status":"needsSetup","netCents":[]}]"#
        let (model, transport, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON(settlementGames: settlementGames)),
            .reply(status: 200, body: sharedViewJSON(status: "final", settlementGames: settlementGames)),
        ])
        await model.join(codeText: "K7M2PQ")
        await model.finalizeOuting()
        let request = try XCTUnwrap(transport.requests.last)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.path, "/api/v1/outings/K7M2PQ/finalize")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.body)) as? NSDictionary)
        XCTAssertEqual(body, ["voidGames": ["wolf"]] as NSDictionary)
        XCTAssertEqual(model.view?.outing.status, .final)
        XCTAssertEqual(model.notice, "The outing is finished. The settlement is final and stays on the outing's record.")
    }

    @MainActor
    func testSignOutDiscardsQueuedScoresAndForgetsTheOuting() async {
        let (model, _, store, defaults, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .fail,
            .reply(status: 200, body: envelope(#"{"signedOut":true}"#, code: nil)),
        ])
        await model.join(codeText: "K7M2PQ")
        await model.saveScore(hole: 3, strokes: 5) // offline: queued
        XCTAssertEqual(model.pendingCount, 1)
        await model.signOut()
        XCTAssertFalse(model.isSignedIn)
        XCTAssertNil(model.view)
        XCTAssertNil(defaults.string(forKey: "spokane.sharedOutingCode.v1"))
        XCTAssertEqual(model.notice, "Signed out. 1 score that had not reached the server was discarded.")
        XCTAssertTrue(store.load().isEmpty, "the queued score was discarded, never sent under another account")
    }

    @MainActor
    func testLeaveOutingIsLocalOnly() async {
        let (model, transport, _, defaults, _) = makeSharedModel([.reply(status: 200, body: sharedViewJSON())])
        await model.join(codeText: "K7M2PQ")
        model.leaveOuting()
        XCTAssertNil(model.view)
        XCTAssertNil(defaults.string(forKey: "spokane.sharedOutingCode.v1"))
        XCTAssertEqual(transport.requests.count, 1, "leaving sends nothing; the outing keeps the scores it has")
    }

    @MainActor
    func testScoreHistoryAndTransfersReadLikeTheRecord() async throws {
        let events = #"[{"golferId":"golfer-a","hole":3,"kind":"entered","strokes":5,"actorGolferId":"golfer-a","createdAt":"2026-12-13T18:05:00Z"},{"golferId":"golfer-b","hole":3,"kind":"cleared","actorGolferId":"golfer-a","createdAt":"2026-12-13T18:06:00Z"}]"#
        let transfers = #"[{"from":"golfer-b","to":"golfer-a","cents":1250}]"#
        let (model, _, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON(transfers: transfers, scoreEvents: events)),
        ])
        await model.join(codeText: "K7M2PQ")
        let history = try XCTUnwrap(model.view?.scoreEvents)
        XCTAssertEqual(model.eventLine(history[0]), "Dale entered 5 on hole 3")
        XCTAssertEqual(model.eventLine(history[1]), "Mike's hole 3 was cleared by Dale")
        XCTAssertEqual(model.transferLines, ["Mike pays Dale $12.50"])
        XCTAssertEqual(SharedOutingModel.toParString(0), "E")
        XCTAssertEqual(SharedOutingModel.toParString(2), "+2")
        XCTAssertEqual(SharedOutingModel.toParString(-1), "-1")
    }

    @MainActor
    func testEmailAndPendingScoreRules() async throws {
        XCTAssertTrue(SharedOutingModel.looksLikeEmail("dale@example.org"))
        XCTAssertFalse(SharedOutingModel.looksLikeEmail("dale@example"))
        XCTAssertFalse(SharedOutingModel.looksLikeEmail("dale example.org"))
        XCTAssertFalse(SharedOutingModel.looksLikeEmail("dale@@example.org"))
        XCTAssertFalse(SharedOutingModel.looksLikeEmail("@example.org"))

        let (coordinator, _, store, tokens) = makeSharedCoordinator([.fail, .fail])
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 1, strokes: 4)
        tokens.save(golferB())
        _ = try await coordinator.queueScore(outingCode: "K7M2PQ", hole: 2, strokes: 5)
        let b = await coordinator.pendingScores(outingCode: "K7M2PQ")
        XCTAssertEqual(b.map(\.hole), [2], "B sees only B's waiting scores")
        tokens.save(mySession)
        let a = await coordinator.pendingScores(outingCode: "k7m2pq")
        XCTAssertEqual(a.map(\.hole), [1], "matching ignores the code's case")
        let none = await coordinator.pendingScores(outingCode: "ABC234")
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(store.load().count, 2, "both golfers' scores stay queued for their own authors")
    }

    // MARK: Mirroring the on-course card

    @MainActor
    func testOnCourseScoresMirrorIntoTheFollowedOuting() async throws {
        let score = #"{"golferId":"golfer-a","hole":3,"strokes":5,"enteredByGolferId":"golfer-a","enteredAt":"2026-12-13T18:05:00Z"}"#
        let (model, transport, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
        ])
        await model.join(codeText: "K7M2PQ")
        let change = try XCTUnwrap(model.mirroredChanges([3: 5], course: .downriver))
        XCTAssertEqual(change.code, "K7M2PQ")
        XCTAssertEqual(change.holes, [3: 5])
        await model.flushMirrored(change.holes, outingCode: change.code)
        XCTAssertEqual(transport.requests.map(\.method), ["POST", "PUT", "GET"])
        XCTAssertEqual(model.score(golferId: "golfer-a", hole: 3), 5)
        XCTAssertNil(model.mirroredChanges([3: 5], course: .downriver), "the group already has this score")
    }

    @MainActor
    func testMirroringStaysQuietForTheWrongCourseAndAFinishedOuting() async {
        let (model, transport, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .reply(status: 200, body: sharedViewJSON(status: "final")),
        ])
        await model.join(codeText: "K7M2PQ")
        XCTAssertNil(model.mirroredChanges([3: 5], course: .esmeralda), "a round at another course is not this outing")
        await model.refresh()
        XCTAssertNil(model.mirroredChanges([3: 5], course: .downriver), "a finished outing takes no scores")
        model.mirrorOwnCard([3: 5], course: .downriver)
        XCTAssertEqual(transport.requests.map(\.method), ["POST", "GET"], "nothing went out but the join and the re-read")
    }

    @MainActor
    func testUndoingALocalScoreNeverClearsTheGroups() async {
        let score = #"{"golferId":"golfer-a","hole":3,"strokes":5,"enteredByGolferId":"golfer-a","enteredAt":"2026-12-13T18:05:00Z"}"#
        let (model, transport, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
        ])
        await model.join(codeText: "K7M2PQ")
        // The local card lost the hole (undo); the group still has it, and the mirror leaves it alone.
        XCTAssertNil(model.mirroredChanges([:], course: .downriver))
        model.mirrorOwnCard([:], course: .downriver)
        XCTAssertEqual(transport.requests.count, 1, "no clear ever rides the mirror")
        XCTAssertEqual(model.score(golferId: "golfer-a", hole: 3), 5)
    }

    @MainActor
    func testAMirroredScoreWaitsOfflineAndIsNotDoubled() async throws {
        let score = #"{"golferId":"golfer-a","hole":3,"strokes":5,"enteredByGolferId":"golfer-a","enteredAt":"2026-12-13T18:05:00Z"}"#
        let (model, transport, store, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .fail,
            .fail,
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
        ])
        await model.join(codeText: "K7M2PQ")
        let first = try XCTUnwrap(model.mirroredChanges([3: 5], course: .downriver))
        await model.flushMirrored(first.holes, outingCode: first.code)
        XCTAssertEqual(model.queued.map(\.hole), [3], "offline: the mirrored score waits")
        // The same card mirrors again before the server answered (another hole was logged, say).
        let again = try XCTUnwrap(model.mirroredChanges([3: 5], course: .downriver))
        await model.flushMirrored(again.holes, outingCode: again.code)
        XCTAssertEqual(store.load().count, 1, "the waiting score is replaced, not doubled")
        await model.refresh()
        XCTAssertTrue(model.queued.isEmpty)
        XCTAssertEqual(model.score(golferId: "golfer-a", hole: 3), 5)
        XCTAssertEqual(transport.requests.map(\.method), ["POST", "PUT", "PUT", "PUT", "GET"])
    }

    @MainActor
    func testMirroringNeedsAFollowedOutingAndStopsWhenItMovesOn() async {
        let (model, transport, _, _, _) = makeSharedModel([], signedIn: false)
        XCTAssertNil(model.mirroredChanges([3: 5], course: .downriver))
        model.mirrorOwnCard([3: 5], course: .downriver)
        XCTAssertTrue(transport.requests.isEmpty, "signed out and following nothing, the mirror is inert")

        let (joined, joinedTransport, _, _, _) = makeSharedModel([.reply(status: 200, body: sharedViewJSON())])
        await joined.join(codeText: "K7M2PQ")
        joined.leaveOuting()
        await joined.flushMirrored([3: 5], outingCode: "K7M2PQ")
        XCTAssertEqual(joinedTransport.requests.count, 1, "a mirror started before leaving never lands after it")
    }

    @MainActor
    func testTheFollowedOutingHasAJoinLink() async {
        let (model, _, _, _, _) = makeSharedModel([.reply(status: 200, body: sharedViewJSON())])
        XCTAssertNil(model.joinLink, "nothing followed yet")
        await model.join(codeText: "K7M2PQ")
        XCTAssertEqual(model.joinLink?.absoluteString, "https://api.example.org/join/K7M2PQ")
    }

    // MARK: Undo takes back what has not been sent

    @MainActor
    func testUndoingAQueuedMirrorTakesItBackBeforeItSends() async throws {
        let (model, transport, store, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .fail, // the mirrored score finds no connection and waits
            .reply(status: 200, body: sharedViewJSON()),
        ])
        await model.join(codeText: "K7M2PQ")
        await model.mirror([3: 5], course: .downriver)
        XCTAssertEqual(store.load().pending.map(\.hole), [3], "offline: the mirrored score waits")
        // Undo on the Play card: the hole leaves the card, so its waiting mirror is taken back.
        await model.mirror([:], course: .downriver)
        XCTAssertTrue(store.load().isEmpty, "undo takes back what the group never got")
        XCTAssertTrue(model.queued.isEmpty)
        XCTAssertEqual(transport.requests.map(\.method), ["POST", "PUT"], "nothing else went out, before or after")
        // And it stays taken back: the next catch-up sends nothing and the group still has no hole 3.
        await model.refresh()
        XCTAssertEqual(transport.requests.map(\.method), ["POST", "PUT", "GET"])
        XCTAssertNil(model.score(golferId: "golfer-a", hole: 3))
    }

    @MainActor
    func testUndoThenReentrySendsOnlyTheFinalScore() async throws {
        let score = #"{"golferId":"golfer-a","hole":3,"strokes":6,"enteredByGolferId":"golfer-a","enteredAt":"2026-12-13T18:07:00Z"}"#
        let (model, transport, store, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .fail, // the first 5 finds no connection and waits
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
        ])
        await model.join(codeText: "K7M2PQ")
        await model.mirror([3: 5], course: .downriver)
        await model.mirror([:], course: .downriver) // undo
        await model.mirror([3: 6], course: .downriver) // re-entered, and now there is a connection
        XCTAssertTrue(store.load().isEmpty)
        XCTAssertEqual(transport.requests.map(\.method), ["POST", "PUT", "PUT", "GET"])
        let sent = try XCTUnwrap(transport.requests[2].body)
        XCTAssertTrue(String(data: sent, encoding: .utf8)?.contains("\"strokes\":6") == true,
                      "the 5 was taken back before it could go; only the 6 ever reached the server")
        XCTAssertEqual(model.score(golferId: "golfer-a", hole: 3), 6)
    }

    @MainActor
    func testAnUndoAtAnotherCourseLeavesTheWaitingScoreAlone() async throws {
        let (model, _, store, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .fail,
        ])
        await model.join(codeText: "K7M2PQ")
        await model.mirror([3: 5], course: .downriver)
        XCTAssertEqual(store.load().count, 1)
        // A card at a different course is not this outing; its holes leaving says nothing about the waiting score.
        await model.mirror([:], course: .esmeralda)
        XCTAssertEqual(store.load().count, 1, "only an undo at the outing's own course takes a score back")
    }

    @MainActor
    func testAScoreQueuedFromTheSharedScreenIsNotTakenBackByTheMirror() async throws {
        let (model, _, store, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .fail, // the Shared screen's score finds no connection and waits
            .fail, // still offline when the mirrored hole tries
        ])
        await model.join(codeText: "K7M2PQ")
        await model.saveScore(hole: 3, strokes: 5) // entered on the Shared screen; the Play card never had it
        XCTAssertEqual(store.load().pending.map(\.hole), [3])
        await model.mirror([7: 4], course: .downriver)
        XCTAssertEqual(Set(store.load().pending.map(\.hole)), [3, 7],
                       "the mirror only takes back holes it saw leave the Play card")
    }

    // MARK: Putts on the shared score

    private func putBody(_ transport: ScriptedTransport, index: Int) throws -> NSDictionary {
        let puts = transport.requests.filter { $0.method == "PUT" }
        let request = try XCTUnwrap(puts.indices.contains(index) ? puts[index] : nil)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.body)) as? NSDictionary)
    }

    @MainActor
    func testMirroredPuttsAreSentWithTheStrokes() async throws {
        let (model, transport, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .reply(status: 200, body: sharedViewJSON()),
            .reply(status: 200, body: sharedViewJSON()),
        ])
        await model.join(codeText: "K7M2PQ")
        await model.mirror([3: 5], course: .downriver, putts: [3: 2])
        XCTAssertEqual(try putBody(transport, index: 0), ["hole": 3, "strokes": 5, "putts": 2])
    }

    @MainActor
    func testPuttsRecordedAfterTheStrokesAreMirroredAndAScoreWithoutPuttsSendsNone() async throws {
        let score = #"{"golferId":"golfer-a","hole":3,"strokes":5,"enteredByGolferId":"golfer-a","enteredAt":"2026-12-13T18:05:00Z"}"#
        let withPutts = #"{"golferId":"golfer-a","hole":3,"strokes":5,"putts":2,"enteredByGolferId":"golfer-a","enteredAt":"2026-12-13T18:06:00Z"}"#
        let (model, transport, _, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
            .reply(status: 200, body: sharedViewJSON(scores: "[\(score)]")),
            .reply(status: 200, body: sharedViewJSON(scores: "[\(withPutts)]")),
            .reply(status: 200, body: sharedViewJSON(scores: "[\(withPutts)]")),
        ])
        await model.join(codeText: "K7M2PQ")
        await model.mirror([3: 5], course: .downriver)
        XCTAssertEqual(try putBody(transport, index: 0), ["hole": 3, "strokes": 5], "no putts recorded: the field is left out")
        // The group has 5 strokes and no putts. Recording 2 putts on the phone sends them even though strokes match.
        let change = try XCTUnwrap(model.mirroredChanges([3: 5], course: .downriver, putts: [3: 2]))
        XCTAssertEqual(change.holes, [3: 5])
        await model.mirror([3: 5], course: .downriver, putts: [3: 2])
        XCTAssertEqual(try putBody(transport, index: 1), ["hole": 3, "strokes": 5, "putts": 2])
        XCTAssertEqual(model.view?.scores.first?.putts, 2)
        XCTAssertNil(model.mirroredChanges([3: 5], course: .downriver, putts: [3: 2]), "the group already has these putts")
    }

    @MainActor
    func testMirroredPuttsWaitOfflineInTheQueueAndGoUpWithTheScore() async throws {
        let (model, transport, store, _, _) = makeSharedModel([
            .reply(status: 200, body: sharedViewJSON()),
            .fail,
            .reply(status: 200, body: sharedViewJSON()),
            .reply(status: 200, body: sharedViewJSON()),
        ])
        await model.join(codeText: "K7M2PQ")
        await model.mirror([4: 4], course: .downriver, putts: [4: 1])
        XCTAssertEqual(store.load().pending.map(\.putts), [1], "offline: putts wait in the queue with the strokes")
        await model.refresh()
        XCTAssertTrue(store.load().isEmpty)
        let puts = transport.requests.filter { $0.method == "PUT" }
        let last = try XCTUnwrap(puts.last)
        XCTAssertEqual(try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(last.body)) as? NSDictionary),
                       ["hole": 4, "strokes": 4, "putts": 1])
    }
}
