import XCTest
@testable import SpokaneGolfCore

final class NassauTests: XCTestCase {
    private func holes(_ strokes: [Int], from start: Int = 1) -> [Int: Int] {
        var result: [Int: Int] = [:]
        for (i, s) in strokes.enumerated() { result[start + i] = s }
        return result
    }

    private func config(_ a: [String], _ b: [String], presses: [Press] = []) throws -> NassauConfig {
        try NassauConfig(sideA: a, sideB: b, stakeCents: 500, presses: presses)
    }

    private func assertZeroSum(_ result: NassauResult, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(result.netCents.values.reduce(0, +), 0, file: file, line: line)
    }

    func testFrontBackAndOverallWinsSplit() throws {
        let a = holes([4, 4, 4, 4, 4, 4, 4, 4, 4]) .merging(holes(Array(repeating: 5, count: 9), from: 10)) { $1 }
        let b = holes([5, 5, 5, 5, 3, 5, 5, 5, 5]).merging(holes(Array(repeating: 4, count: 9), from: 10)) { $1 }
        let result = GameEngine.settleNassau(try config(["a"], ["b"]), scores: ["a": a, "b": b])
        XCTAssertEqual(result.segments.map(\.outcome), [.sideA, .sideB, .sideB])
        XCTAssertEqual(result.segments[0].holesWonA, 8)
        XCTAssertEqual(result.segments[0].holesWonB, 1)
        XCTAssertTrue(result.segments.allSatisfy(\.isComplete))
        XCTAssertEqual(result.netCents["a"], -500)
        XCTAssertEqual(result.netCents["b"], 500)
        assertZeroSum(result)
    }

    func testHalvedSegmentsPayNothing() throws {
        let card = holes(Array(repeating: 4, count: 18))
        let result = GameEngine.settleNassau(try config(["a"], ["b"]), scores: ["a": card, "b": card])
        XCTAssertEqual(result.segments.map(\.outcome), [.halved, .halved, .halved])
        XCTAssertEqual(result.netCents, ["a": 0, "b": 0])
    }

    func testIncompleteSegmentsAreNotSettled() throws {
        // Front finished, A won; back unscored; overall has 9 holes left so A's 1-up lead is not clinched.
        let a = holes(Array(repeating: 4, count: 9))
        let b = holes([5] + Array(repeating: 4, count: 8))
        let result = GameEngine.settleNassau(try config(["a"], ["b"]), scores: ["a": a, "b": b])
        XCTAssertEqual(result.segments[0].outcome, .sideA)
        XCTAssertTrue(result.segments[0].isSettled)
        XCTAssertEqual(result.segments[1].outcome, .halved)
        XCTAssertFalse(result.segments[1].isComplete)
        XCTAssertEqual(result.segments[1].holesRemaining, 9)
        XCTAssertEqual(result.segments[2].outcome, .sideA)
        XCTAssertFalse(result.segments[2].isSettled)
        XCTAssertEqual(result.segments[2].lead, 1)
        XCTAssertEqual(result.netCents["a"], 500)
        XCTAssertEqual(result.netCents["b"], -500)
        assertZeroSum(result)
    }

    func testLeaderOfUnfinishedSegmentOwesNothing() throws {
        let a = holes([4, 4, 4])
        let b = holes([5, 5, 5])
        let result = GameEngine.settleNassau(try config(["a"], ["b"]), scores: ["a": a, "b": b])
        XCTAssertEqual(result.segments[0].outcome, .sideA)
        XCTAssertEqual(result.segments[0].lead, 3)
        XCTAssertFalse(result.segments[0].isSettled)
        XCTAssertEqual(result.netCents, ["a": 0, "b": 0])
    }

    func testClinchedSegmentSettlesBeforeItFinishes() throws {
        // A is 5 up with 4 to play on the front: clinched. Overall (13 left) is not.
        let a = holes([4, 4, 4, 4, 4])
        let b = holes([5, 5, 5, 5, 5])
        let result = GameEngine.settleNassau(try config(["a"], ["b"]), scores: ["a": a, "b": b])
        XCTAssertTrue(result.segments[0].isClinched)
        XCTAssertFalse(result.segments[0].isComplete)
        XCTAssertTrue(result.segments[0].isSettled)
        XCTAssertFalse(result.segments[2].isSettled)
        XCTAssertEqual(result.netCents["a"], 500)
        assertZeroSum(result)
        // 4 up with 4 to play is not clinched (needs lead > remaining).
        let tight = GameEngine.settleNassau(try config(["a"], ["b"]), scores: ["a": holes([4, 4, 4, 4, 5]), "b": holes([5, 5, 5, 5, 5])])
        XCTAssertEqual(tight.segments[0].lead, 4)
        XCTAssertFalse(tight.segments[0].isClinched)
        XCTAssertEqual(tight.netCents["a"], 0)
    }

