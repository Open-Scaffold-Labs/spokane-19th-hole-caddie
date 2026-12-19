import XCTest

/// The Play HUD draws Apple Maps satellite from the mapped tee and green points when no survey is loaded, which is the
/// release / TestFlight case (no survey server configured). Runs WITHOUT SPOKANE_SURVEY_FIXTURE_DIR on purpose.
@MainActor
final class OnDeviceSatelliteUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
        try await super.tearDown()
    }

    private func launch() -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestReset", "-uiTestSkipOnboarding"]
        app.launchEnvironment = ["SPOKANE_SURVEY_FIXTURE_DIR": ""]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["home.root"].waitForExistence(timeout: 15), "home.root never appeared")
        let play = app.tabBars.buttons["Play"]
        if play.waitForExistence(timeout: 3) { play.tap() } else { app.buttons["Play"].firstMatch.tap() }
        XCTAssertTrue(app.descendants(matching: .any)["play.root"].waitForExistence(timeout: 10), "play.root missing")
        return app
    }

    private func closeTools(_ app: XCUIApplication) {
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "Done button missing on Tools sheet")
        done.tap()
        XCTAssertTrue(app.buttons["play.hud.tools"].waitForExistence(timeout: 5), "Tools sheet did not close")
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testSatelliteMapRendersWithoutSurveyAndSketchToggleStillWorks() throws {
        let app = launch()
        let satellite = app.descendants(matching: .any)["survey.satellite"]
        XCTAssertTrue(satellite.waitForExistence(timeout: 15), "satellite map missing on Play without a survey")
        XCTAssertTrue(app.descendants(matching: .any)["survey.label.tee"].waitForExistence(timeout: 10), "TEE label missing")
        XCTAssertTrue(app.descendants(matching: .any)["survey.label.green"].waitForExistence(timeout: 10), "GREEN label missing")
        XCTAssertTrue(app.buttons["survey.expand"].exists, "expand control should be the satellite expand")
        sleep(3) // let the imagery tiles draw before the screenshot
        attach("ondevice-satellite-downriver-hole1")

        // Next hole keeps the satellite map.
        app.buttons["play.hud.nextHole"].tap()
        XCTAssertTrue(satellite.waitForExistence(timeout: 10), "satellite map missing on hole 2")
        sleep(2)
        attach("ondevice-satellite-downriver-hole2")

        // Tools > Map Layers switches to Sketch and back to Satellite.
        app.buttons["play.hud.tools"].tap()
        let layers = app.buttons["play.tools.row.mapLayers"]
        XCTAssertTrue(layers.waitForExistence(timeout: 10), "Map Layers row missing in Tools")
        layers.tap()
        closeTools(app)
        XCTAssertTrue(app.buttons["play.hud.zoom"].waitForExistence(timeout: 10), "Sketch should be drawn after toggling Map Layers")
        XCTAssertFalse(satellite.exists, "satellite should be hidden in Sketch")
        attach("ondevice-sketch-after-toggle")
        app.buttons["play.hud.tools"].tap()
        XCTAssertTrue(layers.waitForExistence(timeout: 10))
        layers.tap()
        closeTools(app)
        XCTAssertTrue(satellite.waitForExistence(timeout: 10), "satellite should come back after toggling Map Layers again")
    }
}
