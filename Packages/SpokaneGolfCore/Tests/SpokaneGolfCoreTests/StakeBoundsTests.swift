import XCTest
@testable import SpokaneGolfCore

final class StakeBoundsTests: XCTestCase {
    private func holes(_ strokes: [Int]) -> [Int: Int] {
        Dictionary(uniqueKeysWithValues: strokes.enumerated().map { ($0.offset + 1, $0.element) })
    }

    func testNassauRejectsOutOfRangeStakes() {
        for bad in [-1, Int.min] {
            XCTAssertThrowsError(try NassauConfig(sideA: ["a"], sideB: ["b"], stakeCents: bad)) { XCTAssertEqual($0 as? GameConfigError, .negativeStake) }
        }
        for bad in [100_001, Int.max] {
            XCTAssertThrowsError(try NassauConfig(sideA: ["a"], sideB: ["b"], stakeCents: bad)) { XCTAssertEqual($0 as? GameConfigError, .stakeTooLarge(bad)) }
        }
        XCTAssertThrowsError(try NassauConfig(sideA: ["a"], sideB: ["b"], stakeCents: 100, presses: [try Press(startHole: 1, segment: .front, stakeCents: Int.max)])) {
            XCTAssertEqual($0 as? GameConfigError, .stakeTooLarge(Int.max))
        }
    }

    func testSkinsRejectsOutOfRangeStakesAndTooManyPlayers() {
        XCTAssertThrowsError(try SkinsConfig(playerIDs: ["a", "b"], stakeCents: -1)) { XCTAssertEqual($0 as? GameConfigError, .negativeStake) }
        XCTAssertThrowsError(try SkinsConfig(playerIDs: ["a", "b"], stakeCents: Int.min)) { XCTAssertEqual($0 as? GameConfigError, .negativeStake) }
        XCTAssertThrowsError(try SkinsConfig(playerIDs: ["a", "b"], stakeCents: 100_001)) { XCTAssertEqual($0 as? GameConfigError, .stakeTooLarge(100_001)) }
        XCTAssertThrowsError(try SkinsConfig(playerIDs: ["a", "b"], stakeCents: Int.max)) { XCTAssertEqual($0 as? GameConfigError, .stakeTooLarge(Int.max)) }
        let nine = (1...9).map { "p\($0)" }
        XCTAssertThrowsError(try SkinsConfig(playerIDs: nine, stakeCents: 100)) { XCTAssertEqual($0 as? GameConfigError, .tooManyPlayers) }
    }

    func testDecodingEnforcesBounds() throws {
        let decoder = JSONDecoder()
        let nassau = #"{"sideA":["a"],"sideB":["b"],"stakeCents":STAKE,"presses":[]}"#
        let skins = #"{"playerIDs":["a","b"],"stakeCents":STAKE}"#
        for bad in ["-1", "100001", "9223372036854775807"] {
            XCTAssertThrowsError(try decoder.decode(NassauConfig.self, from: Data(nassau.replacingOccurrences(of: "STAKE", with: bad).utf8)))
            XCTAssertThrowsError(try decoder.decode(SkinsConfig.self, from: Data(skins.replacingOccurrences(of: "STAKE", with: bad).utf8)))
        }
        XCTAssertThrowsError(try decoder.decode(Press.self, from: Data(#"{"startHole":1,"segment":"front","stakeCents":100001}"#.utf8)))
        for ok in ["0", "100000"] {
            XCTAssertNoThrow(try decoder.decode(NassauConfig.self, from: Data(nassau.replacingOccurrences(of: "STAKE", with: ok).utf8)))
            XCTAssertNoThrow(try decoder.decode(SkinsConfig.self, from: Data(skins.replacingOccurrences(of: "STAKE", with: ok).utf8)))
        }
    }

    func testNassauBoundaryStakesSettleZeroSum() throws {
        // Side A wins every hole, so all three segments pay.
        let a = ["a1", "a2"], b = ["b1", "b2"]
        var scores: [String: [Int: Int]] = [:]
        for id in a { scores[id] = holes(Array(repeating: 3, count: 18)) }
        for id in b { scores[id] = holes(Array(repeating: 5, count: 18)) }
        for stake in [0, 100_000] {
            let press = try Press(startHole: 1, segment: .overall, stakeCents: stake)
            let config = try NassauConfig(sideA: a, sideB: b, stakeCents: stake, presses: [press, press])
            let result = GameEngine.settleNassau(config, scores: scores)
            XCTAssertEqual(result.netCents.values.reduce(0, +), 0)
            XCTAssertEqual(result.netCents["a1"], stake * 5)
            XCTAssertEqual(result.netCents["b1"], -stake * 5)
        }
    }

    func testSkinsBoundaryStakesSettleZeroSum() throws {
        let ids = (1...8).map { "p\($0)" }
        for stake in [0, 100_000] {
            let config = try SkinsConfig(playerIDs: ids, stakeCents: stake)
            // p1 wins hole 1 outright; holes 2 to 18 are all tied, so 17 skins stay carried.
            var scores: [String: [Int: Int]] = [:]
            for id in ids { scores[id] = holes([id == "p1" ? 3 : 4] + Array(repeating: 4, count: 17)) }
            let result = GameEngine.settleSkins(config, scores: scores)
            XCTAssertEqual(result.netCents.values.reduce(0, +), 0)
            XCTAssertEqual(result.netCents["p1"], stake * 7)
            XCTAssertEqual(result.unresolvedCarrySkins, 17)
            XCTAssertEqual(result.unresolvedCarryCents, 17 * stake * 7)
        }
    }

    func testSkinsFullCarryAtMaxStakeAndPlayers() throws {
        let ids = (1...8).map { "p\($0)" }
        let config = try SkinsConfig(playerIDs: ids, stakeCents: 100_000)
        var scores: [String: [Int: Int]] = [:]
        for id in ids { scores[id] = holes(Array(repeating: 4, count: 18)) }
        let result = GameEngine.settleSkins(config, scores: scores)
        XCTAssertEqual(result.unresolvedCarryCents, 18 * 100_000 * 7)
        XCTAssertEqual(result.netCents.values.reduce(0, +), 0)
    }
}
