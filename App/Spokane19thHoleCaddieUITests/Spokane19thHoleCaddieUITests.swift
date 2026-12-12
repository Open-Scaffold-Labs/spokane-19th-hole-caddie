import XCTest

/// Runs on a Mac against the simulator. Window geometry comes from the app window itself.
final class Spokane19thHoleCaddieUITests: XCTestCase {
    private let minTarget: CGFloat = 44
    private let tolerance: CGFloat = 0.5

    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        return app
    }

    private func visibleButtons(_ app: XCUIApplication) -> [XCUIElement] {
        app.buttons.allElementsBoundByIndex.filter { $0.exists && $0.isHittable }
    }

    func testEveryButtonMeetsMinimumTouchTarget() {
        let app = launch()
        XCTAssertTrue(app.buttons["Hole 1"].waitForExistence(timeout: 10))
        for button in visibleButtons(app) {
            let f = button.frame
            XCTAssertGreaterThanOrEqual(f.width + tolerance, minTarget, "\(button.label) is \(f.width) wide")
            XCTAssertGreaterThanOrEqual(f.height + tolerance, minTarget, "\(button.label) is \(f.height) tall")
        }
    }

    func testNoButtonIntersectsFoldBandWhenWindowIsWide() {
        let app = launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["Hole 1"].waitForExistence(timeout: 10))
        let window = app.windows.firstMatch.frame
        guard window.width >= 760 else { return } // single pane: no fold band to avoid
        let center = (window.width / 2).rounded(.down)
        let band = (center - 40)...(center + 40)
        for button in visibleButtons(app) {
            let f = button.frame
            let intersects = f.maxX > band.lowerBound + tolerance && f.minX < band.upperBound - tolerance
            XCTAssertFalse(intersects, "\(button.label) \(f) intersects fold band \(band)")
        }
    }

    func testSelectedHoleAndScoreSurviveOrientationChange() {
        let app = launch()
        XCTAssertTrue(app.buttons["Hole 7"].waitForExistence(timeout: 10))
        app.buttons["Hole 7"].tap()
        if app.buttons["The 19th Hole"].exists { app.buttons["The 19th Hole"].tap() }
        let more = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More strokes for'")).firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let scored = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' strokes'")).count

        XCUIDevice.shared.orientation = .landscapeLeft
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.orientation = .landscapeRight

        if app.buttons["The 19th Hole"].exists { app.buttons["The 19th Hole"].tap() }
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Hole 7'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' strokes'")).count, scored)
        if app.buttons["The Caddie"].exists { app.buttons["The Caddie"].tap() }
        XCTAssertTrue(app.buttons["Hole 7"].isSelected)
    }
}
