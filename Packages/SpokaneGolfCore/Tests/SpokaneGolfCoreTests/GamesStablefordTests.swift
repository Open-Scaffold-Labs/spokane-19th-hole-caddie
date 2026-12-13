import XCTest
@testable import SpokaneGolfCore

final class GamesStablefordTests: XCTestCase {
    func testPointsTable() {
        let expected = [(7, 0), (6, 0), (5, 1), (4, 2), (3, 3), (2, 4), (1, 5)]
        for (strokes, pts) in expected { XCTAssertEqual(StablefordScoring.points(strokes: strokes, par: 4), pts, "strokes \(strokes)") }
        XCTAssertEqual(StablefordScoring.points(strokes: 2, par: 5), 5) // albatross
    }

    func testConfigValidation() {
        XCTAssertThrowsError(try StablefordConfig(playerIDs: ["a"], stakeCents: 100))
        XCTAssertThrowsError(try StablefordConfig(playerIDs: ["a", "a"], stakeCents: 100))
        XCTAssertThrowsError(try StablefordConfig(playerIDs: (1...9).map(String.init), stakeCents: 100))
        XCTAssertThrowsError(try StablefordConfig(playerIDs: ["a", "b"], stakeCents: 100_001))
        XCTAssertNoThrow(try StablefordConfig(playerIDs: (1...8).map(String.init), stakeCents: 100))
    }

    func testTotalsAndLeaderNotFinal() throws {
        let c = try StablefordConfig(playerIDs: ["a", "b"], stakeCents: 500)
        let r = StablefordEngine.evaluate(c, scores: ["a": GT.card([3, 4, 5]), "b": GT.card([4, 4, 6])], pars: GT.pars)
        XCTAssertEqual(r.totalPoints["a"], 3 + 2 + 1)
        XCTAssertEqual(r.totalPoints["b"], 2 + 2 + 0)
        XCTAssertEqual(r.leaders, ["a"])
        XCTAssertFalse(r.isFinal)
        XCTAssertEqual(r.netCents.values.reduce(0, +), 0)
        XCTAssertEqual(r.netCents["a"], 0)
    }

    func testMissingParIsSkippedNotGuessed() throws {
        let c = try StablefordConfig(playerIDs: ["a", "b"], stakeCents: 500)
        var pars = GT.pars
        pars[2] = nil
        let r = StablefordEngine.evaluate(c, scores: ["a": GT.card([4, 3]), "b": GT.card([4, 3])], pars: pars)
        XCTAssertEqual(r.holesSkippedNoPar, [2])
        XCTAssertEqual(r.holesCounted, [1])
        XCTAssertEqual(r.totalPoints["a"], 2)
    }

    func testFinalSettlementSingleLeader() throws {
        let c = try StablefordConfig(playerIDs: ["a", "b", "c"], stakeCents: 500)
        let r = StablefordEngine.evaluate(c, scores: ["a": GT.all(4), "b": GT.all(5), "c": GT.all(6)], pars: GT.pars)
        XCTAssertTrue(r.isFinal)
        XCTAssertEqual(r.netCents, ["a": 1000, "b": -500, "c": -500])
    }

    func testTiedLeadersSplitWithRemainderToEarliest() throws {
        let c = try StablefordConfig(playerIDs: ["a", "b", "c", "d"], stakeCents: 333)
        // a,b tie; c,d lose. Pot 666 -> 333 each, no remainder.
        let even = StablefordEngine.evaluate(c, scores: ["a": GT.all(4), "b": GT.all(4), "c": GT.all(6), "d": GT.all(6)], pars: GT.pars)
        XCTAssertEqual(even.netCents, ["a": 333, "b": 333, "c": -333, "d": -333])
        // 3 leaders tie and 1 loser pays 100: 34/33/33.
        let c2 = try StablefordConfig(playerIDs: ["a", "b", "c", "d"], stakeCents: 100)
        let r = StablefordEngine.evaluate(c2, scores: ["a": GT.all(4), "b": GT.all(4), "c": GT.all(4), "d": GT.all(6)], pars: GT.pars)
        XCTAssertEqual(r.netCents, ["a": 34, "b": 33, "c": 33, "d": -100])
        XCTAssertEqual(r.netCents.values.reduce(0, +), 0)
    }

    func testRemainderUsesPlayerOrderNotLeaderOrder() throws {
        let c = try StablefordConfig(playerIDs: ["z", "y", "x", "w"], stakeCents: 100)
        let r = StablefordEngine.evaluate(c, scores: ["z": GT.all(6), "y": GT.all(4), "x": GT.all(4), "w": GT.all(4)], pars: GT.pars)
        XCTAssertEqual(r.leaders, ["y", "x", "w"])
        XCTAssertEqual(r.netCents["y"], 34)
        XCTAssertEqual(r.netCents["x"], 33)
    }

    func testAllTiedPaysNothing() throws {
        let c = try StablefordConfig(playerIDs: ["a", "b"], stakeCents: 500)
        let r = StablefordEngine.evaluate(c, scores: ["a": GT.all(4), "b": GT.all(4)], pars: GT.pars)
        XCTAssertEqual(r.leaders, ["a", "b"])
        XCTAssertEqual(r.netCents, ["a": 0, "b": 0])
    }

    func testTreatAsFinalWithPartialCard() throws {
        let c = try StablefordConfig(playerIDs: ["a", "b"], stakeCents: 500)
        let s = ["a": GT.card([3]), "b": GT.card([5])]
        let r = StablefordEngine.evaluate(c, scores: s, pars: GT.pars, treatAsFinal: true)
        XCTAssertTrue(r.isFinal)
        XCTAssertEqual(r.netCents, ["a": 500, "b": -500])
    }

    func testMissingParBlocksAutoFinal() throws {
        let c = try StablefordConfig(playerIDs: ["a", "b"], stakeCents: 500)
        var pars = GT.pars
        pars[7] = nil
        let r = StablefordEngine.evaluate(c, scores: ["a": GT.all(4), "b": GT.all(5)], pars: pars)
        XCTAssertFalse(r.isFinal)
        XCTAssertEqual(r.holesSkippedNoPar, [7])
    }

    func testCodableRoundTrip() throws {
        let c = try StablefordConfig(playerIDs: ["a", "b"], stakeCents: 500)
        XCTAssertEqual(try JSONDecoder().decode(StablefordConfig.self, from: JSONEncoder().encode(c)), c)
        let r = StablefordEngine.evaluate(c, scores: ["a": GT.all(4), "b": GT.all(5)], pars: GT.pars)
        XCTAssertEqual(try JSONDecoder().decode(StablefordResult.self, from: JSONEncoder().encode(r)), r)
    }
}
