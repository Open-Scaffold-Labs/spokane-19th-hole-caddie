import XCTest
@testable import SpokaneGolfCore

final class SurveyLabelLayoutTests: XCTestCase {
    private let bounds = SurveyLabelLayout.Rect(x: 0, y: 0, width: 300, height: 500)

    private func item(_ id: String, _ x: Double, _ y: Double, priority: Int = 1, centered: Bool = false) -> SurveyLabelLayout.Item {
        let size = SurveyLabelLayout.estimatedSize(of: id)
        return .init(id: id, anchorX: x, anchorY: y, width: size.width, height: size.height, priority: priority,
                     prefersCentered: centered)
    }

    private func assertNoOverlaps(_ placements: [SurveyLabelLayout.Placement], file: StaticString = #filePath, line: UInt = #line) {
        for (i, a) in placements.enumerated() {
            XCTAssertTrue(bounds.contains(a.rect), "\(a.id) leaves the map", file: file, line: line)
            for b in placements[(i + 1)...] {
                XCTAssertFalse(a.rect.intersects(b.rect), "\(a.id) overlaps \(b.id)", file: file, line: line)
            }
        }
    }

    func testTwoLabelsOnNearlyTheSamePointAreSeparated() {
        let placed = SurveyLabelLayout.place([item("BUNKER 1", 150, 100), item("BUNKER 2", 152, 104)], in: bounds)
        XCTAssertEqual(placed.count, 2)
        assertNoOverlaps(placed)
        XCTAssertTrue(placed.allSatisfy(\.hasLeader))
    }

    func testACrowdedGreenStillPlacesEveryLabelWithoutOverlap() {
        let items = [item("GREEN", 150, 60, priority: 0), item("BUNKER 1", 160, 70), item("BUNKER 2", 140, 72),
                     item("BUNKER 3", 150, 80), item("+30 ft", 148, 62, priority: 2), item("WATER", 155, 65)]
        let placed = SurveyLabelLayout.place(items, in: bounds)
        XCTAssertEqual(placed.count, items.count)
        assertNoOverlaps(placed)
    }

    func testLabelsNearTheEdgeStayInsideTheMap() {
        let placed = SurveyLabelLayout.place([item("BUNKER 1", 296, 4), item("GREEN", 2, 498)], in: bounds)
        XCTAssertEqual(placed.count, 2)
        assertNoOverlaps(placed)
    }

    func testReservedCornersAreAvoidedAndCenteredLabelsSitOnTheirPoint() {
        let corner = SurveyLabelLayout.Rect(x: 0, y: 470, width: 120, height: 30)
        let placed = SurveyLabelLayout.place([item("TEE", 40, 480), item("150", 200, 250, centered: true)],
                                             in: bounds, avoiding: [corner])
        XCTAssertFalse(placed[0].rect.intersects(corner))
        let yardage = placed.first { $0.id == "150" }!
        XCTAssertFalse(yardage.hasLeader)
    }

    func testPlacementIsDeterministic() {
        let items = (0..<8).map { item("BUNKER \($0)", 150 + Double($0), 200 + Double($0 % 3)) }
        XCTAssertEqual(SurveyLabelLayout.place(items, in: bounds), SurveyLabelLayout.place(items, in: bounds))
    }
}
