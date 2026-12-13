import XCTest
@testable import SpokaneGolfCore

final class SkinsTests: XCTestCase {
    private func holes(_ strokes: [Int]) -> [Int: Int] {
        var result: [Int: Int] = [:]
        for (i, s) in strokes.enumerated() { result[i + 1] = s }
        return result
    }

    private func config() throws -> SkinsConfig {
        try SkinsConfig(playerIDs: ["p", "q", "r"], stakeCents: 100)
    }

    func testOutrightWinPaysEachOpponent() throws {
        let scores = ["p": holes([4]), "q": holes([5]), "r": holes([5])]
        let result = GameEngine.settleSkins(try config(), scores: scores)
        XCTAssertEqual(result.holes.count, 1)
        XCTAssertEqual(result.holes[0].winnerID, "p")
        XCTAssertEqual(result.netCents, ["p": 200, "q": -100, "r": -100])
        XCTAssertEqual(result.unresolvedCarrySkins, 0)
    }

    func testCarryoversAcrossHalvedHoles() throws {
        let scores = ["p": holes([4, 4, 3, 5]), "q": holes([5, 4, 3, 4]), "r": holes([5, 4, 4, 5])]
        let result = GameEngine.settleSkins(try config(), scores: scores)
        XCTAssertEqual(result.holes.map(\.winnerID), ["p", nil, nil, "q"])
        XCTAssertEqual(result.holes.map(\.skins), [1, 1, 2, 3])
        XCTAssertEqual(result.holes[3].valueCentsPerOpponent, 300)
        XCTAssertEqual(result.netCents, ["p": -100, "q": 500, "r": -400])
        XCTAssertEqual(result.netCents.values.reduce(0, +), 0)
        XCTAssertEqual(result.unresolvedCarrySkins, 0)
    }

    func testFinalUnresolvedCarryIsReportedAndPaysNothing() throws {
        let scores = ["p": holes([4, 4]), "q": holes([5, 4]), "r": holes([5, 4])]
        let result = GameEngine.settleSkins(try config(), scores: scores)
        XCTAssertEqual(result.holes.map(\.winnerID), ["p", nil])
        XCTAssertEqual(result.unresolvedCarrySkins, 1)
        XCTAssertEqual(result.unresolvedCarryCents, 200)
        XCTAssertEqual(result.netCents, ["p": 200, "q": -100, "r": -100])
        XCTAssertEqual(result.netCents.values.reduce(0, +), 0)
    }

    func testCarryAtEighteenIsUnresolved() throws {
        let tie = Array(repeating: 4, count: 18)
        let scores = ["p": holes(tie), "q": holes(tie), "r": holes(tie)]
        let result = GameEngine.settleSkins(try config(), scores: scores)
        XCTAssertEqual(result.holes.count, 18)
        XCTAssertEqual(result.unresolvedCarrySkins, 18)
        XCTAssertEqual(result.unresolvedCarryCents, 18 * 100 * 2)
        XCTAssertEqual(result.netCents.values.reduce(0, +), 0)
    }

    func testStopsAtFirstHoleMissingAScore() throws {
        let scores = ["p": holes([4, 4, 3]), "q": holes([5, 4]), "r": holes([5, 4, 4])]
        let result = GameEngine.settleSkins(try config(), scores: scores)
        XCTAssertEqual(result.holes.count, 2)
    }

    func testTwoPlayerSkinsSumToZero() throws {
        let cfg = try SkinsConfig(playerIDs: ["p", "q"], stakeCents: 250)
        let result = GameEngine.settleSkins(cfg, scores: ["p": holes([4, 5, 3]), "q": holes([5, 5, 4])])
        XCTAssertEqual(result.netCents, ["p": 750, "q": -750])  // hole 1 = 250, hole 3 carries hole 2 = 500
    }

    func testInvalidConfigs() {
        XCTAssertThrowsError(try SkinsConfig(playerIDs: ["p"], stakeCents: 100))
        XCTAssertThrowsError(try SkinsConfig(playerIDs: ["p", "p"], stakeCents: 100))
        XCTAssertThrowsError(try SkinsConfig(playerIDs: ["p", "q"], stakeCents: -5))
    }
}
