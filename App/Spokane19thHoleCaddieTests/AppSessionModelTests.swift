import XCTest
import SpokaneGolfCore
@testable import Spokane19thHoleCaddie

@MainActor
final class AppSessionModelTests: XCTestCase {
    func testStateSurvivesSimulatedFoldAndUnfold() {
        let model = AppSessionModel()
        model.selectCourse(.creekAtQualchan)
        model.selectHole(12)
        model.selectPane(.nineteenthHole)
        model.enterScore(player: "qc-juno", hole: 12, strokes: 5)
        let before = model.state

        model.handleWindowResize(width: 466, trailingSafeInset: 84, leadingSafeInset: 0)
        XCTAssertEqual(model.layoutMode, .singlePane)
        model.handleWindowResize(width: 951, trailingSafeInset: 84, leadingSafeInset: 0)
        XCTAssertEqual(model.layoutMode, .twoPane(leftWidth: 413.5, gutterWidth: 40, rightWidth: 413.5))
        model.handleWindowResize(width: 466, trailingSafeInset: 84, leadingSafeInset: 0)

        XCTAssertEqual(model.state, before)
        XCTAssertEqual(model.activeRound?.scores["qc-juno"]?[12], 5)
    }

    func testCourseSelectionOnlyOffersTheFourSpokaneCourses() {
        let model = AppSessionModel()
        for course in SpokaneCourse.allCases {
            model.selectCourse(course)
            XCTAssertEqual(model.selectedCourse, course)
        }
        XCTAssertEqual(SpokaneCourse.allCases.count, 4)
    }

    func testEnteringScoreRefreshesSettlementAndLeaderboard() {
        let model = AppSessionModel()
        let before = model.nassau?.segments[1].holesCounted ?? 0
        model.enterScore(player: "dr-drew", hole: 13, strokes: 4)
        XCTAssertEqual(model.nassau?.segments[1].holesCounted, before + 1)
        XCTAssertEqual(model.netLeaderboard.count, 4)
        XCTAssertEqual(model.nassau?.netCents.values.reduce(0, +), 0)
        XCTAssertEqual(model.skins?.netCents.values.reduce(0, +), 0)
    }

    func testEncodeAndRestoreRoundTrip() {
        let model = AppSessionModel()
        model.selectCourse(.indianCanyon)
        model.selectHole(6)
        let data = model.encodedState()
        XCTAssertFalse(data.isEmpty)

        let restored = AppSessionModel()
        restored.restore(from: data)
        XCTAssertEqual(restored.state, model.state)
    }

    func testBadRestoreDataLeavesStateAlone() {
        let model = AppSessionModel()
        model.selectHole(4)
        let before = model.state
        model.restore(from: Data("garbage".utf8))
        XCTAssertEqual(model.state, before)
    }
}