    func testHalvedCompleteSegmentIsSettledAndPaysNothing() throws {
        let card = holes(Array(repeating: 4, count: 9))
        let result = GameEngine.settleNassau(try config(["a"], ["b"]), scores: ["a": card, "b": card])
        XCTAssertTrue(result.segments[0].isComplete)
        XCTAssertTrue(result.segments[0].isSettled)
        XCTAssertEqual(result.segments[0].outcome, .halved)
        XCTAssertEqual(result.netCents, ["a": 0, "b": 0])
    }

    func testIncompletePressDoesNotPay() throws {
        let a = holes([4, 4, 4, 4, 4, 4])
        let b = holes([4, 4, 4, 4, 5, 5])
        let press = try Press(startHole: 5, segment: .front, stakeCents: 300)
        let result = GameEngine.settleNassau(try config(["a"], ["b"], presses: [press]), scores: ["a": a, "b": b])
        XCTAssertEqual(result.presses[0].outcome, .sideA)
        XCTAssertFalse(result.presses[0].isSettled)
        XCTAssertEqual(result.netCents, ["a": 0, "b": 0])
        // Clinched press: 3 up with 2 holes left in its span is settled.
        let a2 = holes([4, 4, 4, 4, 4, 4, 4])
        let b2 = holes([4, 4, 4, 4, 5, 5, 5])
        let clinched = GameEngine.settleNassau(try config(["a"], ["b"], presses: [press]), scores: ["a": a2, "b": b2])
        XCTAssertTrue(clinched.presses[0].isClinched)
        XCTAssertEqual(clinched.netCents["a"], 300 + 500) // press plus the front, which is also clinched
        assertZeroSum(clinched)
    }

    func testTwoVersusTwoBestBall() throws {
        let scores: [String: [Int: Int]] = [
            "a1": holes([5, 5, 5, 5, 5, 5, 5, 5, 5]),
            "a2": holes([4, 6, 3, 6, 6, 6, 6, 6, 6]),
            "b1": holes([5, 4, 5, 5, 5, 5, 5, 5, 5]),
            "b2": holes([6, 6, 6, 6, 6, 6, 6, 6, 6]),
        ]
        let result = GameEngine.settleNassau(try config(["a1", "a2"], ["b1", "b2"]), scores: scores)
        XCTAssertEqual(result.segments[0].holesWonA, 2)
        XCTAssertEqual(result.segments[0].holesWonB, 1)
        XCTAssertEqual(result.segments[0].outcome, .sideA)
        XCTAssertEqual(result.netCents["a1"], 500) // front only; overall has 9 holes left
        XCTAssertEqual(result.netCents["a2"], 500) // front only; overall has 9 holes left
        XCTAssertEqual(result.netCents["b1"], -500) // front only; overall has 9 holes left
        XCTAssertEqual(result.netCents["b2"], -500) // front only; overall has 9 holes left
        assertZeroSum(result)
    }

    func testHoleDoesNotCountUntilEveryPlayerHasScored() throws {
        let scores: [String: [Int: Int]] = [
            "a1": holes([4]), "a2": [:], "b1": holes([5]), "b2": holes([5]),
        ]
        let result = GameEngine.settleNassau(try config(["a1", "a2"], ["b1", "b2"]), scores: scores)
        XCTAssertEqual(result.segments[0].holesCounted, 0)
        XCTAssertEqual(result.netCents.values.reduce(0, +), 0)
        XCTAssertEqual(result.netCents["a1"], 0)
    }

    func testPressCountsFromStartHoleAndSumsToZero() throws {
        let a = holes([4, 4, 4, 4, 5, 5, 5, 5, 5])
        let b = holes([5, 5, 5, 5, 4, 4, 4, 4, 4])
        let press = try Press(startHole: 5, segment: .front, stakeCents: 300)
        let result = GameEngine.settleNassau(try config(["a"], ["b"], presses: [press]), scores: ["a": a, "b": b])
        XCTAssertEqual(result.presses.count, 1)
        XCTAssertEqual(result.presses[0].startHole, 5)
        XCTAssertEqual(result.presses[0].holesCounted, 5)
        XCTAssertEqual(result.presses[0].outcome, .sideB)
        XCTAssertTrue(result.presses[0].isComplete)
        // Front: B wins 5 holes to 4 and the front is complete. Overall is 9 holes from done, so it is not settled.
        XCTAssertEqual(result.segments[0].outcome, .sideB)
        XCTAssertFalse(result.segments[2].isSettled)
        XCTAssertEqual(result.netCents["b"], 500 + 300)
        assertZeroSum(result)
    }

