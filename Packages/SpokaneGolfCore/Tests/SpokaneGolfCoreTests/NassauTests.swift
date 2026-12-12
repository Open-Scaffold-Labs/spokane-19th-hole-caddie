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

    func testFrontOnlyScoredLeavesBackHalvedAndIncomplete() throws {
        let a = holes(Array(repeating: 4, count: 9))
        let b = holes([5] + Array(repeating: 4, count: 8))
        let result = GameEngine.settleNassau(try config(["a"], ["b"]), scores: ["a": a, "b": b])
        XCTAssertEqual(result.segments[0].outcome, .sideA)
        XCTAssertEqual(result.segments[1].outcome, .halved)
        XCTAssertEqual(result.segments[1].holesCounted, 0)
        XCTAssertFalse(result.segments[1].isComplete)
        XCTAssertEqual(result.segments[2].outcome, .sideA)
        XCTAssertEqual(result.netCents["a"], 1000)
        XCTAssertEqual(result.netCents["b"], -1000)
        assertZeroSum(result)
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
        XCTAssertEqual(result.netCents["a1"], 1000)
        XCTAssertEqual(result.netCents["a2"], 1000)
        XCTAssertEqual(result.netCents["b1"], -1000)
        XCTAssertEqual(result.netCents["b2"], -1000)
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
        let press = Press(startHole: 5, segment: .front, stakeCents: 300)
        let result = GameEngine.settleNassau(try config(["a"], ["b"], presses: [press]), scores: ["a": a, "b": b])
        XCTAssertEqual(result.presses.count, 1)
        XCTAssertEqual(result.presses[0].startHole, 5)
        XCTAssertEqual(result.presses[0].holesCounted, 5)
        XCTAssertEqual(result.presses[0].outcome, .sideB)
        // Front halved 4-5 → B wins front (5 holes to 4); overall B; back unscored.
        XCTAssertEqual(result.segments[0].outcome, .sideB)
        XCTAssertEqual(result.netCents["b"], 500 + 500 + 300)
        assertZeroSum(result)
    }

    func testInvalidConfigsThrow() {
        XCTAssertThrowsError(try NassauConfig(sideA: [], sideB: ["b"], stakeCents: 100)) { XCTAssertEqual($0 as? GameConfigError, .emptySide) }
        XCTAssertThrowsError(try NassauConfig(sideA: ["a", "c"], sideB: ["b"], stakeCents: 100)) { XCTAssertEqual($0 as? GameConfigError, .unevenSides) }
        XCTAssertThrowsError(try NassauConfig(sideA: ["a", "c", "d"], sideB: ["b", "e", "f"], stakeCents: 100)) { XCTAssertEqual($0 as? GameConfigError, .tooManyPlayersPerSide) }
        XCTAssertThrowsError(try NassauConfig(sideA: ["a"], sideB: ["a"], stakeCents: 100)) { XCTAssertEqual($0 as? GameConfigError, .playerOnBothSides("a")) }
        XCTAssertThrowsError(try NassauConfig(sideA: ["a"], sideB: ["b"], stakeCents: -1)) { XCTAssertEqual($0 as? GameConfigError, .negativeStake) }
        XCTAssertThrowsError(try NassauConfig(sideA: ["a"], sideB: ["b"], stakeCents: 100, presses: [Press(startHole: 12, segment: .front, stakeCents: 100)])) {
            XCTAssertEqual($0 as? GameConfigError, .invalidPressStart(12))
        }
    }

    func testSegmentHoleRanges() {
        XCTAssertEqual(NassauSegment.front.holes, 1...9)
        XCTAssertEqual(NassauSegment.back.holes, 10...18)
        XCTAssertEqual(NassauSegment.overall.holes, 1...18)
    }
}
