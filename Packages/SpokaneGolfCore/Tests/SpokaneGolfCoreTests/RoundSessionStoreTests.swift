import XCTest
@testable import SpokaneGolfCore

final class RoundSessionStoreTests: XCTestCase {
    func testInitialState() {
        let store = RoundSessionStore()
        XCTAssertEqual(store.state.selectedCourseID, .downriver)
        XCTAssertEqual(store.state.selectedHole, 1)
        XCTAssertEqual(store.state.activeRoundID, "sample-downriver-fourball")
        XCTAssertEqual(store.layoutMode, .singlePane)
    }

    func testSelectCourseAcceptsAllowlistAndRejectsOthers() throws {
        let store = RoundSessionStore()
        try store.selectCourse("indian-canyon")
        XCTAssertEqual(store.state.selectedCourseID, .indianCanyon)
        XCTAssertEqual(store.state.activeRoundID, "sample-indian-canyon-skins")
        try store.selectCourse("esmeralda")
        XCTAssertNil(store.state.activeRoundID)
        XCTAssertNil(store.activeRound)
        let before = store.state
        for bad in ["", " ", "DOWNRIVER", "manito", "custom"] {
            XCTAssertThrowsError(try store.selectCourse(bad))
        }
        XCTAssertEqual(store.state, before)
    }

    func testSelectHoleClamps() {
        let store = RoundSessionStore()
        store.selectHole(7)
        XCTAssertEqual(store.state.selectedHole, 7)
        store.selectHole(0)
        XCTAssertEqual(store.state.selectedHole, 1)
        store.selectHole(40)
        XCTAssertEqual(store.state.selectedHole, 18)
        store.selectHole(-3)
        XCTAssertEqual(store.state.selectedHole, 1)
    }

    func testEnterScoreValidatesAndLayersOverSample() throws {
        let store = RoundSessionStore()
        try store.enterScore(player: "dr-drew", hole: 13, strokes: 4)
        XCTAssertEqual(store.activeRound?.scores["dr-drew"]?[13], 4)
        XCTAssertEqual(store.activeRound?.scores["dr-drew"]?[1], 4)
        try store.enterScore(player: "dr-drew", hole: 1, strokes: 6)
        XCTAssertEqual(store.activeRound?.scores["dr-drew"]?[1], 6)
        XCTAssertThrowsError(try store.enterScore(player: "dr-drew", hole: 1, strokes: 0)) { XCTAssertEqual($0 as? RoundError, .invalidStrokes(0)) }
        XCTAssertThrowsError(try store.enterScore(player: "dr-drew", hole: 1, strokes: 16)) { XCTAssertEqual($0 as? RoundError, .invalidStrokes(16)) }
        XCTAssertThrowsError(try store.enterScore(player: "dr-drew", hole: 19, strokes: 4)) { XCTAssertEqual($0 as? RoundError, .invalidHole(19)) }
        XCTAssertThrowsError(try store.enterScore(player: "nobody", hole: 1, strokes: 4)) { XCTAssertEqual($0 as? RoundError, .unknownPlayer("nobody")) }
        XCTAssertNoThrow(try store.enterScore(player: "dr-drew", hole: 2, strokes: 15))
    }

    func testEnterScoreWithoutActiveRoundThrows() throws {
        let store = RoundSessionStore()
        try store.selectCourse("esmeralda")
        XCTAssertThrowsError(try store.enterScore(player: "x", hole: 1, strokes: 4))
    }

    func testResizeSequenceNeverTouchesState() throws {
        let store = RoundSessionStore()
        try store.selectCourse("creek-at-qualchan")
        store.selectHole(12)
        store.selectPane(.nineteenthHole)
        try store.enterScore(player: "qc-juno", hole: 12, strokes: 5)
        let before = store.state
        let beforeData = try store.encodedState()

        store.handleWindowResize(width: 466)
        XCTAssertEqual(store.layoutMode, .singlePane)
        store.handleWindowResize(width: 951, trailingSafeInset: 84)
        XCTAssertEqual(store.layoutMode, DuoLayoutRules.layoutMode(forWindowWidth: 951, trailingSafeInset: 84))
        guard case let .twoPane(leading, gutter, trailing) = store.layoutMode else { return XCTFail("expected two panes") }
        XCTAssertEqual(gutter, PaneFrame(minX: 455, maxX: 495))
        XCTAssertEqual(leading.maxX, 435)
        XCTAssertEqual(trailing, PaneFrame(minX: 515, maxX: 867))
        XCTAssertEqual(store.state, before)
        store.handleWindowResize(width: 466)
        XCTAssertEqual(store.layoutMode, .singlePane)
        XCTAssertEqual(store.state, before)
        XCTAssertEqual(try store.encodedState(), beforeData)
    }

