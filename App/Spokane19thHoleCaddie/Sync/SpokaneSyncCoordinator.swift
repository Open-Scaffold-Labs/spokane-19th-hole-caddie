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

/// Offline-first score sync. Scores go into a local queue first and are sent when there is a signed-in golfer and a
/// connection. It does nothing at all when the build has no server address or the golfer is signed out, so the shipped
/// app stays local. Nothing here changes what the golfer sees: the phone's own scorecard is always the source on screen.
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

    var pendingCount: Int { outbox.count }

    /// Records a score and tries to send the queue. A no-op (nothing is queued) when sharing is off or nobody is signed in.
    @discardableResult
    func queueScore(outingCode: String, hole: Int, strokes: Int, golferId: String? = nil) async throws -> Report {
        guard let client else { return Report(remaining: outbox.count, skipped: .notConfigured) }
        guard client.isSignedIn else { return Report(remaining: outbox.count, skipped: .signedOut) }
        try outbox.enqueue(outingCode: outingCode, hole: hole, strokes: strokes, golferId: golferId, at: now())
        try store.save(outbox)
        return await flush()
    }

    /// Sends queued scores oldest first. Stops at the first sign the network is down or the golfer must sign in again.
    @discardableResult
    func flush() async -> Report {
        guard let client else { return Report(remaining: outbox.count, skipped: .notConfigured) }
        guard client.isSignedIn else { return Report(remaining: outbox.count, skipped: .signedOut) }
        guard !isFlushing else { return Report(remaining: outbox.count, skipped: .alreadySyncing) }
        isFlushing = true
        defer { isFlushing = false }

        var report = Report()
        for post in outbox.pending {
            guard let code = OutingCode(post.outingCode) else {
                finish(post)
                continue
            }
            do {
                _ = try await client.putScore(code: code, SyncScoreRequest(hole: post.hole, strokes: post.strokes, golferId: post.golferId))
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
        report.remaining = outbox.count
        return report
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
