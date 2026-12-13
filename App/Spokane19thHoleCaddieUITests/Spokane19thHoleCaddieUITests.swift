import XCTest

/// Runs on a Mac against the simulator. Window geometry comes from the app window itself.
@MainActor
final class Spokane19thHoleCaddieUITests: XCTestCase {
    private let minTarget: CGFloat = 44
    private let tolerance: CGFloat = 0.5
    private let twoPaneMinimumWidth: CGFloat = 760

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Leave the simulator upright so the next test, and any screenshot taken after the run, starts in portrait.
    override func tearDown() async throws {
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
        try await super.tearDown()
    }

    // MARK: Helpers

    /// Starts from the default state: the reset argument clears any saved scene state left by an earlier test.
    private func launch() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--uitesting-reset"]
        app.launch()
        XCTAssertTrue(app.buttons["Hole 1"].waitForExistence(timeout: 10))
        return app
    }

    private func windowFrame(_ app: XCUIApplication) -> CGRect { app.windows.firstMatch.frame }

    /// Rotates and waits for the window to finish resizing, so layout checks never read a stale width.
    private func rotate(_ app: XCUIApplication, to orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        let wantLandscape = orientation.isLandscape
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            let frame = windowFrame(app)
            if (frame.width > frame.height) == wantLandscape { break }
            Thread.sleep(forTimeInterval: 0.25)
        }
        Thread.sleep(forTimeInterval: 1)
    }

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
        if !isTwoPane(app), app.buttons["The Caddie"].exists {
            app.buttons["The Caddie"].tap()
            // Retry once if the first tap landed during a scene transition and was dropped.
            if !app.buttons["Hole 1"].waitForExistence(timeout: 2), app.buttons["The Caddie"].isHittable {
                app.buttons["The Caddie"].tap()
            }
        }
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

    private func anyElement(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// Swipes the visible scroll view until the element can be tapped.
    private func scrollIntoView(_ app: XCUIApplication, _ element: XCUIElement, maxSwipes: Int = 8) {
        var swipes = 0
        while !(element.exists && element.isHittable), swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(element.isHittable, "\(element) never became hittable")
    }

    /// Swipes down (back toward the top) until the element can be tapped.
    private func scrollBackIntoView(_ app: XCUIApplication, _ element: XCUIElement, maxSwipes: Int = 8) {
        var swipes = 0
        while !(element.exists && element.isHittable), swipes < maxSwipes {
            app.swipeDown()
            swipes += 1
        }
        XCTAssertTrue(element.isHittable, "\(element) never became hittable")
    }

    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }

    private func attachScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    // MARK: Swing Coach

    func testSwingCoachRendersKeyframesQuickAskAndPrivacyBadge() {
        let app = launch()
        showCaddie(app)
        let swingTab = app.buttons["Swing Coach"]
        XCTAssertTrue(swingTab.waitForExistence(timeout: 5))
        swingTab.tap()

        XCTAssertTrue(anyElement(app, "swing-sample-label").waitForExistence(timeout: 10), "sample disclaimer missing")
        XCTAssertTrue(anyElement(app, "swing-privacy-badge").exists, "on-device privacy badge missing")
        for phase in ["Address", "Top", "Impact", "Finish"] {
            XCTAssertTrue(app.buttons[phase].exists, "keyframe button \(phase) missing")
        }
        for pill in ["How's my swing?", "Biggest fault?", "Drill for it", "Tour compare"] {
            XCTAssertTrue(app.buttons[pill].exists, "quick-ask pill \(pill) missing")
        }
        XCTAssertTrue(app.buttons["Swing Coach"].isSelected)
        attachScreenshot("swing-coach-portrait")

        let fault = app.buttons["Biggest fault?"]
        XCTAssertFalse(fault.isSelected)
        XCTAssertFalse(anyElement(app, "swing-coach-answer").exists)
        scrollIntoView(app, fault)
        fault.tap()
        XCTAssertTrue(anyElement(app, "swing-coach-answer").waitForExistence(timeout: 5), "answer card did not appear")
        XCTAssertTrue(fault.isSelected, "tapped pill should be selected")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Showing '")).firstMatch.exists)
        // Only one pill is active, and the keyframe it focuses is selected.
        let selectedPills = ["How's my swing?", "Drill for it", "Tour compare"].filter { app.buttons[$0].isSelected }
        XCTAssertTrue(selectedPills.isEmpty, "other pills selected: \(selectedPills)")
        XCTAssertEqual(["Address", "Top", "Impact", "Finish"].filter { app.buttons[$0].isSelected }.count, 1)
        scrollIntoView(app, anyElement(app, "swing-estimate-label"))

        // Landscape: two panes, frame on the left and the coach on the right. Kept for the UI and QA review.
        rotate(app, to: .landscapeLeft)
        XCTAssertTrue(anyElement(app, "swing-privacy-badge").waitForExistence(timeout: 10))
        attachScreenshot("swing-coach-landscape")
        rotate(app, to: .portrait)
        XCTAssertTrue(app.buttons["Swing Coach"].isSelected, "Swing Coach must survive rotation")

        let holeCardTab = app.buttons["Hole card"]
        scrollBackIntoView(app, holeCardTab)
        holeCardTab.tap()
        XCTAssertTrue(app.buttons["Hole 1"].waitForExistence(timeout: 5))
    }

    // MARK: Competition Mode

    func testCompetitionModeHidesElevationAndPlaysLike() {
        let app = launch()
        showCaddie(app)
        // Downriver hole 1 has USGS elevation, so both rows show by default.
        let elevation = anyElement(app, "elevation-row")
        let playsLike = anyElement(app, "plays-like-row")
        XCTAssertTrue(elevation.waitForExistence(timeout: 5), "Elevation row missing with competition mode off")
        XCTAssertTrue(playsLike.exists, "Plays like row missing with competition mode off")

        let toggle = app.buttons["competition-mode-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        scrollIntoView(app, toggle)
        XCTAssertEqual(toggle.value as? String, "Off")
        XCTAssertGreaterThanOrEqual(toggle.frame.height + tolerance, minTarget)
        attachScreenshot("hole-card-competition-off")
        toggle.tap()

        XCTAssertTrue(waitUntilGone(elevation), "Elevation row still shown in competition mode")
        XCTAssertFalse(playsLike.exists, "Plays like row still shown in competition mode")
        XCTAssertTrue(anyElement(app, "competition-mode-note").waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "On")
        attachScreenshot("hole-card-competition-on")

        // Stays on across holes.
        scrollBackIntoView(app, app.buttons["Hole 7"])
        app.buttons["Hole 7"].tap()
        XCTAssertFalse(elevation.exists)
        XCTAssertTrue(anyElement(app, "competition-mode-note").exists)

        scrollIntoView(app, toggle)
        toggle.tap()
        XCTAssertTrue(elevation.waitForExistence(timeout: 5), "Elevation row should come back when competition mode is off")
        XCTAssertTrue(playsLike.exists)
        XCTAssertFalse(anyElement(app, "competition-mode-note").exists)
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
        rotate(app, to: .landscapeLeft)
        XCTAssertTrue(app.buttons["Hole 1"].waitForExistence(timeout: 10))
        try assertOutsideFoldBand(app, context: "initial")
        // Keep a picture of the two-pane layout for the UI and QA review.
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "two-pane-landscape"
        shot.lifetime = .keepAlways
        add(shot)
        showCaddie(app)
        try assertOutsideFoldBand(app, context: "caddie pane")
        showNineteenthHole(app)
        try assertOutsideFoldBand(app, context: "19th hole pane")
        openCourseSelector(app)
        try assertOutsideFoldBand(app, context: "course selector open")
    }

    func testCourseSelectorStaysInsideLeadingPaneWhenWide() throws {
        let app = launch()
        rotate(app, to: .landscapeLeft)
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

        rotate(app, to: .landscapeLeft)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Hole 7'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(snapshot(app), entered)
        rotate(app, to: .portrait)
        XCTAssertEqual(snapshot(app), entered)
        rotate(app, to: .landscapeRight)
        XCTAssertEqual(snapshot(app), entered)
        rotate(app, to: .portrait)
    }

    /// Going to the Home Screen and coming back must not reset anything. Restoring @SceneStorage after the process is
    /// killed is not tested here: iOS discards a scene's saved state when the app is force-terminated, which is what
    /// XCUIApplication.terminate() does. The encode/restore path itself is covered by RoundSessionStoreTests and
    /// AppSessionModelTests.
    func testHoleScoreAndLeaderboardModeSurviveBackgroundAndReturn() {
        let app = launch()
        let entered = enterState(app)

        XCUIDevice.shared.press(.home)
        // The Home Screen takes over; the app's own state is not reported reliably in the simulator, so just wait.
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        // A tap sent while the scene is still coming back to the foreground can be dropped, so wait until the
        // pane switch is hittable and give the return transition a moment to finish.
        let caddieTab = app.buttons["The Caddie"]
        XCTAssertTrue(caddieTab.waitForExistence(timeout: 10))
        let deadline = Date().addingTimeInterval(10)
        while !caddieTab.isHittable, Date() < deadline { Thread.sleep(forTimeInterval: 0.25) }
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(snapshot(app), entered)
    }
}
