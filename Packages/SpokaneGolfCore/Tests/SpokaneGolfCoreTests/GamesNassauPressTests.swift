import XCTest
@testable import SpokaneGolfCore

final class GamesNassauPressTests: XCTestCase {
    private func cfg(presses: [Press] = []) throws -> NassauConfig {
        try NassauConfig(sideA: ["a"], sideB: ["b"], stakeCents: 500, presses: presses)
    }

    // A wins holes 1 and 2 -> B is 2 down after hole 2 -> press from hole 3 in front, overall.
    private var twoDown: [String: [Int: Int]] {
        ["a": GT.card([3, 3, 4, 4]), "b": GT.card([4, 4, 4, 4])]
    }

    func testTwoDownTriggersPressOnNextHole() throws {
        let p = try NassauPresses.autoPresses(sideA: ["a"], sideB: ["b"], scores: twoDown, downBy: 2, stakeCents: 500)
        XCTAssertEqual(p.map(\.segment), [.front, .overall])
        XCTAssertEqual(p.map(\.startHole), [3, 3])
        XCTAssertTrue(p.allSatisfy { $0.stakeCents == 500 })
    }

    func testNoTriggerWhenNeverTwoDown() throws {
        let a = GT.card([3, 4, 3, 4, 3, 4])
        let b = GT.card([4, 3, 4, 3, 4, 3])
        let p = try NassauPresses.autoPresses(sideA: ["a"], sideB: ["b"], scores: ["a": a, "b": b], downBy: 2, stakeCents: 500)
        XCTAssertTrue(p.isEmpty)
    }

    func testPressOnPressWhenLatestMatchGoesDown() throws {
        // A wins 1,2 -> press at 3; A wins 3,4 -> press at 5 (press on the press).
        let a = GT.card([3, 3, 3, 3, 4]), b = GT.card([4, 4, 4, 4, 4])
        let p = try NassauPresses.autoPresses(sideA: ["a"], sideB: ["b"], scores: ["a": a, "b": b], downBy: 2, stakeCents: 100)
        XCTAssertEqual(p.filter { $0.segment == .front }.map(\.startHole), [3, 5])
    }

    func testNoPressWhenNextHoleOutsideSegment() throws {
        // A wins 8 and 9: hole 9 is the last of the front, so no front press; overall continues to hole 10.
        let a = GT.card([4, 4, 4, 4, 4, 4, 4, 3, 3]), b = GT.card([4, 4, 4, 4, 4, 4, 4, 4, 4])
        let p = try NassauPresses.autoPresses(sideA: ["a"], sideB: ["b"], scores: ["a": a, "b": b], downBy: 2, stakeCents: 100)
        XCTAssertFalse(p.contains { $0.segment == .front })
        XCTAssertEqual(p.filter { $0.segment == .overall }.map(\.startHole), [10])
    }

    func testPressCapNeverExceedsMax() throws {
        let a = GT.all(3), b = GT.all(4)
        let p = try NassauPresses.autoPresses(sideA: ["a"], sideB: ["b"], scores: ["a": a, "b": b], downBy: 1, stakeCents: 100)
        XCTAssertLessThanOrEqual(p.count, StakeRules.maxNassauPresses)
        XCTAssertEqual(p.count, StakeRules.maxNassauPresses)
        let capped = try NassauPresses.autoPresses(sideA: ["a"], sideB: ["b"], scores: ["a": a, "b": b], downBy: 1, stakeCents: 100, existingPressCount: 17)
        XCTAssertEqual(capped.count, 1)
        _ = try NassauConfig(sideA: ["a"], sideB: ["b"], stakeCents: 100, presses: p)
    }

    func testInvalidDownByAndStakeThrow() {
        XCTAssertThrowsError(try NassauPresses.autoPresses(sideA: ["a"], sideB: ["b"], scores: [:], downBy: 0, stakeCents: 100))
        XCTAssertThrowsError(try NassauPresses.autoPresses(sideA: ["a"], sideB: ["b"], scores: [:], downBy: 2, stakeCents: 100_001))
    }

    func testManualPressValidation() throws {
        XCTAssertEqual(try NassauPresses.manualPress(startHole: 5, segment: .front, stakeCents: 200).startHole, 5)
        XCTAssertThrowsError(try NassauPresses.manualPress(startHole: 10, segment: .front, stakeCents: 200)) {
            XCTAssertEqual($0 as? GameConfigError, .invalidPressStart(10))
        }
        XCTAssertThrowsError(try NassauPresses.manualPress(startHole: 5, segment: .front, stakeCents: -1))
    }

    func testSettleOffIgnoresPressesManualUsesConfigAutoAdds() throws {
        let manual = try NassauPresses.manualPress(startHole: 4, segment: .front, stakeCents: 500)
        let config = try cfg(presses: [manual])
        let off = try NassauPresses.settle(config: config, scores: twoDown, mode: .off)
        let man = try NassauPresses.settle(config: config, scores: twoDown, mode: .manual)
        let auto = try NassauPresses.settle(config: config, scores: twoDown, mode: .auto(downBy: 2))
        XCTAssertEqual(off.presses.count, 0)
        XCTAssertEqual(man.presses.count, 1)
        XCTAssertEqual(auto.presses.count, 3)
    }

    func testPressesNetToZero() throws {
        let a = GT.all(3).merging(GT.card([5, 5, 5, 5], from: 10)) { $1 }
        let b = GT.all(4)
        let config = try NassauConfig(sideA: ["a", "c"], sideB: ["b", "d"], stakeCents: 500)
        let r = try NassauPresses.settle(config: config, scores: ["a": a, "b": b, "c": b, "d": b], mode: .auto(downBy: 2))
        XCTAssertEqual(r.netCents.values.reduce(0, +), 0)
        XCTAssertFalse(r.presses.isEmpty)
    }

    func testAutoDoesNotDuplicateExistingPress() throws {
        let existing = try NassauPresses.manualPress(startHole: 3, segment: .front, stakeCents: 500)
        let r = try NassauPresses.settle(config: try cfg(presses: [existing]), scores: twoDown, mode: .auto(downBy: 2))
        XCTAssertEqual(r.presses.filter { $0.segment == .front && $0.startHole == 3 }.count, 1)
    }

    func testPressModeCodableRoundTrip() throws {
        for mode in [NassauPressMode.off, .manual, .auto(downBy: 2)] {
            let data = try JSONEncoder().encode(mode)
            XCTAssertEqual(try JSONDecoder().decode(NassauPressMode.self, from: data), mode)
        }
    }
}
