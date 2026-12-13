import XCTest
@testable import SpokaneGolfCore

final class GamesMatchPlayTests: XCTestCase {
    private func cfg() throws -> MatchPlayConfig { try MatchPlayConfig(playerA: "a", playerB: "b", stakeCents: 1000) }

    func testInvalidConfigs() {
        XCTAssertThrowsError(try MatchPlayConfig(playerA: "a", playerB: "a", stakeCents: 100))
        XCTAssertThrowsError(try MatchPlayConfig(playerA: "a", playerB: "b", stakeCents: -1))
        XCTAssertThrowsError(try MatchPlayConfig(playerA: "a", playerB: "b", stakeCents: 100_001))
    }

    func testNotStarted() throws {
        let r = MatchPlayEngine.evaluate(try cfg(), scores: [:])
        XCTAssertEqual(r.statusText, "Not started")
        XCTAssertEqual(r.holesRemaining, 18)
        XCTAssertNil(r.winner)
    }

    func testTwoUpThruSeven() throws {
        let a = GT.card([3, 3, 4, 4, 4, 4, 4]), b = GT.card([4, 4, 4, 4, 4, 4, 4])
        let r = MatchPlayEngine.evaluate(try cfg(), scores: ["a": a, "b": b])
        XCTAssertEqual(r.holesUp, 2)
        XCTAssertEqual(r.statusText, "2 up thru 7")
        XCTAssertEqual(r.holesPlayed, 7)
        XCTAssertEqual(r.holesRemaining, 11)
        XCTAssertEqual(r.netCents.values.reduce(0, +), 0)
        XCTAssertEqual(r.netCents["a"], 0)
    }

    func testAllSquare() throws {
        let r = MatchPlayEngine.evaluate(try cfg(), scores: ["a": GT.card([4, 3, 4, 4, 4]), "b": GT.card([4, 4, 4, 3, 4])])
        XCTAssertEqual(r.statusText, "All square thru 5")
    }

    func testClosedOutThreeAndTwo() throws {
        // A wins holes 1-3 and 14-16 style: simply win 10 of first 16 holes outright.
        var a = GT.all(4, holes: 1...16), b = GT.all(4, holes: 1...16)
        for h in 1...3 { a[h] = 3 }
        for h in 4...16 { a[h] = 4; b[h] = 4 }
        // lead 3 after 16 holes, 2 remaining -> 3&2
        let r = MatchPlayEngine.evaluate(try cfg(), scores: ["a": a, "b": b])
        XCTAssertTrue(r.isClosedOut)
        XCTAssertEqual(r.statusText, "3&2")
        XCTAssertEqual(r.winner, "a")
        XCTAssertEqual(r.netCents["a"], 1000)
        XCTAssertEqual(r.netCents["b"], -1000)
    }

    func testDormie() throws {
        var a = GT.all(4, holes: 1...16), b = GT.all(4, holes: 1...16)
        a[1] = 3; a[2] = 3
        let r = MatchPlayEngine.evaluate(try cfg(), scores: ["a": a, "b": b])
        XCTAssertTrue(r.isDormie)
        XCTAssertFalse(r.isClosedOut)
        XCTAssertNil(r.winner)
        XCTAssertEqual(r.netCents["a"], 0)
    }

    func testFinalOneUpAndHalved() throws {
        var a = GT.all(4), b = GT.all(4)
        a[18] = 3
        let r = MatchPlayEngine.evaluate(try cfg(), scores: ["a": a, "b": b])
        XCTAssertEqual(r.statusText, "1 up")
        XCTAssertEqual(r.winner, "a")
        XCTAssertTrue(r.isComplete)
        let h = MatchPlayEngine.evaluate(try cfg(), scores: ["a": GT.all(4), "b": GT.all(4)])
        XCTAssertEqual(h.statusText, "Halved")
        XCTAssertNil(h.winner)
        XCTAssertEqual(h.netCents.values.reduce(0, +), 0)
    }

    func testBWinsAndMissingScoresSkipped() throws {
        var a = GT.all(5), b = GT.all(4)
        a[3] = nil // hole 3 not counted
        let r = MatchPlayEngine.evaluate(try cfg(), scores: ["a": a, "b": b])
        XCTAssertEqual(r.holesPlayed, 17)
        XCTAssertEqual(r.holesUp, -17)
        XCTAssertEqual(r.winner, "b")
        XCTAssertEqual(r.netCents["b"], 1000)
    }

    func testCodableRoundTrip() throws {
        let c = try cfg()
        XCTAssertEqual(try JSONDecoder().decode(MatchPlayConfig.self, from: JSONEncoder().encode(c)), c)
        let r = MatchPlayEngine.evaluate(c, scores: ["a": GT.all(4), "b": GT.all(5)])
        XCTAssertEqual(try JSONDecoder().decode(MatchPlayResult.self, from: JSONEncoder().encode(r)), r)
        let bad = #"{"playerA":"a","playerB":"a","stakeCents":1}"#.data(using: .utf8)!
        XCTAssertThrowsError(try JSONDecoder().decode(MatchPlayConfig.self, from: bad))
    }
}
