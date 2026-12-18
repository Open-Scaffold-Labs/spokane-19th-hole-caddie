import Foundation
import Observation
import SpokaneGolfCore

/// Drives the Shared screen on the 19th Hole: the one outing this phone follows, seen exactly as the group sees it.
///
/// The trust rules are the server's; the screen only shows them: whoever started the outing sets the games, the terms
/// lock at the first score, scores can be corrected and cleared until the outing finishes (every change is recorded),
/// and the final settlement is stored for good. Every write answers with the fresh outing view, so after each action
/// the screen holds what the server holds. The phone keeps only the outing code between launches, never a copy of the
/// scores. Scores entered offline wait in the same signed-in-golfer queue Voice Caddie scoring uses.
///
/// The on-course card joins in through `mirrorOwnCard`: while this phone follows an outing at the course being
/// played, the golfer's own hole scores (quick scoring and Voice Caddie alike) flow into the same queue. Undo on
/// the phone takes back what has not been sent yet (a still-queued mirrored score is cancelled, exactly like
/// Android), but never clears what the group already has — clearing that stays this screen's confirming,
/// always-online act.
///
/// This file is compiled and tested on Linux by scripts/sync-compile-check.sh, like the rest of this folder: no
/// SwiftUI, no UIKit, no network types (the client owns those).
@MainActor
@Observable
final class SharedOutingModel {
    /// Where the followed outing's code is kept between launches. Only the code; the outing itself is always re-read.
    private static let codeKey = "spokane.sharedOutingCode.v1"

    private let client: SpokaneAPIClient?
    private let coordinator: SpokaneSyncCoordinator?
    private let defaults: UserDefaults

    /// The outing as the server last told it. Nil means this phone follows no outing.
    private(set) var view: SyncOutingView?
    /// Who is signed in, for the account line. Stays nil until `me()` answers; the screen copes.
    private(set) var accountName: String?
    private(set) var accountEmail: String?
    /// A write (sign-in, save, clear, finalize) is running; the screen dims its buttons.
    private(set) var isBusy = false
    /// A re-read of the outing is running.
    private(set) var isRefreshing = false
    /// The signed-in golfer's scores for the followed outing that have not reached the server yet.
    private(set) var queued: [PendingScorePost] = []
    /// The signed-in golfer's unsent scores across all outings, for the sign-out warning.
    private(set) var pendingCount = 0
    /// The last thing that needs saying, in the server's own words when it said them. Shown until dismissed or replaced.
    private(set) var notice: String?

    init(client: SpokaneAPIClient?, coordinator: SpokaneSyncCoordinator?, defaults: UserDefaults = .standard) {
        self.client = client
        self.coordinator = coordinator
        self.defaults = defaults
    }

    // MARK: Reading the state

    /// False in the shipped build (no server address): the hub hides the Shared tab, and the screen explains itself if
    /// it ever shows anyway.
    var isAvailable: Bool { client != nil }
    var isSignedIn: Bool { client?.isSignedIn ?? false }
    var myGolferId: String? { client?.identity?.golferId }
    /// The code of the outing this phone follows, if any.
    var savedCode: String? { defaults.string(forKey: Self.codeKey) }

    /// The link friends open to join the followed outing, for the invite card and its QR code. Nil when sharing is
    /// off or no outing is followed.
    var joinLink: URL? {
        guard let client, let code = view?.outing.code else { return nil }
        return client.joinLink(forCode: code)
    }

    /// How often the Shared screen re-reads the outing while it is on screen in the foreground — the same cadence
    /// the Android 19th Hole tab polls at.
    static let pollIntervalSeconds: Double = 5

    var iAmCreator: Bool {
        guard let view, let me = myGolferId else { return false }
        return view.outing.createdByGolferId == me
    }

    /// Why the games cannot be edited right now, or nil when the signed-in creator can edit them (before the first
    /// score locks them). Everyone always sees the same terms; this only governs the editor.
    var gamesEditBlock: String? {
        guard let view else { return nil }
        if !isSignedIn { return "Sign in to change the games." }
        if view.outing.status == .final { return "The outing is finished, so its games are settled." }
        if view.outing.createdByGolferId != myGolferId {
            return "Only the person who started the outing can set its games. Everyone sees the same terms."
        }
        if view.outing.gamesLocked == true {
            return "The games locked when the first score was posted. Everyone is playing the terms shown here."
        }
        return nil
    }

