import XCTest
@testable import SpokaneGolfCore

final class DuoLayoutRulesTests: XCTestCase {
    func testConstants() {
        XCTAssertEqual(DuoLayoutRules.splitThresholdPt, 760)
        XCTAssertEqual(DuoLayoutRules.foldGutterPt, 40)
        XCTAssertEqual(DuoLayoutRules.foldExclusionBand, 435...515)
        XCTAssertEqual(DuoLayoutRules.rightRailSafeInsetPt, 84)
        XCTAssertEqual(DuoLayoutRules.minTouchTargetPt, 44)
    }

    func testThresholdBoundary() {
        XCTAssertEqual(DuoLayoutRules.layoutMode(forWindowWidth: 759.9, trailingSafeInset: 0, leadingSafeInset: 0), .singlePane)
        XCTAssertEqual(
            DuoLayoutRules.layoutMode(forWindowWidth: 760, trailingSafeInset: 0, leadingSafeInset: 0),
            .twoPane(leftWidth: 360, gutterWidth: 40, rightWidth: 360)
        )
    }

    func testInnerDisplayWithTrailingRail() {
        let mode = DuoLayoutRules.layoutMode(forWindowWidth: 951, trailingSafeInset: 84, leadingSafeInset: 0)
        XCTAssertEqual(mode, .twoPane(leftWidth: 413.5, gutterWidth: 40, rightWidth: 413.5))
        if case let .twoPane(l, g, r) = mode {
            XCTAssertEqual(l + g + r + 84, 951)
            XCTAssertEqual(g, 40)
        }
    }

    func testLeadingInsetIsSubtracted() {
        XCTAssertEqual(
            DuoLayoutRules.layoutMode(forWindowWidth: 900, trailingSafeInset: 84, leadingSafeInset: 20),
            .twoPane(leftWidth: 378, gutterWidth: 40, rightWidth: 378)
        )
    }

    func testOuterDisplayAndStandardPhoneAreSinglePane() {
        XCTAssertEqual(DuoLayoutRules.layoutMode(forWindowWidth: 466, trailingSafeInset: 84, leadingSafeInset: 0), .singlePane)
        XCTAssertEqual(DuoLayoutRules.layoutMode(forWindowWidth: 393, trailingSafeInset: 0, leadingSafeInset: 0), .singlePane)
    }

    func testFoldExclusionBand() {
        // Controls fully on either side of the fold are fine.
        XCTAssertTrue(DuoLayoutRules.isInteractiveFrameAllowed(minX: 20, maxX: 413.5, windowWidth: 951))
        XCTAssertTrue(DuoLayoutRules.isInteractiveFrameAllowed(minX: 515, maxX: 860, windowWidth: 951))
        XCTAssertTrue(DuoLayoutRules.isInteractiveFrameAllowed(minX: 300, maxX: 435, windowWidth: 951))
        // Anything touching the band interior is not.
        XCTAssertFalse(DuoLayoutRules.isInteractiveFrameAllowed(minX: 440, maxX: 500, windowWidth: 951))
        XCTAssertFalse(DuoLayoutRules.isInteractiveFrameAllowed(minX: 400, maxX: 450, windowWidth: 951))
        XCTAssertFalse(DuoLayoutRules.isInteractiveFrameAllowed(minX: 500, maxX: 600, windowWidth: 951))
        XCTAssertFalse(DuoLayoutRules.isInteractiveFrameAllowed(minX: 100, maxX: 800, windowWidth: 951))
        // In single-pane mode there is no fold band to avoid.
        XCTAssertTrue(DuoLayoutRules.isInteractiveFrameAllowed(minX: 440, maxX: 460, windowWidth: 466))
    }

    func testFoldContentInsetsKeepPanesOutOfBand() {
        let mode = DuoLayoutRules.layoutMode(forWindowWidth: 951, trailingSafeInset: 84, leadingSafeInset: 0)
        let insets = DuoLayoutRules.foldContentInsets(for: mode)
        XCTAssertEqual(insets.left, 0)
        XCTAssertEqual(insets.right, 61.5)
        // Right pane starts at 453.5; with the inset its content starts at the band edge.
        XCTAssertTrue(DuoLayoutRules.isInteractiveFrameAllowed(minX: 453.5 + insets.right, maxX: 867, windowWidth: 951))
        XCTAssertTrue(DuoLayoutRules.isInteractiveFrameAllowed(minX: 0, maxX: 413.5 - insets.left, windowWidth: 951))
        XCTAssertEqual(DuoLayoutRules.foldContentInsets(for: .singlePane).right, 0)
        let wide = DuoLayoutRules.layoutMode(forWindowWidth: 1100, trailingSafeInset: 84, leadingSafeInset: 0)
        XCTAssertEqual(DuoLayoutRules.foldContentInsets(for: wide).left, 488 - 435)
        XCTAssertEqual(DuoLayoutRules.foldContentInsets(for: wide).right, 0)
    }

    func testTouchTarget() {
        XCTAssertTrue(DuoLayoutRules.meetsMinTouchTarget(width: 44, height: 44))
        XCTAssertFalse(DuoLayoutRules.meetsMinTouchTarget(width: 43.9, height: 44))
        XCTAssertFalse(DuoLayoutRules.meetsMinTouchTarget(width: 44, height: 30))
    }
}
