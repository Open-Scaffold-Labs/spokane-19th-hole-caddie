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
    private func labelFrames(_ app: XCUIApplication, inside map: CGRect) -> [(String, CGRect)] {
        let query = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "survey.label."))
        var seen = Set<String>()
        var frames: [(String, CGRect)] = []
        for element in query.allElementsBoundByIndex where element.exists {
            let frame = element.frame
            guard !frame.isEmpty, frame.intersects(map), seen.insert(element.identifier).inserted else { continue }
            frames.append((element.identifier, frame))
        }
        return frames
    }

    /// Labels never overlap each other and never leave the map, on the holes with the most crowded greens.
    func testSatelliteLabelsNeverOverlapOrLeaveTheMap() throws {
        let holes = (ProcessInfo.processInfo.environment["SPOKANE_SURVEY_HOLES"] ?? "downriver:9").split(separator: ",").map(String.init)
        for hole in holes {
            let app = try launch(hole: hole)
            let satellite = app.descendants(matching: .any)["survey.satellite"]
            XCTAssertTrue(satellite.waitForExistence(timeout: 20), "satellite hole view never appeared for \(hole)")
            Thread.sleep(forTimeInterval: 4)
            let map = satellite.frame
            let frames = labelFrames(app, inside: map)
            XCTAssertGreaterThanOrEqual(frames.count, 3, "expected the feature labels on \(hole), found \(frames.map(\.0))")
            for (i, a) in frames.enumerated() {
                XCTAssertTrue(map.insetBy(dx: -0.5, dy: -0.5).contains(a.1), "\(a.0) leaves the map on \(hole)")
                for b in frames[(i + 1)...] {
                    XCTAssertFalse(a.1.insetBy(dx: 0.5, dy: 0.5).intersects(b.1.insetBy(dx: 0.5, dy: 0.5)),
                                   "\(a.0) overlaps \(b.0) on \(hole)")
                }
            }
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "labels-\(hole.replacingOccurrences(of: ":", with: "-"))"
            shot.lifetime = .keepAlways
            add(shot)
            app.terminate()
        }
    }

    /// Expand opens the interactive map; pinch and Reset work; Close comes back. Every control is at least 44 pt and,
    /// on a wide window, nothing tappable sits in the fold band.
    func testFullScreenSatelliteZoomResetAndClose() throws {
        let app = try launch(hole: ProcessInfo.processInfo.environment["SPOKANE_SURVEY_HOLE"] ?? "downriver:7")
        let expand = app.buttons["survey.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 20), "Expand button missing")
        XCTAssertGreaterThanOrEqual(expand.frame.width, 44)
        XCTAssertGreaterThanOrEqual(expand.frame.height, 44)
        expand.tap()
        let map = app.descendants(matching: .any)["survey.fullscreen.map"]
        XCTAssertTrue(map.waitForExistence(timeout: 10), "full-screen map missing")
        let close = app.buttons["survey.fullscreen.close"]
        let reset = app.buttons["survey.fullscreen.reset"]
        for button in [close, reset] {
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, "\(button.identifier) shorter than 44 pt")
            XCTAssertGreaterThanOrEqual(button.frame.width, 44, "\(button.identifier) narrower than 44 pt")
        }
        XCTAssertTrue(app.descendants(matching: .any)["survey.fullscreen.attribution"].exists, "attribution missing")
        Thread.sleep(forTimeInterval: 5)
        attach("fullscreen-portrait")
        map.pinch(withScale: 2.5, velocity: 2)
        Thread.sleep(forTimeInterval: 3)
        attach("fullscreen-zoomed")
        reset.tap()
        Thread.sleep(forTimeInterval: 2)

        XCUIDevice.shared.orientation = .landscapeLeft
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, app.windows.firstMatch.frame.width < app.windows.firstMatch.frame.height {
            Thread.sleep(forTimeInterval: 0.25)
        }
        Thread.sleep(forTimeInterval: 4)
        attach("fullscreen-landscape")
        let window = app.windows.firstMatch.frame
        if window.width >= 760 {
            let band = CGRect(x: window.midX - 40, y: window.minY, width: 80, height: window.height)
            for button in app.buttons.allElementsBoundByIndex where button.exists && button.isHittable {
                XCTAssertFalse(button.frame.intersects(band), "\(button.identifier) sits in the fold band")
            }
            XCTAssertFalse(map.frame.intersects(band), "the interactive map crosses the fold band")
        }
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(app.descendants(matching: .any)["survey.satellite"].waitForExistence(timeout: 10), "Close did not come back")
    }
}
