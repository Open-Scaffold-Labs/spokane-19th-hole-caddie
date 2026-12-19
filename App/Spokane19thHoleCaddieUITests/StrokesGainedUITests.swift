import XCTest

@MainActor
final class StrokesGainedUITests: XCTestCase {
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func openTab(_ app: XCUIApplication, _ title: String) {
        let inTabBar = app.tabBars.buttons[title]
        if inTabBar.waitForExistence(timeout: 5) { inTabBar.tap() } else { app.buttons[title].firstMatch.tap() }
    }

    /// Scrolls down until the element is hittable, or gives up after a few swipes.
    @discardableResult
    private func scrollTo(_ app: XCUIApplication, _ target: XCUIElement, maxSwipes: Int = 6) -> Bool {
        var swipes = 0
        while !(target.exists && target.isHittable), swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
        return target.exists && target.isHittable
    }

    private func assertTouchTarget(_ element: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(element.frame.width, 44, "\(name) width \(element.frame.width)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.height, 44, "\(name) height \(element.frame.height)", file: file, line: line)
    }

    func testMyBagStrokesGainedSampleRoundsAndBenchmarks() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestReset", "-uiTestSkipOnboarding"]
        app.launch()

        openTab(app, "My Bag")
        let card = element(app, "bag.strokesGained")
        XCTAssertTrue(card.waitForExistence(timeout: 10), "My Bag shows the Strokes Gained & Putting card")
        assertTouchTarget(card, "My Bag Strokes Gained card")
        card.tap()

        XCTAssertTrue(element(app, "sg.screen").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "sg.empty").waitForExistence(timeout: 5), "Empty state before any rounds")

        let toggle = element(app, "sg.sampleToggle")
        XCTAssertTrue(scrollTo(app, toggle), "Sample rounds toggle is reachable")
        assertTouchTarget(toggle, "Preview sample rounds toggle")
        toggle.tap()

        // Back to the top of the detail screen.
        for _ in 0..<3 { app.swipeDown() }
        XCTAssertTrue(element(app, "sg.total").waitForExistence(timeout: 5), "Total strokes gained readout")
        XCTAssertTrue(element(app, "sg.sampleBanner").exists, "Sample banner labels fictional rounds")
        for category in ["offTheTee", "approach", "aroundTheGreen", "putting"] {
            XCTAssertTrue(element(app, "sg.bar.\(category)").exists, "Bar for \(category)")
        }
        attach("sg-overview")

        let picker = element(app, "sg.benchmarkPicker")
        XCTAssertTrue(scrollTo(app, picker), "Benchmark picker is reachable")
        for benchmark in ["scratch", "handicap5", "handicap10", "handicap15", "handicap20", "tourPro"] {
            let button = element(app, "sg.benchmark.\(benchmark)")
            XCTAssertTrue(button.exists, "Benchmark \(benchmark)")
            assertTouchTarget(button, "Benchmark \(benchmark)")
        }
        let scratchBefore = element(app, "sg.total").label
        element(app, "sg.benchmark.tourPro").tap()
        XCTAssertTrue(element(app, "sg.benchmark.tourPro").isSelected)
        print("TOTAL scratch-default=\(scratchBefore) after tour tap=\(element(app, "sg.total").label)")

        XCTAssertTrue(scrollTo(app, element(app, "sg.bucket.twentyPlus")), "Putting breakdown is reachable")
        app.swipeUp()
        for id in ["sg.puttsPerRound", "sg.puttsPerGIR", "sg.sgPutting", "sg.onePutt", "sg.threePutt",
                   "sg.bucket.under5", "sg.bucket.fiveToTen", "sg.bucket.tenToTwenty", "sg.bucket.twentyPlus"] {
            XCTAssertTrue(element(app, id).exists, "Putting stat \(id)")
        }
        attach("sg-putting-breakdown")

        XCTAssertTrue(scrollTo(app, element(app, "sg.fairways")))
        XCTAssertTrue(element(app, "sg.gir").exists)
        XCTAssertTrue(element(app, "sg.scrambling").exists)
        XCTAssertTrue(element(app, "sg.focus").exists, "Focus area shown outside Competition Mode")

        element(app, "sg.back").tap()
        XCTAssertTrue(element(app, "bag.strokesGained").waitForExistence(timeout: 5), "Back returns to My Bag")
    }

    func testPlayScoreSheetLogsPuttsFirstPuttAndFairway() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestReset", "-uiTestSkipOnboarding"]
        app.launch()

        let start = app.buttons["home.startRound"]
        if start.waitForExistence(timeout: 5) {
            start.tap()
        } else {
            openTab(app, "Play")
        }
        let score = element(app, "play.hud.score")
        if score.waitForExistence(timeout: 8) {
            score.tap()
        } else {
            XCTFail("Score & Notes button not found")
        }

        let plus = element(app, "play.score.plus")
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        plus.tap() // records par on the unscored hole

        let quick = element(app, "play.quickStats")
        XCTAssertTrue(quick.waitForExistence(timeout: 5), "Quick putts / first putt / fairway controls")
        scrollTo(app, element(app, "play.putts.chip.2"), maxSwipes: 3)

        let twoPutts = element(app, "play.putts.chip.2")
        XCTAssertTrue(twoPutts.exists)
        for value in 0...5 { assertTouchTarget(element(app, "play.putts.chip.\(value)"), "Putts chip \(value)") }
        twoPutts.tap()
        XCTAssertTrue(twoPutts.isSelected, "2 putts selected")

        let fifteen = element(app, "play.firstPutt.chip.15")
        for feet in [5, 10, 15, 25, 40] { assertTouchTarget(element(app, "play.firstPutt.chip.\(feet)"), "First putt \(feet) ft") }
        scrollTo(app, fifteen, maxSwipes: 3)
        fifteen.tap()
        XCTAssertTrue(fifteen.isSelected, "15 ft first putt selected")

        // Downriver hole 1 is a par 5, so the fairway chips are shown.
        let hit = element(app, "play.fairway.chip.hit")
        if hit.exists {
            for key in ["left", "hit", "right"] { assertTouchTarget(element(app, "play.fairway.chip.\(key)"), "Fairway \(key)") }
            scrollTo(app, hit, maxSwipes: 3)
            hit.tap()
            XCTAssertTrue(hit.isSelected, "Fairway hit selected")
        } else {
            XCTFail("Fairway chips should show on a par 5")
        }
        app.scrollViews.firstMatch.swipeUp()
        sleep(1)
        XCTAssertTrue(hit.isHittable, "Fairway chips visible after scrolling the sheet")
        attach("sg-play-score-putts")

        // The dashboard picks the logged hole up live.
        app.terminate()
        app.launchArguments = []
        app.launch()
        openTab(app, "My Bag")
        let card = element(app, "bag.strokesGained")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        XCTAssertTrue(element(app, "sg.total").waitForExistence(timeout: 5), "Logged hole feeds Strokes Gained")
        XCTAssertTrue(element(app, "sg.roundsLine").label.contains("includes the round in progress"))
        XCTAssertFalse(element(app, "sg.sampleToggle").exists, "No sample toggle once real data exists")
    }
}
