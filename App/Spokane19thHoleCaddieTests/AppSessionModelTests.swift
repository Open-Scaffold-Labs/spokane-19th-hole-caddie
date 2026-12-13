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
        XCTAssertEqual(model.layoutMode, DuoLayoutRules.layoutMode(forWindowWidth: 951, trailingSafeInset: 84, leadingSafeInset: 0))
        guard case let .twoPane(leading, gutter, trailing) = model.layoutMode else { return XCTFail("expected two panes") }
        let band = DuoLayoutRules.foldExclusionBand(forWindowWidth: 951)
        XCTAssertEqual(gutter, PaneFrame(minX: 455, maxX: 495))
        XCTAssertLessThanOrEqual(leading.maxX, band.lowerBound)
        XCTAssertGreaterThanOrEqual(trailing.minX, band.upperBound)
        XCTAssertEqual(trailing.maxX, 951 - 84)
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

    func testSwingCoachModeAndStateSurviveFoldAndUnfold() {
        let model = AppSessionModel()
        XCTAssertEqual(model.caddieMode, .holeCard)
        XCTAssertTrue(model.swingCoach.isSample)
        model.selectCaddieMode(.swingCoach)
        model.swingCoach.ask(.drillCue)
        let session = model.swingCoach.session
        XCTAssertEqual(session.activePrompt, .drillCue)
        XCTAssertTrue(session.visibleOverlays.contains(.wallLine))

        model.handleWindowResize(width: 951, trailingSafeInset: 84, leadingSafeInset: 0)
        model.handleWindowResize(width: 466, trailingSafeInset: 0, leadingSafeInset: 0)

        XCTAssertEqual(model.caddieMode, .swingCoach)
        XCTAssertEqual(model.swingCoach.session, session)
        XCTAssertEqual(model.swingCoach.answer?.headline, "Wall drill")
        XCTAssertEqual(SampleSwingSequence.label, "Sample swing — import a video clip to analyze your own swing")
    }

    func testSwingCoachCameraViewOverrideReanalyzesInMemoryAndResetsTheAnswer() {
        let coach = AppSessionModel().swingCoach
        XCTAssertEqual(coach.report?.cameraView, .downTheLine)
        XCTAssertEqual(coach.cameraBadge, "Camera: Down the line (auto)")
        coach.ask(.drillCue)
        XCTAssertNotNil(coach.answer)
        let keyframes = coach.report?.keyframes

        coach.setCameraView(.faceOn)
        XCTAssertEqual(coach.report?.cameraView, .faceOn)
        XCTAssertEqual(coach.cameraViewChoice, .faceOn)
        XCTAssertEqual(coach.cameraBadge, "Camera: Face on (set by you)")
        XCTAssertNil(coach.answer, "the answer is reset because the numbers behind it changed")
        XCTAssertEqual(coach.session, SwingCoachSessionState())
        XCTAssertEqual(coach.report?.keyframes, keyframes, "keyframes do not depend on the camera view")

        coach.setCameraView(nil)
        XCTAssertEqual(coach.report?.cameraView, .downTheLine)
        XCTAssertEqual(coach.cameraBadge, "Camera: Down the line (auto)")

        coach.setCameraView(.faceOn)
        coach.showSample()
        XCTAssertNil(coach.cameraViewChoice, "a new clip goes back to Auto")
    }

    // MARK: Swing Coach lock (USGA Rule 4.3a)

    func testSwingCoachIsLockedWhileCompetitionModeIsOn() {
        let model = AppSessionModel()
        XCTAssertFalse(model.swingCoachLocked)
        model.setCompetitionMode(true)
        XCTAssertTrue(model.swingCoachLocked)
        // Opening Swing Coach in Competition Mode lands on the locked state, never on the video controls.
        model.selectCaddieMode(.swingCoach)
        XCTAssertTrue(model.swingCoachLocked)
        XCTAssertEqual(SwingCoachAccess.effectiveMode(requested: model.caddieMode, competitionMode: model.competitionMode), .holeCard)
        model.setCompetitionMode(false)
        XCTAssertFalse(model.swingCoachLocked)
    }

    func testTurningCompetitionModeOnSwitchesAwayFromSwingCoach() {
        let model = AppSessionModel()
        model.selectCaddieMode(.swingCoach)
        model.swingCoach.ask(.drillCue)
        XCTAssertEqual(model.caddieMode, .swingCoach)
        model.setCompetitionMode(true)
        XCTAssertEqual(model.caddieMode, .holeCard, "Swing Coach is left automatically")
        XCTAssertTrue(model.swingCoach.isSample, "no imported clip stays in memory")
        XCTAssertNil(model.swingCoach.answer)
    }
}
