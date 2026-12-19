import XCTest
@testable import SpokaneGolfCore

final class DuoLayoutRulesTests: XCTestCase {
    func testConstants() {
        XCTAssertEqual(DuoLayoutRules.splitThresholdPt, 760)
        XCTAssertEqual(DuoLayoutRules.foldGutterPt, 40)
        XCTAssertEqual(DuoLayoutRules.foldExclusionBand, 435...515)
        XCTAssertEqual(DuoLayoutRules.rightRailSafeInsetPt, 84)
        XCTAssertEqual(DuoLayoutRules.minTouchTargetPt, 44)
        // Control column wide enough that paired (icon-only) landscape cells are each at least 44 pt:
        // (100 - 2 x 3 pt padding - 2 pt gap) / 2 = 46 pt; 96 pt is the narrowest column that keeps 44 pt.
        XCTAssertGreaterThanOrEqual(DuoLayoutRules.controlColumnWidthPt, 100)
        XCTAssertGreaterThanOrEqual(DuoLayoutRules.minPairedColumnWidthPt, 96)
        let pairedCellWidth = (DuoLayoutRules.minPairedColumnWidthPt - 2 * 3 - 2) / 2
        XCTAssertGreaterThanOrEqual(pairedCellWidth, DuoLayoutRules.minTouchTargetPt)
    }

    private func panes(_ width: Double, trailing: Double = 84, leading: Double = 0) -> (l: PaneFrame, g: PaneFrame, t: PaneFrame)? {
        guard case let .twoPane(l, g, t) = DuoLayoutRules.layoutMode(
            forWindowWidth: width, trailingSafeInset: trailing, leadingSafeInset: leading
        ) else { return nil }
        return (l, g, t)
    }

    func testThresholdBoundary() {
        XCTAssertEqual(DuoLayoutRules.layoutMode(forWindowWidth: 759.9, trailingSafeInset: 0, leadingSafeInset: 0), .singlePane)
        XCTAssertNotNil(panes(760, trailing: 0))
    }

    func testOpenDisplayGeometryAt951() throws {
        let p = try XCTUnwrap(panes(951))
        XCTAssertEqual(p.g, PaneFrame(minX: 455, maxX: 495))
        XCTAssertEqual(DuoLayoutRules.foldExclusionBand(forWindowWidth: 951), 435...515)
        XCTAssertEqual(DuoLayoutRules.foldExclusionBand(forWindowWidth: 951), DuoLayoutRules.foldExclusionBand)
        XCTAssertEqual(p.l, PaneFrame(minX: 0, maxX: 435))
        XCTAssertEqual(p.t, PaneFrame(minX: 515, maxX: 867))
    }

    func testBandFollowsWindowCenterAt760And1024() throws {
        let p760 = try XCTUnwrap(panes(760))
        XCTAssertEqual(p760.g, PaneFrame(minX: 360, maxX: 400))
        XCTAssertEqual(p760.l, PaneFrame(minX: 0, maxX: 340))
        XCTAssertEqual(p760.t, PaneFrame(minX: 420, maxX: 676))
        let p1024 = try XCTUnwrap(panes(1024))
        XCTAssertEqual(p1024.g, PaneFrame(minX: 492, maxX: 532))
        XCTAssertEqual(p1024.l, PaneFrame(minX: 0, maxX: 472))
        XCTAssertEqual(p1024.t, PaneFrame(minX: 552, maxX: 940))
    }

    func testLeadingInsetClipsLeadingPane() throws {
        let p = try XCTUnwrap(panes(900, trailing: 84, leading: 20))
        XCTAssertEqual(p.l, PaneFrame(minX: 20, maxX: 410))
        XCTAssertEqual(p.t, PaneFrame(minX: 490, maxX: 816))
    }

