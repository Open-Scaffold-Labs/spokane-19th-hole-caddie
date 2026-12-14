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

    func testShippedInfoPlistIsLocalOnly() {
        // Only meaningful inside the app's test bundle; the Linux harness has no Info.plist and skips it.
        guard Bundle.main.object(forInfoDictionaryKey: "CFBundleIdentifier") != nil else { return }
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: SpokaneAPIConfiguration.infoPlistKey) as? String, "")
        XCTAssertNil(SpokaneAPIConfiguration.fromBundle())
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
}
