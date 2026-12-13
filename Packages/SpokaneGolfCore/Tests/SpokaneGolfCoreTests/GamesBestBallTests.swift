import XCTest
@testable import SpokaneGolfCore

final class GamesBestBallTests: XCTestCase {
    private func cfg() throws -> BestBallConfig { try BestBallConfig(teamA: ["a1", "a2"], teamB: ["b1", "b2"], stakeCents: 500) }

    private func scores(a1: [Int: Int], a2: [Int: Int], b1: [Int: Int], b2: [Int: Int]) -> [String: [Int: Int]] {
        ["a1": a1, "a2": a2, "b1": b1, "b2": b2]
    }

    func testInvalidConfigs() {
        XCTAssertThrowsError(try BestBallConfig(teamA: ["a"], teamB: ["b1", "b2"], stakeCents: 100))
        XCTAssertThrowsError(try BestBallConfig(teamA: ["a", "a"], teamB: ["b1", "b2"], stakeCents: 100))
        XCTAssertThrowsError(try BestBallConfig(teamA: ["a", "b"], teamB: ["b", "c"], stakeCents: 100))
        XCTAssertThrowsError(try BestBallConfig(teamA: ["a", "b"], teamB: ["c", "d"], stakeCents: 100_001))
    }

    func testBestBallPerHoleAndStrokes() throws {
        let s = scores(a1: GT.card([5, 4]), a2: GT.card([4, 6]), b1: GT.card([5, 5]), b2: GT.card([6, 5]))
        let r = BestBallEngine.evaluate(try cfg(), scores: s)
        XCTAssertEqual(r.holes.map(\.teamA), [4, 4])
        XCTAssertEqual(r.holes.map(\.teamB), [5, 5])
        XCTAssertEqual(r.holesWonA, 2)
        XCTAssertEqual(r.frontStrokesA, 8)
        XCTAssertEqual(r.backStrokesA, 0)
        XCTAssertEqual(r.statusText, "2 up thru 2")
        XCTAssertFalse(r.isSettled)
        XCTAssertEqual(r.netCents.values.reduce(0, +), 0)
        XCTAssertEqual(r.netCents["a1"], 0)
    }

    func testMissingScoreMeansHoleNotCounted() throws {
        var s = scores(a1: GT.all(4), a2: GT.all(5), b1: GT.all(5), b2: GT.all(5))
        s["b2"]?[5] = nil
        let r = BestBallEngine.evaluate(try cfg(), scores: s)
        XCTAssertEqual(r.holesPlayed, 17)
        XCTAssertFalse(r.holes.contains { $0.hole == 5 })
    }

    func testClosedOutSettles() throws {
        let s = scores(a1: GT.all(4, holes: 1...12), a2: GT.all(6, holes: 1...12), b1: GT.all(5, holes: 1...12), b2: GT.all(5, holes: 1...12))
        let r = BestBallEngine.evaluate(try cfg(), scores: s)
        XCTAssertTrue(r.isClosedOut)
        XCTAssertEqual(r.statusText, "12&6")
        XCTAssertEqual(r.netCents["a1"], 500)
        XCTAssertEqual(r.netCents["a2"], 500)
        XCTAssertEqual(r.netCents["b1"], -500)
        XCTAssertEqual(r.netCents["b2"], -500)
    }

    func testHalvedMatchNoMoney() throws {
        let s = scores(a1: GT.all(4), a2: GT.all(5), b1: GT.all(4), b2: GT.all(5))
        let r = BestBallEngine.evaluate(try cfg(), scores: s)
        XCTAssertTrue(r.isComplete)
        XCTAssertEqual(r.statusText, "Halved")
        XCTAssertEqual(r.outcome, .halved)
        XCTAssertTrue(r.netCents.values.allSatisfy { $0 == 0 })
    }

    func testFrontBackTotals() throws {
        let s = scores(a1: GT.all(4), a2: GT.all(6), b1: GT.all(5), b2: GT.all(5))
        let r = BestBallEngine.evaluate(try cfg(), scores: s)
        XCTAssertEqual(r.frontStrokesA, 36)
        XCTAssertEqual(r.backStrokesA, 36)
        XCTAssertEqual(r.totalStrokesA, 72)
        XCTAssertEqual(r.totalStrokesB, 90)
        XCTAssertEqual(r.outcome, .sideA)
    }

    func testCodableRoundTrip() throws {
        let c = try cfg()
        XCTAssertEqual(try JSONDecoder().decode(BestBallConfig.self, from: JSONEncoder().encode(c)), c)
        let r = BestBallEngine.evaluate(c, scores: scores(a1: GT.all(4), a2: GT.all(5), b1: GT.all(5), b2: GT.all(5)))
        XCTAssertEqual(try JSONDecoder().decode(BestBallResult.self, from: JSONEncoder().encode(r)), r)
    }
}
