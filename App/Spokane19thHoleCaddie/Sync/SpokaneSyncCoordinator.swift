import Foundation
import SpokaneGolfCore

/// A queue read plus a golfer-readable storage warning. A damaged file is moved aside when possible, never mistaken
/// for an empty queue that can safely be overwritten.
struct SpokaneOutboxLoad: Sendable {
    let outbox: SpokaneScoreOutbox
    let problem: String?
}

/// Where the unsent scores are kept between launches.
protocol SpokaneOutboxStore: Sendable {
    func load() -> SpokaneScoreOutbox
    func loadResult() -> SpokaneOutboxLoad
    func save(_ outbox: SpokaneScoreOutbox) throws
}

extension SpokaneOutboxStore {
    func loadResult() -> SpokaneOutboxLoad { SpokaneOutboxLoad(outbox: load(), problem: nil) }
}

/// One JSON file in the app's own folder, written atomically so a crash never leaves half a queue.
final class FileOutboxStore: SpokaneOutboxStore, @unchecked Sendable {
    let url: URL
    private let lock = NSLock()
    private var blockedProblem: String?

    init(url: URL) { self.url = url }

    func loadResult() -> SpokaneOutboxLoad {
        guard let data = FileManager.default.contents(atPath: url.path) else {
            return SpokaneOutboxLoad(outbox: SpokaneScoreOutbox(), problem: nil)
        }
        do {
            return SpokaneOutboxLoad(outbox: try SpokaneSync.decoder().decode(SpokaneScoreOutbox.self, from: data), problem: nil)
        } catch {
            let quarantined = url.deletingPathExtension().appendingPathExtension("unreadable-\(UUID().uuidString).json")
            do {
                try FileManager.default.moveItem(at: url, to: quarantined)
                return SpokaneOutboxLoad(
                    outbox: SpokaneScoreOutbox(),
                    problem: "Your saved offline scores could not be read. The damaged copy was kept on this phone."
                )
            } catch {
                lock.withLock { blockedProblem = "Your saved offline scores could not be read or protected. Nothing will be overwritten." }
                return SpokaneOutboxLoad(outbox: SpokaneScoreOutbox(), problem: blockedProblem)
            }
        }
    }

    func load() -> SpokaneScoreOutbox { loadResult().outbox }

    func save(_ outbox: SpokaneScoreOutbox) throws {
        if let problem = lock.withLock({ blockedProblem }) { throw SpokaneOutboxStoreError.unsafeToOverwrite(problem) }
        let data = try SpokaneSync.encoder().encode(outbox)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
    }
}

