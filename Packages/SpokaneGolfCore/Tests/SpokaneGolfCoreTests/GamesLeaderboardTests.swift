import XCTest
@testable import SpokaneGolfCore

final class GamesLeaderboardTests: XCTestCase {
    func testStablefordRowsRankAndTies() throws {
        let c = try StablefordConfig(playerIDs: ["a", "b", "c"], stakeCents: 100)
        let s = GamesLeaderboard.stableford(c, scores: ["a": GT.card([3, 3]), "b": GT.card([3, 3]), "c": GT.card([5, 5])], pars: GT.pars, names: ["a": "Ann"])
        XCTAssertEqual(s.kind, .stableford)
        XCTAssertEqual(s.rows.map(\.playerID), ["a", "b", "c"])
        XCTAssertEqual(s.rows.first?.primaryText, "6 pts")
        XCTAssertEqual(s.rows.map(\.rank), [1, 1, 3])
        XCTAssertEqual(s.rows.map(\.isTied), [true, true, false])
        XCTAssertFalse(s.isSettled)
        XCTAssertEqual(s.rows.first { $0.playerID == "a" }?.displayName, "Ann")
    }

    func testSkinsSummaryCarryAndNet() throws {
        let c = try SkinsConfig(playerIDs: ["a", "b"], stakeCents: 100)
        // hole 1 tie (carry), hole 2 a wins 2 skins, hole 3 tie -> 1 carry pending
        let s = GamesLeaderboard.skins(c, scores: ["a": GT.card([4, 3, 4]), "b": GT.card([4, 4, 4])])
        XCTAssertEqual(s.headline, "1 skins carrying")
        XCTAssertEqual(s.rows.first?.playerID, "a")
        XCTAssertEqual(s.rows.first?.primaryText, "2 skins")
        XCTAssertEqual(s.netCents, ["a": 200, "b": -200])
        XCTAssertFalse(s.isSettled)
    }

    func testSkinsSettledAfter18() throws {
        let c = try SkinsConfig(playerIDs: ["a", "b"], stakeCents: 100)
        let s = GamesLeaderboard.skins(c, scores: ["a": GT.all(4), "b": GT.all(5)])
        XCTAssertTrue(s.isSettled)
        XCTAssertEqual(s.netCents.values.reduce(0, +), 0)
        XCTAssertEqual(s.rows.last?.primaryText, "0 skins")
    }

    func testMatchPlaySummary() throws {
        let c = try MatchPlayConfig(playerA: "a", playerB: "b", stakeCents: 500)
        let s = GamesLeaderboard.matchPlay(c, scores: ["a": GT.card([3, 4]), "b": GT.card([4, 4])], names: ["a": "Ann", "b": "Bo"])
        XCTAssertEqual(s.headline, "1 up thru 2")
        XCTAssertEqual(s.rows.map(\.primaryText), ["1 up", "1 down"])
        XCTAssertEqual(s.rows.map(\.rank), [1, 2])
        XCTAssertFalse(s.isSettled)
        let sq = GamesLeaderboard.matchPlay(c, scores: ["a": GT.card([4]), "b": GT.card([4])])
        XCTAssertEqual(sq.rows.map(\.isTied), [true, true])
    }

    func testWolfSummary() throws {
        let c = try WolfConfig(playerIDs: ["a", "b", "c", "d"], stakeCentsPerPoint: 100)
        let scores: [String: [Int: Int]] = ["a": [1: 3], "b": [1: 4], "c": [1: 4], "d": [1: 5]]
        let s = GamesLeaderboard.wolf(c, decisions: [1: .loneWolf], scores: scores)
        XCTAssertEqual(s.rows.first?.playerID, "a")
        XCTAssertEqual(s.rows.first?.primaryText, "3 pts")
        XCTAssertEqual(s.netCents["a"], 900)
        XCTAssertFalse(s.isSettled)
    }

