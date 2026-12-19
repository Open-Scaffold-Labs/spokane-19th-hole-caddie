import XCTest

@MainActor
final class LivePlayMapUITests: XCTestCase {
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testLiveMapPanZoomAndTargetDrag() throws {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestReset", "-uiTestSkipOnboarding"]
        app.launch()
        let play = app.tabBars.buttons["Play"]
        if play.waitForExistence(timeout: 5) { play.tap() } else { app.buttons["Play"].firstMatch.tap() }
        let satellite = app.descendants(matching: .any)["survey.satellite"]
        XCTAssertTrue(satellite.waitForExistence(timeout: 15))
        sleep(4)
        attach("live-home")
        XCTAssertFalse(app.buttons["play.hud.recenterMap"].exists, "Recenter hidden at home")

        // Pan: drag on open map area away from the reticle.
        let a = satellite.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.30))
        let b = satellite.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.45))
        a.press(forDuration: 0.05, thenDragTo: b)
        sleep(2)
        attach("live-after-pan")
        let recenter = app.buttons["play.hud.recenterMap"]
        XCTAssertTrue(recenter.waitForExistence(timeout: 5), "Recenter should appear after panning")

        satellite.pinch(withScale: 2.0, velocity: 1.0)
        sleep(2)
        attach("live-after-zoom")

        recenter.tap()
        sleep(2)
        attach("live-after-recenter")
        XCTAssertFalse(recenter.exists, "Recenter hides after recentering")

        // Drag the reticle handle.
        let handle = app.descendants(matching: .any)["play.hud.targetDragLayer"]
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        let before = app.descendants(matching: .any)["play.hud.teeShotCallout"].label
        let h0 = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        h0.press(forDuration: 0.1, thenDragTo: h0.withOffset(CGVector(dx: 60, dy: -70)))
        sleep(1)
        attach("live-after-target-drag")
        let after = app.descendants(matching: .any)["play.hud.teeShotCallout"].label
        print("TEE CALLOUT before=\(before) after=\(after)")
        XCTAssertNotEqual(before, after, "dragging the reticle should change Tee to Target yards")
        XCTAssertFalse(recenter.exists, "dragging the reticle must not pan the map")
    }
}