enum SpokaneOutboxStoreError: Error, Equatable {
    case unsafeToOverwrite(String)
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
    /// False when the discard could not be written to disk; those scores stay queued so they are not lost silently.
    let discardedScoresSaved: Bool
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
        /// Non-nil when the queue on disk needs attention. The in-memory queue remains the safe copy.
        var storageProblem: String?
    }

    private let client: SpokaneAPIClient?
    private let store: SpokaneOutboxStore
    private let now: @Sendable () -> Date
    private var outbox: SpokaneScoreOutbox
    private var isFlushing = false
    private var storageProblem: String?

    /// `client` is nil when the build has no server address.
    init(client: SpokaneAPIClient?, store: SpokaneOutboxStore, now: @escaping @Sendable () -> Date = { Date() }) {
        self.client = client
        self.store = store
        self.now = now
        let loaded = store.loadResult()
        self.outbox = loaded.outbox
        self.storageProblem = loaded.problem
    }

    /// Every unsent score on the phone, whoever entered it.
    var pendingCount: Int { outbox.count }

    /// The signed-in golfer's unsent scores for one outing, oldest first. Empty when sharing is off or nobody is
    /// signed in. The Shared screen shows these as "waiting for a connection"; it never offers to clear them, because
    /// the server does not have them yet.
    func pendingScores(outingCode: String) -> [PendingScorePost] {
        guard let identity = client?.identity else { return [] }
        return outbox.pending(forAuthor: identity.golferId, tenantId: identity.tenantId)
            .filter { $0.outingCode.uppercased() == outingCode.uppercased() }
    }

    private func remainingForSignedInGolfer() -> Int {
        guard let identity = client?.identity else { return 0 }
        return outbox.pending(forAuthor: identity.golferId, tenantId: identity.tenantId).count
    }

    /// Records a score as the signed-in golfer and tries to send. A no-op (nothing is queued) when sharing is off or nobody is signed in.
    @discardableResult
    func queueScore(outingCode: String, hole: Int, strokes: Int, golferId: String? = nil, putts: Int? = nil) async throws -> Report {
        guard let client else { return Report(skipped: .notConfigured, storageProblem: storageProblem) }
        guard let identity = client.identity else { return Report(skipped: .signedOut, storageProblem: storageProblem) }
        let before = outbox
        do {
            try outbox.enqueue(outingCode: outingCode, hole: hole, strokes: strokes, golferId: golferId,
                               authorGolferId: identity.golferId, tenantId: identity.tenantId, at: now(), putts: putts)
            try store.save(outbox)
            storageProblem = nil
        } catch {
            outbox = before
            storageProblem = "The score could not be saved on this phone, so it was not queued."
            throw error
        }
        return await flush()
    }

    /// What taking back a still-unsent score did.
    enum CancelResult: Equatable, Sendable {
        /// The score was waiting and is gone; it can never reach the server now.
        case cancelled
        /// Nothing was waiting for that hole (it already went up, or was never queued).
        case nothingWaiting
        /// The queue file could not be rewritten, so the score is still waiting and may still go up.
        case notSaved
    }

    /// Takes back one of the signed-in golfer's scores that has not reached the server yet — the on-course mirror's
    /// half of an undo. Only a score still waiting in the queue can be taken back; what the server already has is not
    /// in the queue, so the group's card can never be touched here. Another golfer's waiting scores are never matched.
    @discardableResult
    func cancelQueued(outingCode: String, hole: Int, golferId: String? = nil) -> CancelResult {
        guard let identity = client?.identity else { return .nothingWaiting }
        guard let post = outbox.pending(forAuthor: identity.golferId, tenantId: identity.tenantId)
            .first(where: { $0.outingCode.uppercased() == outingCode.uppercased() && $0.hole == hole && $0.golferId == golferId })
        else { return .nothingWaiting }
        let before = outbox
        outbox.remove(post)
        do {
            try store.save(outbox)
            storageProblem = nil
            return .cancelled
        } catch {
            outbox = before
            storageProblem = "A waiting score could not be taken back on this phone, so it may still be sent."
            return .notSaved
        }
    }

    /// Sends the signed-in golfer's queued scores oldest first. Other golfers' scores are never touched. Stops at the first
    /// sign the network is down or the golfer must sign in again. Also retries any sign-out the server has not confirmed.
    @discardableResult
    func flush() async -> Report {
        guard let client else { return Report(skipped: .notConfigured, storageProblem: storageProblem) }
        await client.retryPendingRevocations()
        // Identity and token are captured together, once. Every send in this pass uses exactly this token, and only for
        // scores this golfer on this tenant entered, so a session change mid-flush can never send a score under the new account.
        guard let session = client.currentSession() else { return Report(remaining: 0, skipped: .signedOut, storageProblem: storageProblem) }
        guard !isFlushing else { return Report(remaining: remainingForSignedInGolfer(), skipped: .alreadySyncing, storageProblem: storageProblem) }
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
                _ = try await client.putScore(code: code, SyncScoreRequest(hole: post.hole, strokes: post.strokes, golferId: post.golferId, putts: post.putts), using: session)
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
        report.storageProblem = storageProblem
        return report
    }

    /// Explicit sign-out: throws away this golfer's unsent scores (and says how many), forgets the session at once, and
    /// tells the server. If the server cannot be reached the revocation is kept and retried on the next sync.
    func signOut() async -> SpokaneSignOutReport {
        guard let client else { return SpokaneSignOutReport(discardedScores: 0, serverRevoked: true, revocationSaved: true, discardedScoresSaved: true) }
        var discarded = 0
        var discardedSaved = true
        if let identity = client.identity {
            let before = outbox
            discarded = outbox.discard(forAuthor: identity.golferId, tenantId: identity.tenantId)
            do {
                try store.save(outbox)
                storageProblem = nil
            } catch {
                outbox = before
                discarded = 0
                discardedSaved = false
                storageProblem = "The discarded scores could not be removed from this phone, so they stayed queued."
            }
        }
        let outcome = await client.logout()
        return SpokaneSignOutReport(discardedScores: discarded, serverRevoked: outcome.serverRevoked,
                                    revocationSaved: outcome.revocationSaved, discardedScoresSaved: discardedSaved)
    }

    private func finish(_ post: PendingScorePost) {
        let before = outbox
        outbox.remove(post)
        do {
            try store.save(outbox)
            storageProblem = nil
        } catch {
            // The server accepted the score, but removing it locally failed. Keep it queued so a restart retries rather
            // than losing the record; the next flush reports the storage problem to the caller.
            outbox = before
            storageProblem = "A sent score could not be removed from the offline queue on this phone."
        }
    }
}

/// Builds the sync pieces for a running app. Without a `SpokaneAPIBaseURL` the coordinator has no client and does nothing.
enum SpokaneSyncServices {
    static func makeCoordinator(bundle: Bundle = .main, outboxURL: URL, tokens: SpokaneTokenStore) -> SpokaneSyncCoordinator {
        let client = SpokaneAPIConfiguration.fromBundle(bundle).map { SpokaneAPIClient(configuration: $0, tokens: tokens) }
        return SpokaneSyncCoordinator(client: client, store: FileOutboxStore(url: outboxURL))
    }

    /// Builds the Shared screen's model with the app's real stores: one client and one offline queue, shared by the
    /// screen and (in a later phase) the on-course score sync. Without a `SpokaneAPIBaseURL` the model has no client
    /// and the screen says sharing is off. The outbox's folder is created up front so the first save cannot fail.
    /// Main-actor because the model is; the app's entry point is too.
    @MainActor
    static func makeSharedOutingModel(bundle: Bundle = .main, outboxURL: URL, tokens: any SpokaneTokenStore,
                                      defaults: UserDefaults = .standard) -> SharedOutingModel {
        try? FileManager.default.createDirectory(at: outboxURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let client = SpokaneAPIConfiguration.fromBundle(bundle).map { SpokaneAPIClient(configuration: $0, tokens: tokens) }
        let coordinator = SpokaneSyncCoordinator(client: client, store: FileOutboxStore(url: outboxURL))
        return SharedOutingModel(client: client, coordinator: coordinator, defaults: defaults)
    }

    /// The Play tab's survey model (phase 8). Same client construction as everywhere else; with no server address it
    /// has no client and the survey section simply never appears.
    @MainActor
    static func makeCourseSurveyModel(bundle: Bundle = .main, tokens: any SpokaneTokenStore) -> CourseSurveyModel {
        let client = SpokaneAPIConfiguration.fromBundle(bundle).map { SpokaneAPIClient(configuration: $0, tokens: tokens) }
        return CourseSurveyModel(client: client)
    }
}
