import Foundation
import Observation
import SpokaneGolfCore

/// Observable wrapper around the single `RoundSessionStore`. All session rules live in the store;
/// this class republishes its results so SwiftUI redraws.
@MainActor
@Observable
final class AppSessionModel {
    /// Launch argument used by UI tests to start from the default state (Caddie pane, hole 1) with no saved scene state.
    static let uiTestingResetArgument = "--uitesting-reset"
    static var isUITestingReset: Bool { ProcessInfo.processInfo.arguments.contains(uiTestingResetArgument) }

    private let store: RoundSessionStore

    private(set) var state: RoundSessionState
    private(set) var layoutMode: LayoutMode
    private(set) var activeRound: Round?
    private(set) var nassau: NassauResult?
    private(set) var skins: SkinsResult?
    private(set) var grossLeaderboard: [LeaderboardEntry] = []
    private(set) var netLeaderboard: [LeaderboardEntry] = []
    /// On-device Swing Coach state. Lives here, not in a view, so fold and unfold never lose it.
    let swingCoach: SwingCoachModel

    init(store: RoundSessionStore = RoundSessionStore()) {
        self.store = store
        self.swingCoach = SwingCoachModel()
        self.state = store.state
        self.layoutMode = store.layoutMode
        refresh()
    }

    var selectedCourse: SpokaneCourse { state.selectedCourseID }
    var selectedHole: Int { state.selectedHole }
    var selectedPane: SessionPane { state.selectedPane }
    var leaderboardMode: LeaderboardMode { state.leaderboardMode }
    var caddieMode: CaddieMode { state.caddieMode }

    func selectCourse(_ course: SpokaneCourse) {
        // `course` comes from the closed SpokaneCourse enum, so the allowlist check cannot fail here.
        try? store.selectCourse(course.rawValue)
        refresh()
    }

    func selectHole(_ hole: Int) {
        store.selectHole(hole)
        refresh()
    }

    func selectLeaderboardMode(_ mode: LeaderboardMode) {
        store.selectLeaderboardMode(mode)
        refresh()
    }

    func selectCaddieMode(_ mode: CaddieMode) {
        store.selectCaddieMode(mode)
        refresh()
    }

    func selectPane(_ pane: SessionPane) {
        store.selectPane(pane)
        refresh()
    }

    /// Records a score. Out-of-range values are ignored; the UI only offers valid steps.
    func enterScore(player: String, hole: Int, strokes: Int) {
        try? store.enterScore(player: player, hole: hole, strokes: strokes)
        refresh()
    }

    /// Window geometry changed (fold, unfold, rotation). Only the layout mode is updated.
    func handleWindowResize(width: Double, trailingSafeInset: Double, leadingSafeInset: Double) {
        store.handleWindowResize(width: width, trailingSafeInset: trailingSafeInset, leadingSafeInset: leadingSafeInset)
        layoutMode = store.layoutMode
    }

    func encodedState() -> Data {
        (try? store.encodedState()) ?? Data()
    }

    func restore(from data: Data) {
        guard (try? store.restore(from: data)) != nil else { return }
        refresh()
    }

    private func refresh() {
        state = store.state
        activeRound = store.activeRound
        nassau = store.nassau()
        skins = store.skins()
        grossLeaderboard = store.leaderboard(mode: .gross)
        netLeaderboard = store.leaderboard(mode: .net)
    }
}
