import XCTest

/// The 19th Hole hub's underline tabs (My round, Shared, Sample rounds) must sit side by side without overlapping,
/// in portrait and in landscape / two-pane.
@MainActor
final class NineteenthHubTabsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    override func tearDown() async throws {
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
        try await super.tearDown()
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func openNineteenth(_ app: XCUIApplication) {
        let inTabBar = app.tabBars.buttons["19th Hole"]
        if inTabBar.waitForExistence(timeout: 3) {
            inTabBar.tap()
        } else {
            let sidebar = app.buttons["tab.nineteenth"]
            if sidebar.exists && sidebar.isHittable {
                sidebar.tap()
            } else {
                app.buttons.matching(NSPredicate(format: "label == %@", "19th Hole")).firstMatch.tap()
            }
        }
        XCTAssertTrue(app.buttons["Sample rounds"].waitForExistence(timeout: 10), "Sample rounds tab missing")
    }

    private func checkTabs(_ app: XCUIApplication, context: String) {
        let titles = ["My round", "Shared", "Sample rounds"]
        var frames: [(String, CGRect)] = []
        for title in titles {
            let button = app.buttons[title]
            if button.exists { frames.append((title, button.frame)) }
        }
        let window = app.windows.firstMatch.frame
        print("HUBTABS \(context) window=\(window) " + frames.map { "\($0.0)=\($0.1)" }.joined(separator: " "))
        XCTAssertGreaterThanOrEqual(frames.count, 2, "\(context): hub tabs missing")
        for i in frames.indices {
            for j in frames.indices where j > i {
                let overlap = frames[i].1.intersection(frames[j].1)
                XCTAssertTrue(overlap.isNull || overlap.isEmpty,
                              "\(context): \(frames[i].0) \(frames[i].1) overlaps \(frames[j].0) \(frames[j].1)")
            }
            XCTAssertGreaterThanOrEqual(frames[i].1.height + 0.5, 44, "\(context): \(frames[i].0) shorter than 44 pt")
            XCTAssertTrue(window.contains(frames[i].1.insetBy(dx: 0.5, dy: 0.5)),
                          "\(context): \(frames[i].0) \(frames[i].1) runs outside the window \(window)")
        }
        // Large accessibility text makes the titles too wide for one row on the closed Duo; they then stack.
        if frames.count == 3, frames[0].1.height > 50 {
            XCTAssertGreaterThanOrEqual(frames[1].1.minY + 0.5, frames[0].1.maxY,
                                        "\(context): Shared should sit below My round at large text")
            XCTAssertGreaterThanOrEqual(frames[2].1.minY + 0.5, frames[1].1.maxY,
                                        "\(context): Sample rounds should sit below Shared at large text")
        }
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestReset", "-uiTestSkipOnboarding"]
        app.launch()
        return app
    }

    func testHubTabsDoNotOverlapInPortrait() {
        XCUIDevice.shared.orientation = .portrait
        let app = launchApp()
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["home.root"].waitForExistence(timeout: 15))
        openNineteenth(app)
        checkTabs(app, context: "portrait")
        attach("hub-portrait-myround")
        app.buttons["Sample rounds"].tap()
        checkTabs(app, context: "portrait sample")
        attach("hub-portrait-sample")
    }

    func testHubTabsDoNotOverlapInLandscape() {
        XCUIDevice.shared.orientation = .portrait
        let app = launchApp()
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["home.root"].waitForExistence(timeout: 15))
        openNineteenth(app)
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        checkTabs(app, context: "landscape")
        attach("hub-landscape-myround")
        app.buttons["Sample rounds"].tap()
        checkTabs(app, context: "landscape sample")
        attach("hub-landscape-sample")
    }
}