    /// Who this screen lets you score for: your own card, or anyone's when you started the outing (the web's rule).
    func canScore(_ golferId: String) -> Bool {
        guard isSignedIn, view?.outing.status == .open else { return false }
        return golferId == myGolferId || iAmCreator
    }

    func name(for golferId: String) -> String {
        view?.players.first { $0.golferId == golferId }?.name ?? "A golfer"
    }

    func score(golferId: String, hole: Int) -> Int? {
        view?.scores.first { $0.golferId == golferId && $0.hole == hole }?.strokes
    }

    /// "Mike pays Dale $12.50" per transfer, exactly as the web words it.
    var transferLines: [String] {
        guard let view else { return [] }
        return view.settlement.transfers.map { "\(name(for: $0.from)) pays \(name(for: $0.to)) \(centsToDollarsString($0.cents))" }
    }

    /// The settlement status of one game as the web words it, plus the server's note when it sent one.
    func gameStatusLine(_ game: SyncGameSettlement) -> String {
        let words: String
        switch game.status {
        case .settled: words = "Settled"
        case .inProgress: words = "Not finished"
        case .needsSetup: words = "Needs setup"
        case .voided: words = "Voided"
        }
        return game.message.map { "\(words). \($0)" } ?? words
    }

    /// One score-history entry as a sentence. A clear carries no strokes; every other kind does.
    func eventLine(_ event: SyncScoreEvent) -> String {
        let who = name(for: event.golferId)
        let byActor = event.actorGolferId == event.golferId ? "" : " by \(name(for: event.actorGolferId))"
        switch event.kind {
        case .entered: return "\(who) entered \(event.strokes ?? 0) on hole \(event.hole)\(byActor)"
        case .corrected: return "\(who)'s hole \(event.hole) was corrected to \(event.strokes ?? 0)\(byActor)"
        case .cleared: return "\(who)'s hole \(event.hole) was cleared\(byActor)"
        case .restored: return "\(who)'s hole \(event.hole) was restored at \(event.strokes ?? 0)\(byActor)"
        }
    }

    /// "hole 3 (5), hole 7 (4)" — the signed-in golfer's scores for this outing still waiting for a connection.
    var queuedLine: String? {
        guard !queued.isEmpty else { return nil }
        return queued.map { "hole \($0.hole) (\($0.strokes))" }.joined(separator: ", ")
    }

    /// "+2", "E", "-1" for the leaderboard, as the web formats it.
    static func toParString(_ toPar: Int) -> String {
        toPar == 0 ? "E" : (toPar > 0 ? "+\(toPar)" : "\(toPar)")
    }

    func dismissNotice() { notice = nil }

    // MARK: Catching up

    /// The screen appeared: catch up with the account, the followed outing and the offline queue.
    func appear() async {
        guard isAvailable else { return }
        if isSignedIn {
            await loadAccount()
            if isSignedIn, savedCode != nil { await refresh() }
        }
        await refreshQueued()
    }

    private func loadAccount() async {
        guard let client else { return }
        if let me = try? await client.me() {
            accountName = me.name
            accountEmail = me.email
        }
    }

    /// Re-reads the outing from the server. First sends any scores still waiting in the offline queue, so what comes
    /// back already includes them. A vanished outing (404) is forgotten; a lost connection keeps the last view.
    func refresh() async {
        guard let client, isSignedIn, !isRefreshing,
              let codeText = savedCode, let code = OutingCode(codeText) else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        if let coordinator { _ = await coordinator.flush() }
        do {
            view = try await client.outing(code: code)
        } catch let error as SpokaneAPIError {
            if case .server(404, _, _) = error {
                view = nil
                defaults.removeObject(forKey: Self.codeKey)
                notice = error.message
            } else if case .offline = error {
                // Keep the last view; the screen says "waiting" through the queue line. Only explain when there is
                // nothing to show at all.
                if view == nil { notice = error.message }
            } else {
                notice = error.message
            }
        } catch {}
        await refreshQueued()
    }

    private func refreshQueued() async {
        guard let coordinator else { queued = []; pendingCount = 0; return }
        if let code = view?.outing.code ?? savedCode {
            queued = await coordinator.pendingScores(outingCode: code)
        } else {
            queued = []
        }
        pendingCount = await coordinator.pendingCount
    }

    // MARK: Account

    func signIn(email: String, password: String) async {
        guard let client else { return }
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.looksLikeEmail(trimmed), !password.isEmpty else {
            notice = "Enter the email and password for your account."
            return
        }
        let ok = await run {
            _ = try await client.login(SyncLoginRequest(email: trimmed, password: password))
        }
        guard ok else { return }
        await loadAccount()
        if savedCode != nil { await refresh() }
        await refreshQueued()
    }

