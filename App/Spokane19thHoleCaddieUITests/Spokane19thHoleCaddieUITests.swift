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

    private static let tabs: [(id: String, title: String)] = [
        ("home", "Home"), ("play", "Play"), ("swing", "Swing"), ("nineteenth", "19th Hole"), ("bag", "My Bag"),
    ]

    /// Starts from a clean, onboarded state on Home: `-uiTestReset` clears everything saved and `-uiTestSkipOnboarding`
    /// seeds a default profile.
    private func launch(skipOnboarding: Bool = true) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = skipOnboarding ? ["-uiTestReset", "-uiTestSkipOnboarding"] : ["-uiTestReset"]
        app.launch()
        let root = skipOnboarding ? "home.root" : "onboarding.root"
        XCTAssertTrue(anyElement(app, root).waitForExistence(timeout: 15), "\(root) never appeared")
        return app
    }

    /// Opens a tab: the bottom tab bar below 760 pt, the sidebar buttons at 760 pt and up.
    private func openTab(_ app: XCUIApplication, _ id: String) {
        // Profile is not a tab and, on iPhone, replaces the tab bar. Leave it first.
        let profileBack = app.buttons["profile.back"]
        if profileBack.exists && profileBack.isHittable { profileBack.tap() }
        guard let title = Self.tabs.first(where: { $0.id == id })?.title else { return XCTFail("unknown tab \(id)") }
        if isTwoPane(app) {
            let button = app.buttons["tab.\(id)"]
            XCTAssertTrue(button.waitForExistence(timeout: 10), "sidebar button tab.\(id) missing")
            button.tap()
        } else {
            let button = tabButton(app, title)
            XCTAssertTrue(button.waitForExistence(timeout: 10), "tab bar button \(title) missing")
            button.tap()
        }
        XCTAssertTrue(anyElement(app, "\(id).root").waitForExistence(timeout: 10), "\(id).root missing")
    }

    /// The system tab bar item for a tab. On iPhone it sits in `app.tabBars`; on the iPhone Duo (Closed) iOS draws the
    /// same TabView as a trailing icon rail that is not exposed as a tab bar, so fall back to any button with the label.
    private func tabButton(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        let inTabBar = app.tabBars.buttons[title]
        if inTabBar.waitForExistence(timeout: 3) { return inTabBar }
        let labelled = app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        if labelled.waitForExistence(timeout: 3) { return labelled }
        return app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND elementType != %d", title,
            XCUIElement.ElementType.staticText.rawValue)).firstMatch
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

    /// Profile is not a tab: it opens from the button at the top of Home, on iPhone and on two panes.
    private func openProfile(_ app: XCUIApplication) {
        if !anyElement(app, "home.root").exists || !app.buttons["home.profileButton"].exists { openTab(app, "home") }
        let button = app.buttons["home.profileButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "Profile button on Home missing")
        button.tap()
        XCTAssertTrue(anyElement(app, "profile.root").waitForExistence(timeout: 10), "profile.root missing")
    }

    /// Controls that are on screen and tappable.
    private func visibleButtons(_ app: XCUIApplication) -> [XCUIElement] {
        app.buttons.allElementsBoundByIndex.filter { button in
            guard button.exists else { return false }
            let f = button.frame
            // Off-screen elements inside a scroll view can make isHittable raise "Activation point invalid".
            guard !f.isEmpty, f.intersects(app.windows.firstMatch.frame) else { return false }
            // Only controls whose center is on screen count: a control scrolled out of its scroll view can still
            // report a window-intersecting frame, and isHittable raises "Activation point invalid" for it.
            guard app.windows.firstMatch.frame.contains(CGPoint(x: f.midX, y: f.midY)) else { return false }
            return button.isHittable
        }
    }

    /// Static texts that are in the accessibility tree and have a real frame.
    private func visibleTexts(_ app: XCUIApplication) -> [XCUIElement] {
        app.staticTexts.allElementsBoundByIndex.filter { $0.exists && !$0.frame.isEmpty }
    }

    /// The Play HUD hole button: play.hud.currentHole on the regular iPhone HUD, the hole dropdown
    /// (play.hud.holeDropdown) on the closed Duo stats strip. Either one means the Play HUD is showing.
    private func currentHoleButton(_ app: XCUIApplication) -> XCUIElement {
        let current = app.buttons["play.hud.currentHole"]
        if current.exists { return current }
        let dropdown = app.buttons["play.hud.holeDropdown"]
        return dropdown.exists ? dropdown : current
    }

    private func waitForCurrentHole(_ app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if currentHoleButton(app).exists { return true }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return currentHoleButton(app).exists
    }

    /// Play tab, with the hole card visible.
    private func showCaddie(_ app: XCUIApplication) {
        openTab(app, "play")
        // Retry once if the first tap landed during a scene transition and was dropped.
        if !waitForCurrentHole(app, timeout: 3) { openTab(app, "play") }
        XCTAssertTrue(waitForCurrentHole(app, timeout: 5))
    }

    /// Compact Play keeps Competition Mode, elevation, Plays like, Voice Caddie and the course selector in the Tools
    /// sheet; the Duo open layout shows them in the right rail. Opens Tools only when they are not already on screen.
    private func revealPlayControls(_ app: XCUIApplication) {
        let toggle = app.buttons["competition.toggle"]
        if toggle.exists && toggle.isHittable { return }
        let tools = app.buttons["play.hud.tools"]
        if tools.exists && tools.isHittable {
            tools.tap()
            XCTAssertTrue(toggle.waitForExistence(timeout: 5), "Tools sheet did not show Competition Mode")
        }
    }

    /// Closes the Tools sheet if it is open (compact Play).
    private func closePlayToolsIfOpen(_ app: XCUIApplication) {
        // The Play sheets carry their own pinned header with a "sheet.done" button (the navigation bar is hidden).
        let pinnedDone = app.buttons["sheet.done"]
        if pinnedDone.exists && pinnedDone.isHittable {
            pinnedDone.tap()
            _ = waitUntilGone(pinnedDone)
            return
        }
        let done = app.buttons["Done"]
        if app.navigationBars["Tools"].exists && done.exists && done.isHittable {
            done.tap()
            _ = waitUntilGone(app.navigationBars["Tools"])
        }
    }

    /// Picks a hole: from the old grid if it is still on screen, otherwise through the HUD hole dropdown's picker.
    private func pickHole(_ app: XCUIApplication, _ number: Int) {
        let grid = app.buttons["Hole \(number)"]
        if !(grid.exists && grid.isHittable) {
            let dropdown = app.buttons["play.hud.holeDropdown"]
            XCTAssertTrue(dropdown.waitForExistence(timeout: 5), "hole dropdown missing")
            dropdown.tap()
        }
        scrollIntoView(app, grid)
        grid.tap()
    }

    /// True when the Play HUD shows the given hole.
    private func hudShowsHole(_ app: XCUIApplication, _ number: Int) -> Bool {
        guard waitForCurrentHole(app, timeout: 5) else { return false }
        let label = currentHoleButton(app).label
        // The closed Duo dropdown reads "Select hole, currently hole N".
        return label == "Hole \(number)" || label == "Select hole, currently hole \(number)"
    }

    /// 19th Hole tab on the v1 sample rounds, where the gross leaderboard and the strokes buttons live.
    private func showNineteenthHole(_ app: XCUIApplication) {
        openTab(app, "nineteenth")
        let sample = app.buttons["Sample rounds"]
        XCTAssertTrue(sample.waitForExistence(timeout: 5))
        sample.tap()
        XCTAssertTrue(app.buttons["Gross"].waitForExistence(timeout: 5))
    }

    private func openCourseSelector(_ app: XCUIApplication) {
        let selector = app.buttons["course-selector"]
        if !selector.exists { showCaddie(app) }
        if (!(selector.exists && selector.isHittable)) { revealPlayControls(app) }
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

    /// Swipes the visible scroll view up until the content stops moving, so the last row is on screen.
    private func scrollToBottom(_ app: XCUIApplication, maxSwipes: Int = 12) {
        for _ in 0..<maxSwipes { app.swipeUp(velocity: .fast) }
        Thread.sleep(forTimeInterval: 1)
    }

    /// Brings an element on screen from wherever the scroll view is: down first, then back up.
    private func bringIntoView(_ app: XCUIApplication, _ element: XCUIElement) {
        var swipes = 0
        while !(element.exists && element.isHittable), swipes < 8 { app.swipeUp(); swipes += 1 }
        swipes = 0
        while !(element.exists && element.isHittable), swipes < 16 { app.swipeDown(); swipes += 1 }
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

    func testSwingStudioStartsAtCaptureAndKeepsReviewAcrossRotation() {
        let app = launch()
        openTab(app, "swing")
        XCTAssertTrue(anyElement(app, "studio.record").waitForExistence(timeout: 10))
        XCTAssertTrue(anyElement(app, "swing-import").exists)
        XCTAssertTrue(anyElement(app, "studio.files").exists)
        XCTAssertTrue(anyElement(app, "swing-privacy-badge").exists)
        XCTAssertFalse(anyElement(app, "swing-sample-label").exists)
        attachScreenshot("swing-studio-start")
        let demo = app.buttons["studio.demo"]
        scrollIntoView(app, demo)
        demo.tap()
        XCTAssertTrue(anyElement(app, "swing-sample-label").waitForExistence(timeout: 5))
        XCTAssertTrue(anyElement(app, "swingCoach.cameraBadge").exists)
        for phase in ["address", "top", "impact", "finish"] {
            XCTAssertTrue(app.buttons["studio.phase.\(phase)"].exists)
        }
        let focus = app.buttons["studio.evidence"]
        scrollIntoView(app, focus)
        focus.tap()
        XCTAssertTrue(app.buttons["studio.phase.top"].isSelected)
        for section in ["Details", "Compare"] {
            let button = app.buttons[section].firstMatch
            scrollIntoView(app, button)
            button.tap()
            if section == "Details" {
                XCTAssertTrue(anyElement(app, "swing-estimate-label").waitForExistence(timeout: 5))
                for choice in ["Auto", "Down the line", "Face on"] { XCTAssertTrue(app.buttons[choice].exists) }
            } else {
                XCTAssertTrue(anyElement(app, "swing-history-footer").waitForExistence(timeout: 5))
            }
        }
        attachScreenshot("swing-studio-portrait")
        // Landscape: two panes, frame on the left and the coach on the right. Kept for the UI and QA review.
        rotate(app, to: .landscapeLeft)
        XCTAssertTrue(anyElement(app, "swing-privacy-badge").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["studio.phase.top"].isSelected)
        XCTAssertTrue(app.buttons["Compare"].firstMatch.isSelected)
        attachScreenshot("swing-studio-landscape")
        rotate(app, to: .portrait)
        XCTAssertTrue(anyElement(app, "swing.root").exists, "the Swing tab must survive rotation")
        XCTAssertTrue(anyElement(app, "swing-privacy-badge").exists)

        // Play is the on-course caddie only: no Swing Coach switch on it.
        openTab(app, "play")
        XCTAssertTrue(waitForCurrentHole(app, timeout: 5))
        XCTAssertFalse(app.buttons["Swing Coach"].exists, "Play no longer switches to Swing Coach")
        XCTAssertFalse(app.buttons["Hole card"].exists)
    }

    /// The Swing tab sits between Play and 19th Hole, and Home's Try Swing Coach button opens it.
    func testSwingIsAMainTabAndHomeShortcutOpensIt() {
        let app = launch()
        if !isTwoPane(app) {
            for title in ["Home", "Play", "Swing", "19th Hole", "My Bag"] {
                XCTAssertTrue(tabButton(app, title).exists, "tab bar item \(title) missing")
            }
            XCTAssertFalse(app.tabBars.buttons["Profile"].exists, "Profile is no longer in the tab bar")
        } else {
            XCTAssertTrue(app.buttons["tab.swing"].exists, "sidebar Swing button missing")
            XCTAssertFalse(app.buttons["tab.profile"].exists, "Profile is no longer a sidebar section")
        }
        attachScreenshot("tab-bar")
        let shortcut = app.buttons["home.swingCoach"]
        scrollIntoView(app, shortcut)
        shortcut.tap()
        XCTAssertTrue(anyElement(app, "swing.root").waitForExistence(timeout: 10), "Try Swing Coach did not open the Swing tab")
        XCTAssertTrue(anyElement(app, "studio.record").exists)
    }

    /// Profile opens from the top of Home with a 44 pt target, and Back returns to Home.
    func testProfileOpensFromHomeButtonAndBackReturns() {
        let app = launch()
        let button = app.buttons["home.profileButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Profile button missing on Home")
        XCTAssertGreaterThanOrEqual(button.frame.width + tolerance, minTarget)
        XCTAssertGreaterThanOrEqual(button.frame.height + tolerance, minTarget)
        attachScreenshot("home-profile-button")
        button.tap()
        XCTAssertTrue(anyElement(app, "profile.root").waitForExistence(timeout: 10))
        let back = app.buttons["profile.back"]
        XCTAssertTrue(back.exists)
        XCTAssertGreaterThanOrEqual(back.frame.height + tolerance, minTarget)
        back.tap()
        XCTAssertTrue(anyElement(app, "home.root").waitForExistence(timeout: 10))
    }

    // MARK: Competition Mode

    func testCompetitionModeHidesElevationAndPlaysLike() {
        let app = launch()
        showCaddie(app)
        revealPlayControls(app)
        // Downriver hole 1 has USGS elevation, so both rows show by default.
        let elevation = anyElement(app, "elevation-row")
        let playsLike = anyElement(app, "plays-like-row")
        XCTAssertTrue(elevation.waitForExistence(timeout: 5), "Elevation row missing with competition mode off")
        XCTAssertTrue(playsLike.exists, "Plays like row missing with competition mode off")

        let toggle = app.buttons["competition.toggle"]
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
        closePlayToolsIfOpen(app)
        pickHole(app, 7)
        XCTAssertTrue(hudShowsHole(app, 7))
        revealPlayControls(app)
        XCTAssertFalse(elevation.exists)
        XCTAssertTrue(anyElement(app, "competition-mode-note").exists)

        scrollBackIntoView(app, toggle)
        toggle.tap()
        XCTAssertTrue(elevation.waitForExistence(timeout: 5), "Elevation row should come back when competition mode is off")
        XCTAssertTrue(playsLike.exists)
        XCTAssertFalse(anyElement(app, "competition-mode-note").exists)
    }

    func testSwingCoachShowsLockedUSGACardInCompetitionMode() {
        let app = launch()
        showCaddie(app)
        revealPlayControls(app)
        let toggle = app.buttons["competition.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        bringIntoView(app, toggle)
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "On")
        closePlayToolsIfOpen(app)

        openTab(app, "swing")
        XCTAssertTrue(anyElement(app, "swing.locked").waitForExistence(timeout: 10), "locked card missing in Competition Mode")
        let message = anyElement(app, "swing.locked.message")
        XCTAssertTrue(message.exists)
        XCTAssertTrue(message.label.contains("4.3a"), "locked card should cite USGA Rule 4.3a, got: \(message.label)")
        XCTAssertFalse(anyElement(app, "studio.record").exists, "no recording while locked")
        XCTAssertFalse(anyElement(app, "swing-import").exists, "no import while locked")
        XCTAssertFalse(app.buttons["Address"].exists, "no keyframes while locked")
        attachScreenshot("swing-coach-locked")

        // Back to Play, then turn Competition Mode off: the Swing tab opens Swing Coach again.
        let back = app.buttons["swing.locked.back"]
        bringIntoView(app, back)
        back.tap()
        XCTAssertTrue(waitForCurrentHole(app, timeout: 5))
        revealPlayControls(app)
        let toggleAgain = app.buttons["competition.toggle"]
        bringIntoView(app, toggleAgain)
        toggleAgain.tap()
        let confirm = app.buttons["competition.confirmOff"]
        if confirm.waitForExistence(timeout: 3) { confirm.tap() }
        XCTAssertEqual(toggleAgain.value as? String, "Off")
        closePlayToolsIfOpen(app)
        openTab(app, "swing")
        XCTAssertTrue(anyElement(app, "studio.record").waitForExistence(timeout: 10), "Studio should reopen when Competition Mode is off")
        XCTAssertFalse(anyElement(app, "swing.locked").exists)
    }

    // MARK: Touch targets

    func testEveryButtonMeetsMinimumTouchTargetOnEveryTabAndWithSelectorOpen() {
        let app = launch()
        func check(_ context: String) {
            for button in visibleButtons(app) {
                let f = button.frame
                XCTAssertGreaterThanOrEqual(f.width + tolerance, minTarget, "\(context): \(button.label) is \(f.width) wide")
                XCTAssertGreaterThanOrEqual(f.height + tolerance, minTarget, "\(context): \(button.label) is \(f.height) tall")
            }
        }
        check("home")
        showCaddie(app)
        check("play")
        showNineteenthHole(app)
        check("19th hole sample rounds")
        app.buttons["My round"].tap()
        XCTAssertTrue(anyElement(app, "nineteenth.myRound").waitForExistence(timeout: 5))
        check("19th hole my round")
        for id in ["swing", "bag"] {
            openTab(app, id)
            check(id)
        }
        openProfile(app)
        check("profile")
        openCourseSelector(app)
        for id in ["downriver", "esmeralda", "indian-canyon", "creek-at-qualchan"] {
            XCTAssertTrue(app.buttons["course-option-\(id)"].exists, "missing course \(id)")
        }
        check("course selector open")
        // Landscape: the side control column pairs its buttons, so check width and height there too.
        let done = app.buttons["Done"]
        if done.exists && done.isHittable { done.tap() }
        showCaddie(app)
        rotate(app, to: .landscapeLeft)
        Thread.sleep(forTimeInterval: 2)
        check("play landscape")
        for id in ["play.hud.prevHole", "play.hud.nextHole", "tab.home", "tab.play", "tab.swing", "tab.nineteenth", "tab.bag", "play.hud.greenMaps", "play.hud.wind", "play.hud.score", "play.hud.tools"] {
            let b = app.buttons[id]
            if b.exists && !b.frame.isEmpty {
                XCTAssertGreaterThanOrEqual(b.frame.width + tolerance, minTarget, "play landscape: \(id) is \(b.frame.width) wide")
                XCTAssertGreaterThanOrEqual(b.frame.height + tolerance, minTarget, "play landscape: \(id) is \(b.frame.height) tall")
            }
        }
        rotate(app, to: .portrait)
    }

    /// iPhone landscape Green Maps: the compact Low / Med / High magnification buttons must each be at least
    /// 44 pt wide and 44 pt tall. On that pane the buttons must exist: a missing button fails.
    func testGreenMapsLandscapeMagnificationButtonsMeetMinimumTouchTarget() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestReset", "-uiTestSkipOnboarding"]
        // Load the DEBUG survey fixture for hole 2, the same way the screenshot captures do, so the surveyed green
        // (and its magnification buttons) is actually on screen. Without the fixture there is no surveyed 3D green,
        // so the magnification row does not exist: skip, like the other survey-fixture tests.
        let fixtureDir = ProcessInfo.processInfo.environment["SPOKANE_SURVEY_FIXTURE_DIR"] ?? ""
        try XCTSkipIf(fixtureDir.isEmpty, "Needs the DEBUG survey fixture folder (TEST_RUNNER_SPOKANE_SURVEY_FIXTURE_DIR)")
        app.launchEnvironment = ["SPOKANE_SURVEY_FIXTURE_DIR": fixtureDir,
                                 "SPOKANE_LAUNCH_HOLE": "downriver:2", "SPOKANE_LAUNCH_SCROLL": "hole"]
        app.launch()
        showCaddie(app)
        rotate(app, to: .landscapeLeft)
        let window = windowFrame(app)
        // iPhone 16 landscape is 852 x 393 pt, so gate on the short side: only short landscape panes use the compact Low | Med | High row.
        try XCTSkipUnless(window.width > window.height && window.height < 460, "Checks the iPhone landscape Green Maps pane")
        let greenMaps = app.buttons["play.hud.greenMaps"]
        XCTAssertTrue(greenMaps.waitForExistence(timeout: 10), "Green Maps control missing")
        if !greenMaps.isHittable {
            app.descendants(matching: .any)["play.duo.controlColumn"].swipeUp()
            Thread.sleep(forTimeInterval: 1)
        }
        greenMaps.tap()
        XCTAssertTrue(app.descendants(matching: .any)["play.green.detail"].waitForExistence(timeout: 10), "Green Maps detail missing")
        Thread.sleep(forTimeInterval: 2)
        for name in ["Low", "Medium", "High"] {
            let b = app.buttons["Magnification \(name)"]
            XCTAssertTrue(b.waitForExistence(timeout: 5), "Magnification \(name) button missing")
            XCTAssertGreaterThanOrEqual(b.frame.width + tolerance, minTarget, "Magnification \(name) is \(b.frame.width) wide")
            XCTAssertGreaterThanOrEqual(b.frame.height + tolerance, minTarget, "Magnification \(name) is \(b.frame.height) tall")
        }
        rotate(app, to: .portrait)
    }

    // MARK: Fold band

    func testNoControlOrTextIntersectsFoldBandOnEveryTabAndWithSelectorOpen() throws {
        let app = launch()
        rotate(app, to: .landscapeLeft)
        XCTAssertTrue(anyElement(app, "home.root").waitForExistence(timeout: 10))
        try assertOutsideFoldBand(app, context: "home")
        // Keep a picture of the two-pane layout for the UI and QA review.
        attachScreenshot("two-pane-landscape")
        showCaddie(app)
        try assertOutsideFoldBand(app, context: "play")
        showNineteenthHole(app)
        try assertOutsideFoldBand(app, context: "19th hole sample rounds")
        app.buttons["My round"].tap()
        try assertOutsideFoldBand(app, context: "19th hole my round")
        for id in ["swing", "bag"] {
            openTab(app, id)
            try assertOutsideFoldBand(app, context: id)
        }
        openProfile(app)
        try assertOutsideFoldBand(app, context: "profile")
        openCourseSelector(app)
        try assertOutsideFoldBand(app, context: "course selector open")
    }

    func testCourseSelectorStaysInsideTrailingPaneWhenWide() throws {
        let app = launch()
        rotate(app, to: .landscapeLeft)
        let window = windowFrame(app)
        guard window.width >= twoPaneMinimumWidth else {
            throw XCTSkip("Window is \(window.width) pt wide, narrower than \(twoPaneMinimumWidth) pt: no pane boundary to check.")
        }
        openCourseSelector(app)
        // The Play detail sits in the trailing pane, to the right of the 80 pt keep-out band.
        let trailingMin = (window.width / 2).rounded(.down) + 40
        for id in ["downriver", "esmeralda", "indian-canyon", "creek-at-qualchan"] {
            let f = app.buttons["course-option-\(id)"].frame
            XCTAssertGreaterThanOrEqual(f.minX + tolerance, trailingMin, "\(id) option \(f) leaves the trailing pane")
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
        let holeSelected = hudShowsHole(app, 7)
        showNineteenthHole(app)
        return Snapshot(score: firstScoreLabel(app), holeSelected: holeSelected, leaderboardGrossSelected: app.buttons["Gross"].isSelected)
    }

    private func enterState(_ app: XCUIApplication) -> Snapshot {
        showCaddie(app)
        pickHole(app, 7)
        XCTAssertTrue(hudShowsHole(app, 7))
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
        let playTab = isTwoPane(app) ? app.buttons["tab.play"] : tabButton(app, "Play")
        XCTAssertTrue(playTab.waitForExistence(timeout: 10))
        let deadline = Date().addingTimeInterval(10)
        while !playTab.isHittable, Date() < deadline { Thread.sleep(forTimeInterval: 0.25) }
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(snapshot(app), entered)
    }

    // MARK: Product flow

    private func dismissKeyboard(_ app: XCUIApplication) {
        guard app.keyboards.count > 0 else { return }
        for label in ["Return", "return", "Done", "done", "Go", "Search"] where app.keyboards.buttons[label].exists {
            app.keyboards.buttons[label].tap()
            break
        }
        if app.keyboards.count > 0 { app.swipeDown() }
    }

    /// Onboarding (fill the name, step through, finish) -> Home -> Play with the Voice Caddie text fallback (see the chip,
    /// undo) -> 19th Hole -> My Bag -> Profile. Each screen leaves a kept screenshot attachment for the Mac export.
    func testOnboardingThroughProfileFlowWithScreenshots() {
        let app = launch(skipOnboarding: false)

        // Welcome, then the five steps.
        let next = app.buttons["onboarding.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["onboarding.skip"].exists, "onboarding must be skippable")
        next.tap()
        let name = app.textFields["onboarding.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Dale Raaen")
        dismissKeyboard(app)
        XCTAssertTrue(app.buttons["onboarding.voice"].exists, "inline voice button belongs on step 1")
        // Focus the typed-input field: with the keyboard up it must scroll above the Back / Skip / Next bar, not sit under it.
        let typed = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Or type it here' OR label == 'Or type it here'")).firstMatch
        XCTAssertTrue(typed.waitForExistence(timeout: 5), "typed-input field missing")
        typed.tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertLessThanOrEqual(typed.frame.maxY, next.frame.minY + tolerance,
            "typed-input field \(typed.frame) is under the footer bar \(next.frame)")
        attachScreenshot("onboarding")
        dismissKeyboard(app)
        next.tap()

        let handicap = app.buttons["onboarding.handicap.elevenToFifteen"]
        XCTAssertTrue(handicap.waitForExistence(timeout: 5))
        handicap.tap()
        XCTAssertTrue(handicap.isSelected)
        next.tap()

        let course = app.buttons["onboarding.course.downriver"]
        XCTAssertTrue(course.waitForExistence(timeout: 5))
        for id in ["downriver", "esmeralda", "indian-canyon", "creek-at-qualchan"] {
            XCTAssertTrue(app.buttons["onboarding.course.\(id)"].exists, "only the four Spokane courses are offered")
        }
        course.tap()
        next.tap()

        XCTAssertTrue(anyElement(app, "onboarding.driverYards").waitForExistence(timeout: 5))
        app.buttons["onboarding.driver.more"].tap()
        next.tap()

        let wolf = app.buttons["onboarding.game.wolf"]
        XCTAssertTrue(wolf.waitForExistence(timeout: 5))
        for kind in ["nassau", "skins", "matchPlay", "stableford", "bestBall", "wolf"] {
            XCTAssertTrue(app.buttons["onboarding.game.\(kind)"].exists, "missing game \(kind)")
        }
        wolf.tap()
        next.tap()

        XCTAssertTrue(anyElement(app, "onboarding.summary").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["onboarding.voice"].exists, "inline voice button belongs on the summary")
        next.tap()

        // Home.
        XCTAssertTrue(anyElement(app, "home.root").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Dale'")).firstMatch.waitForExistence(timeout: 5), "greeting uses the golfer's name")
        XCTAssertTrue(anyElement(app, "home.checklist").exists)
        XCTAssertTrue(app.buttons["home.startRound"].exists)
        attachScreenshot("home")
        scrollToBottom(app)
        assertAboveTabBar(app, anyElement(app, "home.myBag"), "Home My Bag shortcut")
        attachScreenshot("home-bottom")
        for _ in 0..<4 { app.swipeDown(velocity: .fast) }

        // Play and the Voice Caddie text fallback.
        showCaddie(app)
        revealPlayControls(app)
        let field = app.textFields["voice.textInput"]
        scrollIntoView(app, field)
        field.tap()
        field.typeText("7 iron, 150, short right\n")
        let chip = anyElement(app, "voice.chip")
        XCTAssertTrue(chip.waitForExistence(timeout: 5), "the confirmation chip should appear")
        XCTAssertTrue(app.staticTexts["voice.chipSummary"].label.contains("7i"), "chip reads the parsed club")
        XCTAssertTrue(app.buttons["voice.undo"].exists)
        XCTAssertTrue(app.buttons["voice.commit"].exists)
        XCTAssertTrue(app.buttons["voice.edit"].exists)
        dismissKeyboard(app)
        attachScreenshot("play-voice-caddie")
        app.buttons["voice.undo"].tap()
        XCTAssertTrue(waitUntilGone(chip), "Undo drops the chip")

        // Competition Mode is on the Play tab too.
        let toggle = app.buttons["competition.toggle"]
        scrollBackIntoView(app, toggle)
        XCTAssertEqual(toggle.value as? String, "Off")
        scrollToBottom(app)
        let strokeIndex = anyElement(app, "play.tools.strokeIndex")
        XCTAssertTrue(strokeIndex.waitForExistence(timeout: 5), "Play hole card shows Stroke index")
        assertAboveTabBar(app, strokeIndex, "Play Stroke index row")
        attachScreenshot("play-bottom")
        closePlayToolsIfOpen(app)

        // 19th Hole, My Bag, Profile.
        openTab(app, "nineteenth")
        XCTAssertTrue(app.buttons["My round"].waitForExistence(timeout: 5))
        attachScreenshot("nineteenth-hole")
        scrollToBottom(app)
        attachScreenshot("nineteenth-hole-bottom")
        openTab(app, "bag")
        attachScreenshot("my-bag")
        scrollToBottom(app)
        attachScreenshot("my-bag-bottom")
        openProfile(app)
        XCTAssertTrue(app.buttons["profile.rerunOnboarding"].waitForExistence(timeout: 5) || anyElement(app, "profile.rerunOnboarding").exists)
        attachScreenshot("profile")
        scrollToBottom(app)
        // The last row (erase) must sit above the floating tab bar, not under it.
        let erase = app.buttons["profile.erase"]
        if erase.exists, !isTwoPane(app), app.tabBars.firstMatch.exists {
            XCTAssertLessThanOrEqual(erase.frame.maxY, app.tabBars.firstMatch.frame.minY + tolerance,
                "last Profile row \(erase.frame) is under the tab bar \(app.tabBars.firstMatch.frame)")
        }
        attachScreenshot("profile-bottom")
    }

    /// On iPhone the floating tab bar must not cover the element once the screen is scrolled to the end.
    private func assertAboveTabBar(_ app: XCUIApplication, _ element: XCUIElement, _ what: String) {
        guard !isTwoPane(app), app.tabBars.firstMatch.exists, element.exists else { return }
        XCTAssertLessThanOrEqual(element.frame.maxY, app.tabBars.firstMatch.frame.minY + tolerance,
            "\(what) \(element.frame) is under the tab bar \(app.tabBars.firstMatch.frame)")
    }

    /// Every money-moving game block says it is scored gross while the official stroke indexes are pending.
    func testGameBlocksSayGrossWhileStrokeIndexIsPending() {
        let app = launch()
        app.buttons["home.startRound"].tap()
        XCTAssertTrue(anyElement(app, "play.root").waitForExistence(timeout: 10))
        openTab(app, "nineteenth")
        let myRound = app.buttons["My round"]
        if myRound.waitForExistence(timeout: 3), !myRound.isSelected { myRound.tap() }
        for kind in ["nassau", "skins"] {
            let toggle = app.buttons["nineteenth.game.\(kind)"]
            bringIntoView(app, toggle)
            toggle.tap()
            let label = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS 'Gross (stroke index pending)'")).firstMatch
            XCTAssertTrue(label.waitForExistence(timeout: 5), "\(kind) block is missing the Gross (stroke index pending) label")
        }
        let labels = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Gross (stroke index pending)'")).allElementsBoundByIndex
        XCTAssertGreaterThanOrEqual(labels.count, 2, "one gross label per switched-on game")
        attachScreenshot("nineteenth-hole-gross")
    }

    func testSkippingOnboardingKeepsDefaultsAndRerunComesBack() {
        let app = launch(skipOnboarding: false)
        let skip = app.buttons["onboarding.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 5))
        skip.tap()
        XCTAssertTrue(anyElement(app, "home.root").waitForExistence(timeout: 10))
        openProfile(app)
        let rerun = app.buttons["profile.rerunOnboarding"]
        scrollIntoView(app, rerun)
        rerun.tap()
        XCTAssertTrue(anyElement(app, "onboarding.root").waitForExistence(timeout: 10))
    }

    func testStartingARoundAndCompetitionOffNeedsConfirmation() {
        let app = launch()
        app.buttons["home.startRound"].tap()
        XCTAssertTrue(anyElement(app, "play.root").waitForExistence(timeout: 10))
        revealPlayControls(app)
        let toggle = app.buttons["competition.toggle"]
        scrollBackIntoView(app, toggle)
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "On")
        toggle.tap()
        let confirm = app.buttons["competition.confirmOff"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "turning it off mid-round must ask first")
        XCTAssertEqual(toggle.value as? String, "On", "still on until the golfer confirms")
        confirm.tap()
        XCTAssertEqual(toggle.value as? String, "Off")
    }

    // MARK: Driver + 7 iron bag step

    func testOnboardingBagStepUsesDriverAndSevenIronAnchors() {
        let app = launch(skipOnboarding: false)
        let next = app.buttons["onboarding.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        next.tap()
        XCTAssertTrue(app.textFields["onboarding.name"].waitForExistence(timeout: 5))
        next.tap()
        let handicap = app.buttons["onboarding.handicap.elevenToFifteen"]
        XCTAssertTrue(handicap.waitForExistence(timeout: 5))
        handicap.tap()
        next.tap()
        let course = app.buttons["onboarding.course.downriver"]
        XCTAssertTrue(course.waitForExistence(timeout: 5))
        course.tap()
        next.tap()

        // Two anchors, and the full club list tucked away until asked for.
        XCTAssertTrue(anyElement(app, "onboarding.driverYards").waitForExistence(timeout: 5))
        XCTAssertTrue(anyElement(app, "onboarding.sevenIronYards").exists)
        let toggle = app.buttons["onboarding.bag.toggle"]
        XCTAssertTrue(toggle.exists)
        XCTAssertFalse(anyElement(app, "onboarding.bag.editor").exists, "the club list starts collapsed")
        for id in ["onboarding.driver.less", "onboarding.driver.more", "onboarding.sevenIron.less", "onboarding.sevenIron.more", "onboarding.bag.toggle"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.exists, "missing \(id)")
            XCTAssertGreaterThanOrEqual(button.frame.width + tolerance, minTarget, "\(id) narrower than 44 pt")
            XCTAssertGreaterThanOrEqual(button.frame.height + tolerance, minTarget, "\(id) shorter than 44 pt")
        }
        attachScreenshot("onboarding-driver-7i")

        let sevenBefore = anyElement(app, "onboarding.sevenIronYards").label
        app.buttons["onboarding.sevenIron.more"].tap()
        XCTAssertNotEqual(anyElement(app, "onboarding.sevenIronYards").label, sevenBefore, "the 7 iron stepper changes the 7 iron")
        app.buttons["onboarding.driver.more"].tap()

        toggle.tap()
        XCTAssertTrue(anyElement(app, "onboarding.bag.editor").waitForExistence(timeout: 5), "Customize shows the club list")
        XCTAssertEqual(toggle.label, "Hide club list")
        attachScreenshot("onboarding-driver-7i-customized")
        toggle.tap()
        XCTAssertFalse(anyElement(app, "onboarding.bag.editor").waitForExistence(timeout: 2))

        next.tap()
        XCTAssertTrue(app.buttons["onboarding.game.wolf"].waitForExistence(timeout: 5))
        next.tap()
        XCTAssertTrue(anyElement(app, "onboarding.summary").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["7-iron"].exists, "the summary recaps the 7 iron")
        attachScreenshot("onboarding-summary-7i")
    }
}
