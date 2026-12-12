import XCTest

/// Runs on a Mac against the simulator. Window geometry comes from the app window itself.
final class Spokane19thHoleCaddieUITests: XCTestCase {
    private let minTarget: CGFloat = 44
    private let tolerance: CGFloat = 0.5
    private let twoPaneMinimumWidth: CGFloat = 760

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    // MARK: Helpers

    /// Starts from the default state: the reset argument clears any saved scene state left by an earlier test.
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting-reset"]
        app.launch()
        XCTAssertTrue(app.buttons["Hole 1"].waitForExistence(timeout: 10))
        return app
    }

    private func windowFrame(_ app: XCUIApplication) -> CGRect { app.windows.firstMatch.frame }

    private func isTwoPane(_ app: XCUIApplication) -> Bool { windowFrame(app).width >= twoPaneMinimumWidth }

    /// Controls that are on screen and tappable.
    private func visibleButtons(_ app: XCUIApplication) -> [XCUIElement] {
        app.buttons.allElementsBoundByIndex.filter { $0.exists && $0.isHittable }
    }

    /// Static texts that are in the accessibility tree and have a real frame.
    private func visibleTexts(_ app: XCUIApplication) -> [XCUIElement] {
        app.staticTexts.allElementsBoundByIndex.filter { $0.exists && !$0.frame.isEmpty }
    }

    /// In a single pane the segmented control switches panes; in two panes both are already showing.
    private func showCaddie(_ app: XCUIApplication) {
        if !isTwoPane(app), app.buttons["The Caddie"].exists { app.buttons["The Caddie"].tap() }
        XCTAssertTrue(app.buttons["Hole 1"].waitForExistence(timeout: 5))
    }

    private func showNineteenthHole(_ app: XCUIApplication) {
        if !isTwoPane(app), app.buttons["The 19th Hole"].exists { app.buttons["The 19th Hole"].tap() }
        XCTAssertTrue(app.buttons["Gross"].waitForExistence(timeout: 5))
    }

    private func openCourseSelector(_ app: XCUIApplication) {
        let selector = app.buttons["course-selector"]
        XCTAssertTrue(selector.waitForExistence(timeout: 5))
        selector.tap()
        XCTAssertTrue(app.buttons["course-option-downriver"].waitForExistence(timeout: 5))
    }

    private func assertOutsideFoldBand(_ app: XCUIApplication, context: String) throws {
        let window = windowFrame(app)
        guard window.width >= twoPaneMinimumWidth else {
            throw XCTSkip("Window is \(window.width) pt wide, narrower than \(twoPaneMinimumWidth) pt: single pane, no fold band to check. Run on a wide simulator such as iPhone Duo landscape.")
        }
        let center = (window.width / 2).rounded(.down)
        let lower = center - 40
        let upper = center + 40
        func intersects(_ f: CGRect) -> Bool { f.maxX > lower + tolerance && f.minX < upper - tolerance }
        for button in visibleButtons(app) {
            XCTAssertFalse(intersects(button.frame), "\(context): button '\(button.label)' \(button.frame) intersects fold band \(lower)...\(upper)")
        }
        for text in visibleTexts(app) {
            XCTAssertFalse(intersects(text.frame), "\(context): text '\(text.label)' \(text.frame) intersects fold band \(lower)...\(upper)")
        }
    }

    /// Label of the first player's score, for example "5 strokes" or "No score".
    private func firstScoreLabel(_ app: XCUIApplication) -> String {
        let score = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' strokes' OR label == 'No score'")).firstMatch
        XCTAssertTrue(score.waitForExistence(timeout: 5))
        return score.label
    }

    // MARK: Touch targets

    func testEveryButtonMeetsMinimumTouchTargetInBothPanesAndWithSelectorOpen() {
        let app = launch()
        func check(_ context: String) {
            for button in visibleButtons(app) {
                let f = button.frame
                XCTAssertGreaterThanOrEqual(f.width + tolerance, minTarget, "\(context): \(button.label) is \(f.width) wide")
                XCTAssertGreaterThanOrEqual(f.height + tolerance, minTarget, "\(context): \(button.label) is \(f.height) tall")
            }
        }
        showCaddie(app)
        check("caddie pane")
        showNineteenthHole(app)
        check("19th hole pane")
        openCourseSelector(app)
        for id in ["downriver", "esmeralda", "indian-canyon", "creek-at-qualchan"] {
            XCTAssertTrue(app.buttons["course-option-\(id)"].exists, "missing course \(id)")
        }
        check("course selector open")
    }

    // MARK: Fold band

    func testNoControlOrTextIntersectsFoldBandInBothPanesAndWithSelectorOpen() throws {
        let app = launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["Hole 1"].waitForExistence(timeout: 10))
        try assertOutsideFoldBand(app, context: "initial")
        showCaddie(app)
        try assertOutsideFoldBand(app, context: "caddie pane")
        showNineteenthHole(app)
        try assertOutsideFoldBand(app, context: "19th hole pane")
        openCourseSelector(app)
        try assertOutsideFoldBand(app, context: "course selector open")
    }

    func testCourseSelectorStaysInsideLeadingPaneWhenWide() throws {
        let app = launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["Hole 1"].waitForExistence(timeout: 10))
        let window = windowFrame(app)
        guard window.width >= twoPaneMinimumWidth else {
            throw XCTSkip("Window is \(window.width) pt wide, narrower than \(twoPaneMinimumWidth) pt: no leading pane boundary to check.")
        }
        openCourseSelector(app)
        let leadingMax = (window.width / 2).rounded(.down) - 40
        for id in ["downriver", "esmeralda", "indian-canyon", "creek-at-qualchan"] {
            let f = app.buttons["course-option-\(id)"].frame
            XCTAssertLessThanOrEqual(f.maxX, leadingMax + tolerance, "\(id) option \(f) leaves the leading pane")
        }
    }

    // MARK: State across orientation change and relaunch

    private struct Snapshot: Equatable {
        var score: String
        var holeSelected: Bool
        var leaderboardGrossSelected: Bool
    }

    private func snapshot(_ app: XCUIApplication) -> Snapshot {
        showCaddie(app)
        let holeSelected = app.buttons["Hole 7"].isSelected
        showNineteenthHole(app)
        return Snapshot(score: firstScoreLabel(app), holeSelected: holeSelected, leaderboardGrossSelected: app.buttons["Gross"].isSelected)
    }

    private func enterState(_ app: XCUIApplication) -> Snapshot {
        showCaddie(app)
        app.buttons["Hole 7"].tap()
        showNineteenthHole(app)
        let before = firstScoreLabel(app)
        let more = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More strokes for'")).firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let after = firstScoreLabel(app)
        XCTAssertNotEqual(before, after, "tapping More strokes should change the first score")
        app.buttons["Gross"].tap()
        let state = snapshot(app)
        XCTAssertEqual(state.score, after)
        XCTAssertTrue(state.holeSelected)
        XCTAssertTrue(state.leaderboardGrossSelected)
        return state
    }

    func testHoleScoreAndLeaderboardModeSurviveOrientationChange() {
        let app = launch()
        let entered = enterState(app)

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Hole 7'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(snapshot(app), entered)
        XCUIDevice.shared.orientation = .portrait
        XCTAssertEqual(snapshot(app), entered)
        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertEqual(snapshot(app), entered)
    }

    func testHoleScoreAndLeaderboardModeSurviveRelaunch() {
        let app = launch()
        let entered = enterState(app)

        // Backgrounding makes the scene save its state; the next launch restores it.
        XCUIDevice.shared.press(.home)
        app.terminate()
        app.launchArguments = []  // no reset on the second launch, so the saved scene state is what gets tested
        app.launch()
        XCTAssertTrue(app.buttons["Hole 1"].waitForExistence(timeout: 10) || app.buttons["Gross"].waitForExistence(timeout: 10))
        XCTAssertEqual(snapshot(app), entered)
    }
}
