import XCTest
@testable import SpokaneGolfCore

final class GamesWolfTests: XCTestCase {
    private let ids = ["a", "b", "c", "d"]
    private func cfg() throws -> WolfConfig { try WolfConfig(playerIDs: ids, stakeCentsPerPoint: 100) }
    private func hole1(_ a: Int, _ b: Int, _ c: Int, _ d: Int) -> [String: [Int: Int]] {
        ["a": [1: a], "b": [1: b], "c": [1: c], "d": [1: d]]
    }

    func testConfigValidationAndRotation() throws {
        XCTAssertThrowsError(try WolfConfig(playerIDs: ["a", "b", "c"], stakeCentsPerPoint: 100))
        XCTAssertThrowsError(try WolfConfig(playerIDs: ["a", "b", "c", "d", "e", "f"], stakeCentsPerPoint: 100))
        XCTAssertThrowsError(try WolfConfig(playerIDs: ["a", "b", "c", "a"], stakeCentsPerPoint: 100))
        XCTAssertThrowsError(try WolfConfig(playerIDs: ids, stakeCentsPerPoint: 100_001))
        let c = try cfg()
        XCTAssertEqual([1, 2, 3, 4, 5, 18].map(c.wolf(for:)), ["a", "b", "c", "d", "a", "b"])
        let five = try WolfConfig(playerIDs: ["a", "b", "c", "d", "e"], stakeCentsPerPoint: 1)
        XCTAssertEqual(five.wolf(for: 5), "e")
        XCTAssertEqual(five.wolf(for: 6), "a")
    }

    func testPartnerHoleWin() throws {
        let r = WolfEngine.evaluate(try cfg(), decisions: [1: .partner("b")], scores: hole1(4, 5, 5, 6))
        XCTAssertEqual(r.holes.first?.outcome, .wolfSideWon)
        XCTAssertEqual(r.totalPoints, ["a": 1, "b": 1, "c": 0, "d": 0])
        XCTAssertEqual(r.netCents["a"], 200)
        XCTAssertEqual(r.netCents["c"], -200)
        XCTAssertEqual(r.netCents.values.reduce(0, +), 0)
    }

    func testPartnerHoleLossAndTie() throws {
        let loss = WolfEngine.evaluate(try cfg(), decisions: [1: .partner("b")], scores: hole1(5, 6, 4, 6))
        XCTAssertEqual(loss.totalPoints, ["a": 0, "b": 0, "c": 1, "d": 1])
        let tie = WolfEngine.evaluate(try cfg(), decisions: [1: .partner("b")], scores: hole1(4, 6, 4, 6))
        XCTAssertEqual(tie.holes.first?.outcome, .push)
        XCTAssertTrue(tie.totalPoints.values.allSatisfy { $0 == 0 })
    }

    func testLoneWolfWinAndLose() throws {
        let win = WolfEngine.evaluate(try cfg(), decisions: [1: .loneWolf], scores: hole1(3, 4, 4, 5))
        XCTAssertEqual(win.totalPoints["a"], 3)
        XCTAssertEqual(win.netCents["a"], 900)
        let lose = WolfEngine.evaluate(try cfg(), decisions: [1: .loneWolf], scores: hole1(5, 4, 4, 5))
        XCTAssertEqual(lose.totalPoints, ["a": 0, "b": 1, "c": 1, "d": 1])
        XCTAssertEqual(lose.netCents.values.reduce(0, +), 0)
    }

    func testBlindLoneWolfDoubles() throws {
        let win = WolfEngine.evaluate(try cfg(), decisions: [1: .blindLoneWolf], scores: hole1(3, 4, 4, 5))
        XCTAssertEqual(win.totalPoints["a"], 6)
        let lose = WolfEngine.evaluate(try cfg(), decisions: [1: .blindLoneWolf], scores: hole1(6, 4, 5, 5))
        XCTAssertEqual(lose.totalPoints, ["a": 0, "b": 2, "c": 2, "d": 2])
        let tie = WolfEngine.evaluate(try cfg(), decisions: [1: .blindLoneWolf], scores: hole1(4, 4, 5, 5))
        XCTAssertTrue(tie.totalPoints.values.allSatisfy { $0 == 0 })
    }

    func testInvalidDecisionsReportedAndSkipped() throws {
        let decisions: [Int: WolfHoleDecision] = [1: .partner("a"), 2: .partner("zed"), 25: .loneWolf]
        var s = hole1(4, 5, 5, 5)
        for id in ids { s[id]?[2] = 4 }
        let r = WolfEngine.evaluate(try cfg(), decisions: decisions, scores: s)
        XCTAssertEqual(r.invalidDecisionHoles, [1, 2, 25])
        XCTAssertTrue(r.holes.isEmpty)
        XCTAssertThrowsError(try WolfEngine.validate(.partner("a"), hole: 1, config: try cfg())) {
            XCTAssertEqual($0 as? WolfError, .wolfCannotPartnerSelf("a"))
        }
    }

    func testMissingScoreOrDecisionIsPending() throws {
        var s = hole1(4, 5, 5, 5)
        s["d"] = [:]
        let r = WolfEngine.evaluate(try cfg(), decisions: [1: .loneWolf], scores: s)
        XCTAssertTrue(r.holes.isEmpty)
        XCTAssertEqual(r.pendingHoles.count, 18)
        XCTAssertTrue(r.invalidDecisionHoles.isEmpty)
    }

    func testMultiHoleZeroSumAndFiveInRotation() throws {
        let c = try WolfConfig(playerIDs: ["a", "b", "c", "d", "e"], stakeCentsPerPoint: 250)
        var s: [String: [Int: Int]] = [:]
        for (i, id) in c.playerIDs.enumerated() { s[id] = GT.all(4 + i % 3) }
        var d: [Int: WolfHoleDecision] = [:]
        for h in 1...18 { d[h] = h % 3 == 0 ? .loneWolf : (h % 3 == 1 ? .blindLoneWolf : .partner(c.playerIDs[h % 5 == 0 ? 0 : (h % 5)])) }
        // some partner choices can equal the wolf; those are reported invalid
        let r = WolfEngine.evaluate(c, decisions: d, scores: s)
        XCTAssertEqual(r.netCents.values.reduce(0, +), 0)
        XCTAssertEqual(r.holes.count + r.invalidDecisionHoles.count, 18)
    }

    func testCodableRoundTrip() throws {
        let c = try cfg()
        XCTAssertEqual(try JSONDecoder().decode(WolfConfig.self, from: JSONEncoder().encode(c)), c)
        for d in [WolfHoleDecision.partner("b"), .loneWolf, .blindLoneWolf] {
            XCTAssertEqual(try JSONDecoder().decode(WolfHoleDecision.self, from: JSONEncoder().encode(d)), d)
        }
        let r = WolfEngine.evaluate(c, decisions: [1: .loneWolf], scores: hole1(3, 4, 4, 4))
        XCTAssertEqual(try JSONDecoder().decode(WolfResult.self, from: JSONEncoder().encode(r)), r)
    }
}