    func testInvalidConfigsThrow() {
        XCTAssertThrowsError(try NassauConfig(sideA: [], sideB: ["b"], stakeCents: 100)) { XCTAssertEqual($0 as? GameConfigError, .emptySide) }
        XCTAssertThrowsError(try NassauConfig(sideA: ["a", "c"], sideB: ["b"], stakeCents: 100)) { XCTAssertEqual($0 as? GameConfigError, .unevenSides) }
        XCTAssertThrowsError(try NassauConfig(sideA: ["a", "c", "d"], sideB: ["b", "e", "f"], stakeCents: 100)) { XCTAssertEqual($0 as? GameConfigError, .tooManyPlayersPerSide) }
        XCTAssertThrowsError(try NassauConfig(sideA: ["a"], sideB: ["a"], stakeCents: 100)) { XCTAssertEqual($0 as? GameConfigError, .playerOnBothSides("a")) }
        XCTAssertThrowsError(try NassauConfig(sideA: ["a"], sideB: ["b"], stakeCents: -1)) { XCTAssertEqual($0 as? GameConfigError, .negativeStake) }
        XCTAssertThrowsError(try NassauConfig(sideA: ["a"], sideB: ["b"], stakeCents: 100, presses: [try Press(startHole: 12, segment: .front, stakeCents: 100)])) {
            XCTAssertEqual($0 as? GameConfigError, .invalidPressStart(12))
        }
    }

    func testDuplicatePlayersWithinASideThrowInsteadOfTrapping() {
        XCTAssertThrowsError(try NassauConfig(sideA: ["a", "a"], sideB: ["b", "c"], stakeCents: 100)) {
            XCTAssertEqual($0 as? GameConfigError, .duplicatePlayer("a"))
        }
        XCTAssertThrowsError(try NassauConfig(sideA: ["a", "c"], sideB: ["b", "b"], stakeCents: 100)) {
            XCTAssertEqual($0 as? GameConfigError, .duplicatePlayer("b"))
        }
    }

    func testSegmentHoleRanges() {
        XCTAssertEqual(NassauSegment.front.holes, 1...9)
        XCTAssertEqual(NassauSegment.back.holes, 10...18)
        XCTAssertEqual(NassauSegment.overall.holes, 1...18)
    }

    func testBackNineThruIsLastContiguousHole() throws {
        let a = holes([4, 4, 4], from: 10)
        let b = holes([5, 4, 4], from: 10)
        let back = GameEngine.settleNassau(try config(["a"], ["b"]), scores: ["a": a, "b": b]).segments[1]
        XCTAssertEqual(back.holesCounted, 3)
        XCTAssertEqual(back.thruHole, 12)
        XCTAssertEqual(back.missingHoles, [])
        let front = GameEngine.settleNassau(try config(["a"], ["b"]), scores: ["a": a, "b": b]).segments[0]
        XCTAssertNil(front.thruHole)
    }

    func testOutOfOrderHolesReportGapAndContiguousThru() throws {
        // Holes 10, 12 and 13 scored; hole 11 is missing.
        var a = holes([4], from: 10)
        var b = holes([5], from: 10)
        a.merge(holes([4, 4], from: 12)) { $1 }
        b.merge(holes([4, 4], from: 12)) { $1 }
        let back = GameEngine.settleNassau(try config(["a"], ["b"]), scores: ["a": a, "b": b]).segments[1]
        XCTAssertEqual(back.holesCounted, 3)
        XCTAssertEqual(back.thruHole, 10)
        XCTAssertEqual(back.missingHoles, [11])
        XCTAssertEqual(back.holesRemaining, 6)
    }

    func testFrontNineThruWithLaterOnlyHoles() throws {
        let a = holes([4, 4, 4]).merging(holes([4], from: 6)) { $1 }
        let result = GameEngine.settleNassau(try config(["a"], ["b"]), scores: ["a": a, "b": a]).segments[0]
        XCTAssertEqual(result.thruHole, 3)
        XCTAssertEqual(result.missingHoles, [4, 5])
    }
}