    func testBestBallSummaryTeamsRankTogether() throws {
        let c = try BestBallConfig(teamA: ["a1", "a2"], teamB: ["b1", "b2"], stakeCents: 500)
        let s = GamesLeaderboard.bestBall(c, scores: ["a1": GT.card([4]), "a2": GT.card([5]), "b1": GT.card([5]), "b2": GT.card([6])])
        XCTAssertEqual(s.rows.map(\.rank), [1, 1, 3, 3])
        XCTAssertEqual(s.rows.map(\.isTied), [false, false, false, false])
        XCTAssertEqual(s.rows.first?.primaryText, "1 up")
        let even = GamesLeaderboard.bestBall(c, scores: ["a1": GT.card([4]), "a2": GT.card([5]), "b1": GT.card([4]), "b2": GT.card([6])])
        XCTAssertTrue(even.rows.allSatisfy(\.isTied))
    }

    func testNassauSummaryUsesSettleResult() throws {
        let c = try NassauConfig(sideA: ["a"], sideB: ["b"], stakeCents: 500)
        let s = GamesLeaderboard.nassau(c, scores: ["a": GT.all(4), "b": GT.all(5)])
        XCTAssertTrue(s.isSettled)
        XCTAssertEqual(s.netCents, ["a": 1500, "b": -1500])
        XCTAssertEqual(s.rows.first?.primaryText, "18 up", "rows describe the standing; the dollars come once from netCents")
        XCTAssertTrue(s.headline.contains("Front 9: a 9 up"))
        let live = GamesLeaderboard.nassau(c, scores: ["a": GT.card([4]), "b": GT.card([5])])
        XCTAssertFalse(live.isSettled)
        XCTAssertEqual(live.netCents, ["a": 0, "b": 0])
    }

    func testNassauUsesPlayerNamesAndNeverRepeatsTheDollarAmount() throws {
        let c = try NassauConfig(sideA: ["a"], sideB: ["b"], stakeCents: 500)
        let s = GamesLeaderboard.nassau(c, scores: ["a": GT.all(4), "b": GT.all(5)], names: ["a": "Dale", "b": "Mike"])
        XCTAssertTrue(s.headline.contains("Front 9: Dale 9 up"), s.headline)
        XCTAssertTrue(s.headline.contains("All 18: Dale 18 up") || s.headline.contains("Dale 18 up"), s.headline)
        XCTAssertFalse(s.headline.contains(" A ") || s.headline.contains(" B "), "no A/B labels: \(s.headline)")
        XCTAssertEqual(s.rows.map(\.displayName), ["Dale", "Mike"])
        XCTAssertEqual(s.rows.map(\.primaryText), ["18 up", "18 down"])
        XCTAssertFalse(s.rows.contains { $0.primaryText.contains("$") }, "dollars are shown once, from netCents")
        XCTAssertEqual(s.netCents, ["a": 1500, "b": -1500])
    }

    func testNassauTeamsAreNamedTogether() throws {
        let c = try NassauConfig(sideA: ["a1", "a2"], sideB: ["b1", "b2"], stakeCents: 100)
        let scores = ["a1": GT.all(4), "a2": GT.all(5), "b1": GT.all(5), "b2": GT.all(6)]
        let s = GamesLeaderboard.nassau(c, scores: scores, names: ["a1": "Dale", "a2": "Cindy", "b1": "Mike", "b2": "Sue"])
        XCTAssertTrue(s.headline.contains("Dale & Cindy"), s.headline)
        XCTAssertEqual(s.rows.map(\.rank), [1, 1, 3, 3])
        XCTAssertEqual(s.rows.map(\.isTied), [false, false, false, false], "teammates are not tied with each other")
    }

    func testSummaryCodableRoundTrip() throws {
        let c = try MatchPlayConfig(playerA: "a", playerB: "b", stakeCents: 500)
        let s = GamesLeaderboard.matchPlay(c, scores: ["a": GT.all(4), "b": GT.all(5)])
        XCTAssertEqual(try JSONDecoder().decode(LiveGameSummary.self, from: JSONEncoder().encode(s)), s)
    }
}