    func testNoPaneContentFrameIntersectsBand() throws {
        for width in [760.0, 800, 951, 1024, 1100] {
            let band = DuoLayoutRules.foldExclusionBand(forWindowWidth: width)
            let p = try XCTUnwrap(panes(width))
            XCTAssertLessThanOrEqual(p.l.maxX, band.lowerBound)
            XCTAssertGreaterThanOrEqual(p.t.minX, band.upperBound)
            XCTAssertTrue(DuoLayoutRules.isInteractiveFrameAllowed(minX: p.l.minX, maxX: p.l.maxX, windowWidth: width))
            XCTAssertTrue(DuoLayoutRules.isInteractiveFrameAllowed(minX: p.t.minX, maxX: p.t.maxX, windowWidth: width))
            XCTAssertEqual(p.g.minX + p.g.width / 2, (width / 2).rounded(.down))
            XCTAssertEqual(p.g.width, 40)
        }
    }

    func testOuterDisplayAndStandardPhoneAreSinglePane() {
        XCTAssertEqual(DuoLayoutRules.layoutMode(forWindowWidth: 466, trailingSafeInset: 84, leadingSafeInset: 0), .singlePane)
        XCTAssertEqual(DuoLayoutRules.layoutMode(forWindowWidth: 393, trailingSafeInset: 0, leadingSafeInset: 0), .singlePane)
    }

    func testFoldExclusionBand() {
        XCTAssertTrue(DuoLayoutRules.isInteractiveFrameAllowed(minX: 20, maxX: 435, windowWidth: 951))
        XCTAssertTrue(DuoLayoutRules.isInteractiveFrameAllowed(minX: 515, maxX: 860, windowWidth: 951))
        XCTAssertFalse(DuoLayoutRules.isInteractiveFrameAllowed(minX: 440, maxX: 500, windowWidth: 951))
        XCTAssertFalse(DuoLayoutRules.isInteractiveFrameAllowed(minX: 400, maxX: 450, windowWidth: 951))
        XCTAssertFalse(DuoLayoutRules.isInteractiveFrameAllowed(minX: 500, maxX: 600, windowWidth: 951))
        XCTAssertFalse(DuoLayoutRules.isInteractiveFrameAllowed(minX: 100, maxX: 800, windowWidth: 951))
        // The band moves with the window: x=450 is clear at 1024 but blocked at 951.
        XCTAssertTrue(DuoLayoutRules.isInteractiveFrameAllowed(minX: 400, maxX: 450, windowWidth: 1024))
        XCTAssertTrue(DuoLayoutRules.isInteractiveFrameAllowed(minX: 440, maxX: 460, windowWidth: 466))
    }

    func testTouchTarget() {
        XCTAssertTrue(DuoLayoutRules.meetsMinTouchTarget(width: 44, height: 44))
        XCTAssertFalse(DuoLayoutRules.meetsMinTouchTarget(width: 43.9, height: 44))
        XCTAssertFalse(DuoLayoutRules.meetsMinTouchTarget(width: 44, height: 30))
    }

    func testSideControlRailByAvailableSpace() {
        // Regular portrait phones keep the standard bottom tab bar and portrait layout.
        XCTAssertFalse(DuoLayoutRules.usesSideControlRail(windowWidth: 393, windowHeight: 852))
        XCTAssertFalse(DuoLayoutRules.usesSideControlRail(windowWidth: 440, windowHeight: 956))
        XCTAssertFalse(DuoLayoutRules.usesSideControlRail(windowWidth: 375, windowHeight: 667))
        // Short, wide single-pane windows (closed outer display) and two-pane windows use the side column.
        XCTAssertTrue(DuoLayoutRules.usesSideControlRail(windowWidth: 466, windowHeight: 678))
        XCTAssertTrue(DuoLayoutRules.usesSideControlRail(windowWidth: 951, windowHeight: 669))
        XCTAssertTrue(DuoLayoutRules.usesSideControlRail(windowWidth: 669, windowHeight: 951))
    }
}
