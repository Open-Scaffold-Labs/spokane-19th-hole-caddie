import Foundation
import SpokaneGolfCore

/// Where the unsent scores are kept between launches.
protocol SpokaneOutboxStore: Sendable {
    func load() -> SpokaneScoreOutbox
    func save(_ outbox: SpokaneScoreOutbox) throws
}

/// One JSON file in the app's own folder, written atomically so a crash never leaves half a queue.
struct FileOutboxStore: SpokaneOutboxStore {
    let url: URL

    func load() -> SpokaneScoreOutbox {
        guard let data = FileManager.default.contents(atPath: url.path),
              let outbox = try? SpokaneSync.decoder().decode(SpokaneScoreOutbox.self, from: data) else { return SpokaneScoreOutbox() }
        return outbox
    }

    func save(_ outbox: SpokaneScoreOutbox) throws {
        let data = try SpokaneSync.encoder().encode(outbox)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
    }
}

final class InMemoryOutboxStore: SpokaneOutboxStore, @unchecked Sendable {
    private let lock = NSLock()
    private var outbox: SpokaneScoreOutbox

    init(_ outbox: SpokaneScoreOutbox = SpokaneScoreOutbox()) {
        self.outbox = outbox
    }

    func load() -> SpokaneScoreOutbox { lock.withLock { outbox } }
    func save(_ outbox: SpokaneScoreOutbox) throws { lock.withLock { self.outbox = outbox } }
}

/// What an explicit sign-out did.
struct SpokaneSignOutReport: Equatable, Sendable {
    /// Unsent scores of the golfer who signed out, thrown away. They are never sent under anyone else's account.
    let discardedScores: Int
    /// False when the server could not be told (offline); it will be told on the next successful sync.
    let serverRevoked: Bool
    /// False only when the server could not be told and the token could not be saved for a retry either.
    let revocationSaved: Bool
}

/// Offline-first score sync. Scores go into a local queue first, each stamped with the golfer and tenant who entered it,
/// and are sent when that same golfer is signed in and there is a connection. It does nothing at all when the build has
/// no server address or the golfer is signed out, so the shipped app stays local. Nothing here changes what the golfer
/// sees: the phone's own scorecard is always the source on screen.
actor SpokaneSyncCoordinator {
    enum SkipReason: Equatable, Sendable {
        case notConfigured
        case signedOut
        case offline
        case alreadySyncing
    }

    struct Dropped: Equatable, Sendable {
        let post: PendingScorePost
        let message: String
    }

    struct Report: Equatable, Sendable {
        var sent = 0
        /// Scores the server refused for good (for example the outing is finished); they are removed so they cannot jam the queue.
        var dropped: [Dropped] = []
        /// Scores still queued for the signed-in golfer.
        var remaining = 0
        var skipped: SkipReason?
    }

    private let client: SpokaneAPIClient?
    private let store: SpokaneOutboxStore
    private let now: @Sendable () -> Date
    private var outbox: SpokaneScoreOutbox
    private var isFlushing = false

    /// `client` is nil when the build has no server address.
    init(client: SpokaneAPIClient?, store: SpokaneOutboxStore, now: @escaping @Sendable () -> Date = { Date() }) {
        self.client = client
        self.store = store
        self.now = now
        self.outbox = store.load()
    }

    /// Every unsent score on the phone, whoever entered it.
    var pendingCount: Int { outbox.count }

    private func remainingForSignedInGolfer() -> Int {
        guard let identity = client?.identity else { return 0 }
        return outbox.pending(forAuthor: identity.golferId, tenantId: identity.tenantId).count
    }

    /// Records a score as the signed-in golfer and tries to send. A no-op (nothing is queued) when sharing is off or nobody is signed in.
    @discardableResult
    func queueScore(outingCode: String, hole: Int, strokes: Int, golferId: String? = nil) async throws -> Report {
        guard let client else { return Report(skipped: .notConfigured) }
        guard let identity = client.identity else { return Report(skipped: .signedOut) }
        try outbox.enqueue(outingCode: outingCode, hole: hole, strokes: strokes, golferId: golferId,
                           authorGolferId: identity.golferId, tenantId: identity.tenantId, at: now())
        try store.save(outbox)
        return await flush()
    }

    /// Sends the signed-in golfer's queued scores oldest first. Other golfers' scores are never touched. Stops at the first
    /// sign the network is down or the golfer must sign in again. Also retries any sign-out the server has not confirmed.
    @discardableResult
    func flush() async -> Report {
        guard let client else { return Report(skipped: .notConfigured) }
        await client.retryPendingRevocations()
        // Identity and token are captured together, once. Every send in this pass uses exactly this token, and only for
        // scores this golfer on this tenant entered, so a session change mid-flush can never send a score under the new account.
        guard let session = client.currentSession() else { return Report(remaining: 0, skipped: .signedOut) }
        guard !isFlushing else { return Report(remaining: remainingForSignedInGolfer(), skipped: .alreadySyncing) }
        isFlushing = true
        defer { isFlushing = false }

        var report = Report()
        for post in outbox.pending(forAuthor: session.golferId, tenantId: session.tenantId) {
            guard post.isAuthored(by: session.golferId, tenantId: session.tenantId) else { continue }
            // If the golfer changed since this pass began, stop; the rest stay queued for their own author.
            guard client.currentSession() == session else {
                report.skipped = .signedOut
                break
            }
            guard let code = OutingCode(post.outingCode) else {
                finish(post)
                continue
            }
            do {
                _ = try await client.putScore(code: code, SyncScoreRequest(hole: post.hole, strokes: post.strokes, golferId: post.golferId), using: session)
                report.sent += 1
                finish(post)
            } catch let error as SpokaneAPIError {
                if error.isPermanentRejection {
                    report.dropped.append(Dropped(post: post, message: error.message))
                    finish(post)
                    continue
                }
                report.skipped = (error == .offline) ? .offline : (client.isSignedIn ? nil : .signedOut)
                break
            } catch {
                report.skipped = .offline
                break
            }
        }
        report.remaining = remainingForSignedInGolfer()
        return report
    }

    /// Explicit sign-out: throws away this golfer's unsent scores (and says how many), forgets the session at once, and
    /// tells the server. If the server cannot be reached the revocation is kept and retried on the next sync.
    func signOut() async -> SpokaneSignOutReport {
        guard let client else { return SpokaneSignOutReport(discardedScores: 0, serverRevoked: true, revocationSaved: true) }
        var discarded = 0
        if let identity = client.identity {
            discarded = outbox.discard(forAuthor: identity.golferId, tenantId: identity.tenantId)
            try? store.save(outbox)
        }
        let outcome = await client.logout()
        return SpokaneSignOutReport(discardedScores: discarded, serverRevoked: outcome.serverRevoked, revocationSaved: outcome.revocationSaved)
    }

    private func finish(_ post: PendingScorePost) {
        outbox.remove(post)
        try? store.save(outbox)
    }
}

/// Builds the sync pieces for a running app. Without a `SpokaneAPIBaseURL` the coordinator has no client and does nothing.
enum SpokaneSyncServices {
    static func makeCoordinator(bundle: Bundle = .main, outboxURL: URL, tokens: SpokaneTokenStore) -> SpokaneSyncCoordinator {
        let client = SpokaneAPIConfiguration.fromBundle(bundle).map { SpokaneAPIClient(configuration: $0, tokens: tokens) }
        return SpokaneSyncCoordinator(client: client, store: FileOutboxStore(url: outboxURL))
    }
}
