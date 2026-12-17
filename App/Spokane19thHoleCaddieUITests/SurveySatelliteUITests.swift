import XCTest

/// The satellite hole view on the Play tab, fed from a DEBUG fixture folder (never committed: survey data is licensed
/// for display only). Skips unless the runner passes TEST_RUNNER_SPOKANE_SURVEY_FIXTURE_DIR, so CI and ordinary runs
/// are unaffected. Attaches portrait and landscape screenshots and checks the Duo rules in the wide layout.
@MainActor
final class SurveySatelliteUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
        try await super.tearDown()
    }

    private func launch(hole: String) throws -> XCUIApplication {
        guard let fixture = ProcessInfo.processInfo.environment["SPOKANE_SURVEY_FIXTURE_DIR"], !fixture.isEmpty else {
            throw XCTSkip("No survey fixture folder for this run")
        }
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestReset", "-uiTestSkipOnboarding"]
        app.launchEnvironment = [
            "SPOKANE_SURVEY_FIXTURE_DIR": fixture,
            "SPOKANE_LAUNCH_HOLE": hole,
            "SPOKANE_LAUNCH_SCROLL": "hole",
        ]
        app.launch()
        return app
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testSatelliteHoleRendersInPortraitAndWideLayouts() throws {
        let hole = ProcessInfo.processInfo.environment["SPOKANE_SURVEY_HOLE"] ?? "downriver:7"
        let app = try launch(hole: hole)
        let satellite = app.descendants(matching: .any)["survey.satellite"]
        XCTAssertTrue(satellite.waitForExistence(timeout: 20), "satellite hole view never appeared")
        Thread.sleep(forTimeInterval: 8) // let the imagery tiles arrive
        attach("satellite-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, app.windows.firstMatch.frame.width < app.windows.firstMatch.frame.height {
            Thread.sleep(forTimeInterval: 0.25)
        }
        Thread.sleep(forTimeInterval: 6)
        attach("satellite-landscape")

        let window = app.windows.firstMatch.frame
        if window.width >= 760 {
            // Two panes: nothing tappable within 40 pt of the window centre (x = 435..515 on the open Duo).
            let band = CGRect(x: window.midX - 40, y: window.minY, width: 80, height: window.height)
            for button in app.buttons.allElementsBoundByIndex where button.exists && button.isHittable {
                XCTAssertFalse(button.frame.intersects(band), "\(button.identifier) sits in the fold band")
            }
            if satellite.exists && !satellite.frame.isEmpty {
                XCTAssertFalse(satellite.frame.intersects(band), "the satellite map crosses the fold band")
            }
        }
        app.descendants(matching: .any)["play.root"].swipeUp()
        Thread.sleep(forTimeInterval: 6)
        attach("satellite-landscape-scrolled")
    }
}