    func testStateCodableRoundTrip() throws {
        let store = RoundSessionStore()
        try store.selectCourse("indian-canyon")
        store.selectHole(9)
        store.selectPane(.nineteenthHole)
        try store.enterScore(player: "ic-gray", hole: 10, strokes: 3)
        let data = try store.encodedState()

        let restored = RoundSessionStore()
        try restored.restore(from: data)
        XCTAssertEqual(restored.state, store.state)
        XCTAssertEqual(restored.activeRound, store.activeRound)

        let decoded = try JSONDecoder().decode(RoundSessionState.self, from: data)
        XCTAssertEqual(decoded, store.state)
    }

    func testRestoreRejectsBadDataAndNonSpokaneCourse() throws {
        let store = RoundSessionStore()
        store.selectHole(5)
        let before = store.state
        XCTAssertThrowsError(try store.restore(from: Data("not json".utf8)))
        let bad = Data(#"{"selectedCourseID":"pebble","selectedHole":1,"enteredScores":{},"selectedPane":"caddie"}"#.utf8)
        XCTAssertThrowsError(try store.restore(from: bad))
        XCTAssertEqual(store.state, before)
    }

    func testRestoreRepairsUnknownRoundAndClampsHole() throws {
        let json = Data(#"{"selectedCourseID":"downriver","activeRoundID":"gone","selectedHole":99,"enteredScores":{},"selectedPane":"caddie"}"#.utf8)
        let store = RoundSessionStore()
        try store.restore(from: json)
        XCTAssertEqual(store.state.activeRoundID, "sample-downriver-fourball")
        XCTAssertEqual(store.state.selectedHole, 18)
    }

    func testRestoreRepairsRoundFromAnotherCourse() throws {
        let json = Data(#"{"selectedCourseID":"indian-canyon","activeRoundID":"sample-downriver-fourball","selectedHole":3,"enteredScores":{},"selectedPane":"caddie"}"#.utf8)
        let store = RoundSessionStore()
        try store.restore(from: json)
        XCTAssertEqual(store.state.selectedCourseID, .indianCanyon)
        XCTAssertEqual(store.state.activeRoundID, "sample-indian-canyon-skins")
        // A course with no sample round clears the active round.
        let none = Data(#"{"selectedCourseID":"esmeralda","activeRoundID":"sample-downriver-fourball","selectedHole":3,"enteredScores":{},"selectedPane":"caddie"}"#.utf8)
        try store.restore(from: none)
        XCTAssertNil(store.state.activeRoundID)
        XCTAssertNil(store.activeRound)
    }

    func testInitRepairsMismatchedState() {
        let store = RoundSessionStore(state: RoundSessionState(
            selectedCourseID: .creekAtQualchan, activeRoundID: "sample-downriver-fourball", selectedHole: 40
        ))
        XCTAssertEqual(store.state.activeRoundID, "sample-qualchan-nassau")
        XCTAssertEqual(store.state.selectedHole, 18)
        XCTAssertEqual(store.activeRound?.course, .creekAtQualchan)
    }

    func testSettlementsAndLeaderboardForSampleRoundsSumToZero() throws {
        let store = RoundSessionStore()
        for round in FictionalSpokaneRounds.all {
            store.selectRound(id: round.id)
            let nassau = try XCTUnwrap(store.nassau())
            XCTAssertEqual(nassau.netCents.values.reduce(0, +), 0, round.title)
            let skins = try XCTUnwrap(store.skins())
            XCTAssertEqual(skins.netCents.values.reduce(0, +), 0, round.title)
            XCTAssertEqual(store.leaderboard(mode: .net).count, 4)
        }
    }

    func testEnteringAScoreUpdatesLiveSettlement() throws {
        let store = RoundSessionStore()
        let before = try XCTUnwrap(store.nassau()).segments[1].holesCounted
        try store.enterScore(player: "dr-drew", hole: 13, strokes: 4)
        let after = try XCTUnwrap(store.nassau()).segments[1].holesCounted
        XCTAssertEqual(after, before + 1)
    }

    func testLeaderboardModeRoundTripsAndOldDataDefaultsToNet() throws {
        let store = RoundSessionStore()
        XCTAssertEqual(store.state.leaderboardMode, .net)
        store.selectLeaderboardMode(.gross)
        let data = try store.encodedState()
        let restored = RoundSessionStore()
        try restored.restore(from: data)
        XCTAssertEqual(restored.state.leaderboardMode, .gross)
        XCTAssertEqual(restored.state, store.state)

        let old = Data(#"{"selectedCourseID":"downriver","activeRoundID":"sample-downriver-fourball","selectedHole":2,"enteredScores":{},"selectedPane":"nineteenthHole"}"#.utf8)
        try restored.restore(from: old)
        XCTAssertEqual(restored.state.leaderboardMode, .net)
        XCTAssertEqual(restored.state.selectedPane, .nineteenthHole)
    }

    /// Swing Coach moved from a mode inside The Caddie to its own tab. A session saved with the old `caddieMode` key, on
    /// either value, must still restore, keep everything else, and drop the key on the next save.
    func testSessionSavedWithTheOldCaddieModeKeyStillRestoresAndDropsTheKey() throws {
        for legacyMode in ["swingCoach", "holeCard"] {
            let old = Data(#"{"selectedCourseID":"downriver","activeRoundID":"sample-downriver-fourball","selectedHole":7,"enteredScores":{},"selectedPane":"caddie","leaderboardMode":"gross","caddieMode":"\#(legacyMode)","competitionMode":true}"#.utf8)
            let store = RoundSessionStore()
            try store.restore(from: old)
            XCTAssertEqual(store.state.selectedCourseID, .downriver, legacyMode)
            XCTAssertEqual(store.state.selectedHole, 7, legacyMode)
            XCTAssertEqual(store.state.leaderboardMode, .gross, legacyMode)
            XCTAssertTrue(store.state.competitionMode, legacyMode)
            let saved = try store.encodedState()
            XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("caddieMode"), "the old key is not written back")
            let again = RoundSessionStore()
            try again.restore(from: saved)
            XCTAssertEqual(again.state, store.state)
        }
    }

    func testStateSurvivesResizeWithoutACaddieMode() throws {
        let store = RoundSessionStore()
        store.selectHole(5)
        store.handleWindowResize(width: 951, trailingSafeInset: 84, leadingSafeInset: 0)
        store.handleWindowResize(width: 466, trailingSafeInset: 0, leadingSafeInset: 0)
        XCTAssertEqual(store.state.selectedHole, 5)
        let restored = RoundSessionStore()
        try restored.restore(from: try store.encodedState())
        XCTAssertEqual(restored.state, store.state)
    }
}

final class RestoredScoreValidationTests: XCTestCase {
    private let roundID = "sample-downriver-fourball"

    private func restored(_ entered: [String: [String: [Int: Int]]]) throws -> RoundSessionStore {
        let data = try JSONEncoder().encode(RoundSessionState(enteredScores: entered))
        let store = RoundSessionStore()
        try store.restore(from: data)
        return store
    }

    func testInvalidStrokesAreDroppedNotClamped() throws {
        for bad in [Int.max, Int.min, -5, -1, 0, 21] {
            let store = try restored([roundID: ["dr-drew": [3: bad]]])
            XCTAssertNil(store.state.enteredScores[roundID], "stroke \(bad) should be dropped")
            XCTAssertEqual(store.activeRound?.scores["dr-drew"]?[3], FictionalSpokaneRounds.round(id: roundID)?.scores["dr-drew"]?[3])
        }
    }

    func testBoundaryStrokesAreKept() throws {
        let store = try restored([roundID: ["dr-drew": [2: 1, 3: 20]]])
        XCTAssertEqual(store.state.enteredScores[roundID]?["dr-drew"], [2: 1, 3: 20])
        XCTAssertEqual(store.activeRound?.scores["dr-drew"]?[2], 1)
        XCTAssertEqual(store.activeRound?.scores["dr-drew"]?[3], 20)
    }

    func testInvalidHolesAreDropped() throws {
        let store = try restored([roundID: ["dr-drew": [0: 4, 19: 4, -1: 4, Int.max: 4, Int.min: 4, 18: 4]]])
        XCTAssertEqual(store.state.enteredScores[roundID]?["dr-drew"], [18: 4])
        XCTAssertNil(store.activeRound?.scores["dr-drew"]?[0])
        XCTAssertNil(store.activeRound?.scores["dr-drew"]?[19])
    }

    func testUnknownPlayersAndRoundsAreDropped() throws {
        let store = try restored([roundID: ["ghost": [1: 4], "dr-drew": [1: 5]], "no-such-round": ["dr-drew": [1: 4]]])
        XCTAssertEqual(store.state.enteredScores, [roundID: ["dr-drew": [1: 5]]])
        XCTAssertNil(store.activeRound?.scores["ghost"])
    }

    func testInitRepairsInvalidState() {
        let store = RoundSessionStore(state: RoundSessionState(enteredScores: [roundID: ["dr-drew": [1: Int.max, 2: 4]]]))
        XCTAssertEqual(store.state.enteredScores[roundID]?["dr-drew"], [2: 4])
    }

    func testApplyingOverlayIsDefensive() throws {
        let base = try XCTUnwrap(FictionalSpokaneRounds.round(id: roundID))
        let merged = base.applying(scores: ["dr-drew": [1: Int.max, 2: Int.min, 0: 3, 19: 3, 4: 20], "ghost": [1: 4]])
        XCTAssertEqual(merged.scores["dr-drew"]?[1], base.scores["dr-drew"]?[1])
        XCTAssertEqual(merged.scores["dr-drew"]?[2], base.scores["dr-drew"]?[2])
        XCTAssertNil(merged.scores["dr-drew"]?[0])
        XCTAssertNil(merged.scores["dr-drew"]?[19])
        XCTAssertEqual(merged.scores["dr-drew"]?[4], 20)
        XCTAssertNil(merged.scores["ghost"])
    }
}