    func register(name: String, email: String, password: String) async {
        guard let client else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            notice = "Enter your name so the group knows who you are."
            return
        }
        guard Self.looksLikeEmail(trimmedEmail) else {
            notice = "That does not look like an email address."
            return
        }
        guard password.count >= 10 else {
            notice = "Passwords are at least 10 characters."
            return
        }
        let ok = await run {
            _ = try await client.register(SyncRegisterRequest(email: trimmedEmail, password: password, name: trimmedName))
        }
        guard ok else { return }
        await loadAccount()
        if savedCode != nil { await refresh() }
        await refreshQueued()
    }

    /// Signs out on this phone and tells the server. Unsent scores of this golfer are discarded and counted in the
    /// notice; the followed outing is forgotten (it keeps the scores it already has).
    func signOut() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        notice = nil
        let report = await coordinator?.signOut()
        view = nil
        queued = []
        pendingCount = 0
        accountName = nil
        accountEmail = nil
        lastMirroredCard = [:]
        defaults.removeObject(forKey: Self.codeKey)
        guard let report else { return }
        var lines: [String] = []
        if report.discardedScores > 0 {
            let noun = report.discardedScores == 1 ? "score" : "scores"
            let verb = report.discardedScores == 1 ? "was" : "were"
            lines.append("\(report.discardedScores) \(noun) that had not reached the server \(verb) discarded.")
        }
        if !report.discardedScoresSaved {
            lines.append("Some unsent scores could not be removed, so they stayed queued on this phone.")
        }
        if !report.revocationSaved {
            lines.append("The server could not be told; the session there expires on its own.")
        }
        if !lines.isEmpty { notice = "Signed out. " + lines.joined(separator: " ") }
    }

    // MARK: Following an outing

    func createOuting(course: SpokaneCourse) async {
        guard let client, isSignedIn else { return }
        _ = await run {
            adopt(try await client.createOuting(course: course))
        }
    }

    func join(codeText: String) async {
        guard let client, isSignedIn else { return }
        guard let code = OutingCode(codeText) else {
            notice = "That does not look like an outing code. Codes are 4 to 8 letters and digits."
            return
        }
        _ = await run {
            adopt(try await client.join(outingCode: code))
        }
    }

    /// Stops following the outing on this phone. The outing itself is untouched and keeps every score it has; rejoin
    /// any time with the code. Nothing is sent anywhere.
    func leaveOuting() {
        view = nil
        queued = []
        lastMirroredCard = [:]
        defaults.removeObject(forKey: Self.codeKey)
    }

    private func adopt(_ updated: SyncOutingView) {
        view = updated
        lastMirroredCard = [:]
        defaults.set(updated.outing.code, forKey: Self.codeKey)
    }

    // MARK: Scores

    /// Enters a score on the shared card. Offline-first: it lands in the signed-in golfer's queue and goes up when
    /// there is a connection; once the server has it, the card re-reads the outing so it shows what the group sees.
    /// The creator can score anyone's card; everyone else scores their own.
    func saveScore(hole: Int, strokes: Int, for golferId: String? = nil) async {
        guard let coordinator, let current = view, isSignedIn, !isBusy else { return }
        let target = golferId ?? myGolferId
        guard let target, canScore(target) else { return }
        guard SpokaneSync.holeRange.contains(hole), SpokaneSync.strokeRange.contains(strokes) else { return }
        guard current.outing.status == .open else {
            notice = "The outing is finished, so its scores are settled."
            return
        }
        isBusy = true
        defer { isBusy = false }
        // Scoring yourself sends no golferId; the creator scoring someone else sends theirs.
        let outgoingGolferId = golferId.flatMap { $0 == myGolferId ? nil : $0 }
        do {
            let report = try await coordinator.queueScore(outingCode: current.outing.code, hole: hole, strokes: strokes,
                                                          golferId: outgoingGolferId)
            // A score the server refused for good (the outing finished, say) is dropped from the queue: say why.
            if let dropped = report.dropped.first { notice = dropped.message }
            await refreshQueued()
            if report.sent > 0 { await refresh() }
        } catch {
            notice = "The score could not be saved on this phone."
        }
    }

    /// Clears a score through the server: it stays as a tombstone on the outing's record and stops counting on the
    /// leaderboard and the tab; re-entering the hole restores it. Needs a connection — there is no offline clear, so
    /// the card can never show a hole as cleared while the group still has it.
    func clearScore(hole: Int, for golferId: String? = nil) async {
        guard let client, view != nil, isSignedIn, let code = OutingCode(view?.outing.code ?? "") else { return }
        let target = golferId ?? myGolferId
        guard let target, canScore(target) else { return }
        guard SpokaneSync.holeRange.contains(hole) else { return }
        let outgoingGolferId = golferId.flatMap { $0 == myGolferId ? nil : $0 }
        _ = await run {
            self.view = try await client.clearScore(code: code, SyncScoreClearRequest(hole: hole, golferId: outgoingGolferId))
            self.notice = "Score cleared. It no longer counts, the clear is recorded in the outing's score history, and re-entering the hole brings the score back."
        }
    }

    // MARK: Mirroring the on-course card

    /// The holes of the golfer's own card that the followed outing does not have yet (or has differently), and the
    /// outing they belong to. Nil when there is nothing to mirror: no outing followed, nobody signed in, the outing
    /// is finished, or the round is at a different course. Pure: says what would go, sends nothing.
    func mirroredChanges(_ scores: [Int: Int], course: SpokaneCourse, putts: [Int: Int] = [:]) -> (code: String, holes: [Int: Int])? {
        guard let current = view, let myId = myGolferId, isSignedIn,
              current.outing.status == .open, current.outing.courseSlug == course,
              canScore(myId) else { return nil }
        let holes = scores.filter { entry in
            guard SpokaneSync.holeRange.contains(entry.key), SpokaneSync.strokeRange.contains(entry.value) else { return false }
            let shared = current.scores.first { $0.golferId == myId && $0.hole == entry.key }
            if shared?.strokes != entry.value { return true }
            // Strokes already match: still send when this phone has putts the shared scorecard does not show yet.
            if let mine = putts[entry.key], (0...10).contains(mine), shared?.putts != mine { return true }
            return false
        }
        return holes.isEmpty ? nil : (current.outing.code, holes)
    }

    /// Putts the mirror sends with each hole. Only holes on the card count, and only putts from 0 to 10.
    private func mirroredPutts(_ scores: [Int: Int], _ putts: [Int: Int]) -> [Int: Int] {
        putts.filter { scores[$0.key] != nil && (0...10).contains($0.value) }
    }

    /// The card the mirror last saw at the followed outing's course, so a hole that leaves the card (an undo) can
    /// take back its still-unsent mirror. Kept only in memory: the undo that matters always funnels through here
    /// the moment it happens.
    private var lastMirroredCard: [Int: Int] = [:]
    /// The tail of the mirror's one-at-a-time chain. An undo and a re-entry can arrive a beat apart; chaining keeps
    /// their cancel-then-send order no matter which order the tasks would otherwise run in.
    private var mirrorTail: Task<Void, Never>?

    /// GolferSession hands the golfer's own card here after every change (quick scoring, Voice Caddie, undo and
    /// redo all funnel through the same spot). Scores the group does not have yet go into the same offline queue
    /// the Shared screen uses. A hole that left the card takes back its still-queued mirror, so the group never
    /// sees a score the golfer undid. What the group already has is left alone: undoing a score on the phone never
    /// clears it for the group, because there is no offline clear.
    func mirrorOwnCard(_ scores: [Int: Int], course: SpokaneCourse, putts: [Int: Int] = [:]) {
        let tail = mirrorTail
        let task = Task {
            await tail?.value
            await mirror(scores, course: course, putts: putts)
        }
        mirrorTail = task
    }

    /// The mirror's serial body, one card-change at a time (tests drive it directly). The undo half runs before the
    /// send half, and both are pinned to the outing the card was handed in for.
    func mirror(_ scores: [Int: Int], course: SpokaneCourse, putts: [Int: Int] = [:]) async {
        guard let current = view, let myId = myGolferId, isSignedIn,
              current.outing.status == .open, current.outing.courseSlug == course,
              canScore(myId) else { return }
        // Undo half: a hole that was on the card and no longer is has its still-waiting mirror taken back. Only
        // holes the mirror saw leave the card count, so a score queued from the Shared screen (which never touches
        // the Play card) is never taken back here. Cancels are keyed to the captured code on purpose: the undo
        // already happened on the card, so it is honoured even if the phone has moved on mid-flight.
        let removed = Set(lastMirroredCard.keys).subtracting(scores.keys)
        lastMirroredCard = scores
        if !removed.isEmpty, let coordinator {
            var stillWaiting: [Int] = []
            for hole in removed.sorted() {
                if await coordinator.cancelQueued(outingCode: current.outing.code, hole: hole) == .notSaved {
                    stillWaiting.append(hole)
                }
            }
            if !stillWaiting.isEmpty {
                let list = stillWaiting.map { "hole \($0)" }.joined(separator: ", ")
                notice = "The undo of \(list) could not be saved on this phone, so it may still reach the group. Clear it here once it does."
            }
            await refreshQueued()
        }
        // Send half: unchanged from before — the holes the group does not have yet, one by one.
        if let change = mirroredChanges(scores, course: course, putts: putts) {
            await flushMirrored(change.holes, outingCode: change.code, putts: mirroredPutts(scores, putts))
        }
    }

    /// Sends mirrored holes one by one (usually it is one; a burst while offline flushes oldest first). Stops when
    /// the phone has moved on to another outing, so yesterday's scores can never land in today's.
    func flushMirrored(_ holes: [Int: Int], outingCode: String, putts: [Int: Int] = [:]) async {
        guard let coordinator, view?.outing.code == outingCode else { return }
        var sent = 0
        for hole in holes.keys.sorted() {
            guard let strokes = holes[hole] else { continue }
            do {
                let report = try await coordinator.queueScore(outingCode: outingCode, hole: hole, strokes: strokes, putts: putts[hole])
                sent += report.sent
                if let dropped = report.dropped.first { notice = dropped.message }
            } catch {
                notice = "The score could not be saved on this phone."
            }
        }
        await refreshQueued()
        if sent > 0 { await refresh() }
    }

    // MARK: Games and finishing

    /// Saves one game's terms as the creator, before the first score locks them. Only that game is sent (the server
    /// upserts), with the version the edit was based on, so a save built on stale terms comes back as a plain refusal
    /// and the terms everyone sees are re-read.
    func saveGame(_ input: SyncGameInput) async {
        guard let client, let current = view, gamesEditBlock == nil, !isBusy,
              let code = OutingCode(current.outing.code) else { return }
        // The server requires the version the save is based on. A view without one (an older server) is read again first.
        guard let baseVersion = current.gamesVersion else {
            notice = "These games need a refresh before they can be saved. Try again in a moment."
            await refresh()
            return
        }
        isBusy = true
        defer { isBusy = false }
        notice = nil
        do {
            view = try await client.putGames(code: code, SyncGamesRequest(games: [input], baseVersion: baseVersion))
        } catch let error as SpokaneAPIError {
            notice = error.message
            if case .server(409, _, _) = error {
                // The terms changed under the edit (or locked): show what everyone else already sees.
                await refresh()
            }
        } catch {
            notice = "The games could not be saved right now. Try again in a moment."
        }
    }

    /// Finishes the outing for everyone: scores and games stop changing and the settlement is stored for good. Games
    /// that cannot settle (Wolf needs the tee shots) are voided and pay nothing. Games still in progress make the
    /// server refuse, with its own plain message.
    func finalizeOuting() async {
        guard let client, let current = view, iAmCreator, current.outing.status == .open, !isBusy,
              let code = OutingCode(current.outing.code) else { return }
        let voids = current.settlement.games.filter { $0.status == .needsSetup }.map(\.gameKind)
        let voidGames: [GameKind]? = voids.isEmpty ? nil : voids
        _ = await run {
            self.view = try await client.finalize(code: code, voidGames: voidGames)
            self.notice = "The outing is finished. The settlement is final and stays on the outing's record."
        }
    }

    // MARK: Plumbing

    /// Runs one write with the busy flag and the shared error wording. True when the work finished, false when it
    /// threw (the notice then says why) or another write is already running.
    @discardableResult
    private func run(_ work: () async throws -> Void) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        notice = nil
        do {
            try await work()
            return true
        } catch let error as SpokaneAPIError {
            notice = error.message
        } catch is CancellationError {
            // A cancelled write says nothing; the golfer can simply try again.
        } catch {
            notice = "That could not be done right now. Try again in a moment."
        }
        return false
    }

    /// The web's rule: no spaces, exactly one @, a dot in the domain.
    static func looksLikeEmail(_ email: String) -> Bool {
        guard !email.contains(where: { $0.isWhitespace }) else { return false }
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty else { return false }
        let domain = parts[1]
        guard let dot = domain.lastIndex(of: ".") else { return false }
        return dot > domain.startIndex && dot < domain.index(before: domain.endIndex)
    }
}
