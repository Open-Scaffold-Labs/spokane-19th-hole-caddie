import XCTest
@testable import SpokaneGolfCore

final class LiveRoundTests: XCTestCase {
    private func round(players extra: [String] = ["Mike"], games: [GameSetup] = []) -> LiveRound {
        var r = LiveRound(id: "r1", course: .downriver, golferName: "Dale", handicap: 12, startedAt: Date(timeIntervalSince1970: 1_800_000_000), games: games)
        for name in extra { r.addPlayer(name: name) }
        return r
    }

    func testGolferIsAlwaysFirstAndCannotBeRemoved() {
        var r = round()
        XCTAssertEqual(r.golfer.id, LiveRound.golferID)
        r.removePlayer(id: LiveRound.golferID)
        XCTAssertEqual(r.players.count, 2)
        let mike = r.players[1]
        r.removePlayer(id: mike.id)
        XCTAssertEqual(r.players.count, 1)
    }

    func testPlayerCapAndBlankNames() {
        var r = round(players: ["A", "B", "C", "D"])
        XCTAssertEqual(r.players.count, LiveRound.maxPlayers)
        XCTAssertNil(r.addPlayer(name: "Extra"))
        var small = round(players: [])
        XCTAssertNil(small.addPlayer(name: "   "))
    }

    func testScoreValidationRejectsInsteadOfClamping() throws {
        var r = round()
        try r.setScore(player: "me", hole: 1, strokes: 5)
        XCTAssertThrowsError(try r.setScore(player: "me", hole: 19, strokes: 4))
        XCTAssertThrowsError(try r.setScore(player: "me", hole: 1, strokes: 16))
        XCTAssertThrowsError(try r.setScore(player: "me", hole: 1, strokes: 0))
        XCTAssertThrowsError(try r.setScore(player: "ghost", hole: 1, strokes: 4))
        XCTAssertEqual(r.score(player: "me", hole: 1), 5)
    }

    func testSyncGolferScoresReplacesFromJournal() throws {
        var r = round()
        try r.setScore(player: "me", hole: 1, strokes: 5)
        try r.setScore(player: "me", hole: 2, strokes: 4)
        r.syncGolferScores([1: 5])
        XCTAssertNil(r.score(player: "me", hole: 2), "an undone voice score leaves the card")
        r.syncGolferScores([:])
        XCTAssertNil(r.scores["me"])
        r.syncGolferScores([30: 4, 3: 99, 4: 4])
        XCTAssertEqual(r.scores["me"], [4: 4])
    }

    func testCurrentHoleIsFirstUnscored() throws {
        var r = round()
        XCTAssertEqual(r.currentHole, 1)
        try r.setScore(player: "me", hole: 1, strokes: 4)
        try r.setScore(player: "me", hole: 2, strokes: 4)
        XCTAssertEqual(r.currentHole, 3)
        XCTAssertEqual(r.golferHolesPlayed, 2)
    }

    func testHasAnyScoresIncludesOtherPlayers() throws {
        var r = round()
        XCTAssertFalse(r.hasAnyScores)
        try r.setScore(player: r.players[1].id, hole: 1, strokes: 5)
        XCTAssertTrue(r.hasAnyScores, "a group-only score still counts as round data")
        r.clearScore(player: r.players[1].id, hole: 1)
        XCTAssertFalse(r.hasAnyScores)
    }

    func testRequirementMessages() {
        XCTAssertNil(round().requirementMessage(for: .nassau))
        XCTAssertEqual(round(players: ["A", "B"]).requirementMessage(for: .nassau), "Nassau needs 2 players, or 4 as two teams. You have 3.")
        XCTAssertNotNil(round(players: ["A", "B"]).requirementMessage(for: .matchPlay))
        XCTAssertNotNil(round().requirementMessage(for: .bestBall))
        XCTAssertNotNil(round().requirementMessage(for: .wolf))
        XCTAssertNil(round(players: ["A", "B", "C"]).requirementMessage(for: .wolf))
        XCTAssertNotNil(round(players: []).requirementMessage(for: .skins))
        XCTAssertNil(round().requirementMessage(for: .skins))
    }

    func testMatchPlayAndNassauSettleIntoTheTab() throws {
        var r = round(games: [GameSetup(kind: .matchPlay, stakeCents: 500), GameSetup(kind: .skins, stakeCents: 200)])
        let mike = r.players[1].id
        for hole in 1...18 {
            try r.setScore(player: "me", hole: hole, strokes: 4)
            try r.setScore(player: mike, hole: hole, strokes: hole <= 10 ? 5 : 4)
        }
        let net = r.combinedNetCents
        XCTAssertEqual(net.values.reduce(0, +), 0)
        XCTAssertGreaterThan(net["me"] ?? 0, 0)
        let transfers = r.settleTheTab()
        XCTAssertEqual(transfers.count, 1)
        XCTAssertEqual(transfers.first?.to, "me")
        XCTAssertEqual(transfers.first?.cents, net["me"])
        XCTAssertTrue(r.settleTheTabLines().first?.contains("Mike pays Dale") == true, r.settleTheTabLines().joined())
    }

    func testIncompleteGameReportsMessageNotCrash() {
        let r = round(games: [GameSetup(kind: .wolf), GameSetup(kind: .bestBall)])
        for outcome in r.outcomes {
            XCTAssertNil(outcome.summary)
            XCTAssertNotNil(outcome.message)
        }
        XCTAssertTrue(r.combinedNetCents.isEmpty)
        XCTAssertTrue(r.settleTheTab().isEmpty)
    }

    func testStablefordUsesPublishedPars() throws {
        var r = round(games: [GameSetup(kind: .stableford)])
        try r.setScore(player: "me", hole: 1, strokes: 4)
        try r.setScore(player: r.players[1].id, hole: 1, strokes: 6)
        XCTAssertEqual(r.pars[1], 5)
        let summary = try XCTUnwrap(r.outcomes.first?.summary)
        XCTAssertEqual(summary.rows.first?.playerID, "me")
        XCTAssertEqual(summary.rows.first?.primaryText, "3 pts")
    }

    func testLeaderboardIsGrossAndRanked() throws {
        var r = round()
        try r.setScore(player: "me", hole: 1, strokes: 5)
        try r.setScore(player: r.players[1].id, hole: 1, strokes: 4)
        let entries = r.leaderboard()
        XCTAssertEqual(entries.map(\.name), ["Mike", "Dale"])
        XCTAssertEqual(entries.first?.rank, 1)
    }

    func testStakeIsClampedAndSetGameToggles() {
        var r = round()
        r.setGame(GameSetup(kind: .skins, stakeCents: 99_999_999), on: true)
        XCTAssertEqual(r.games.first?.stakeCents, StakeRules.maxCents)
        r.setStake(-5, for: .skins)
        XCTAssertEqual(r.games.first?.stakeCents, 0)
        XCTAssertTrue(r.isGameOn(.skins))
        r.setGame(GameSetup(kind: .skins), on: false)
        XCTAssertFalse(r.isGameOn(.skins))
    }

    func testRoundTripThroughJSON() throws {
        var r = round(games: [GameSetup(kind: .wolf, stakeCents: 100), GameSetup(kind: .nassau, pressMode: .auto(downBy: 2))])
        r.outingCode = OutingCode("SPK4F7")
        r.wolfDecisions[1] = .loneWolf
        r.wolfDecisions[2] = .partner(r.players[1].id)
        try r.setScore(player: "me", hole: 1, strokes: 4)
        let data = try JSONEncoder().encode(r)
        let decoded = try JSONDecoder().decode(LiveRound.self, from: data)
        XCTAssertEqual(decoded, r)
    }

    func testRemovingAPlayerClearsTheirScoresAndWolfPartnerPicks() throws {
        var r = round(players: ["A", "B", "C"])
        let b = r.players[2].id
        try r.setScore(player: b, hole: 1, strokes: 4)
        r.wolfDecisions[1] = .partner(b)
        r.wolfDecisions[2] = .loneWolf
        r.removePlayer(id: b)
        XCTAssertNil(r.scores[b])
        XCTAssertNil(r.wolfDecisions[1])
        XCTAssertNotNil(r.wolfDecisions[2])
    }

    func testSummaryAndHistoryLine() throws {
        var r = round()
        for hole in 1...3 { try r.setScore(player: "me", hole: hole, strokes: 5) }
        let summary = r.summary(endedAt: Date(timeIntervalSince1970: 1_800_003_600))
        XCTAssertEqual(summary.holesPlayed, 3)
        XCTAssertEqual(summary.totalStrokes, 15)
        // Downriver holes 1 to 3 are par 5, 3, 4: 15 strokes is +3.
        XCTAssertEqual(summary.toPar, 3)
        XCTAssertEqual(summary.toParText, "+3")
        XCTAssertEqual(summary.line, "Downriver · 3 holes · 15 strokes · +3")
    }

    func testOnlyAllowlistedCoursesCanStartARound() {
        XCTAssertEqual(SpokaneCourse.allCases.count, 4)
        XCTAssertThrowsError(try SpokaneCourseAllowlist.validateCourseID("pebble-beach", for: .round))
    }

    func testNassauPressModesChangeTheTab() throws {
        var r = round(games: [GameSetup(kind: .nassau, stakeCents: 500, pressMode: .off)])
        let mike = r.players[1].id
        // Dale loses holes 1 to 3 then wins the rest of the front: down 3, then back to level and ahead.
        for hole in 1...9 {
            try r.setScore(player: "me", hole: hole, strokes: hole <= 3 ? 6 : 4)
            try r.setScore(player: mike, hole: hole, strokes: 5)
        }
        let off = r.combinedNetCents
        r.setGame(GameSetup(kind: .nassau, stakeCents: 500, pressMode: .auto(downBy: 2)), on: true)
        let auto = r.combinedNetCents
        XCTAssertEqual(off.values.reduce(0, +), 0)
        XCTAssertEqual(auto.values.reduce(0, +), 0)
        XCTAssertNotEqual(off, auto, "auto presses add bets")
        XCTAssertTrue(r.addManualPress(startHole: 4, segment: .front))
        XCTAssertEqual(r.manualPresses.count, 1)
        r.setGame(GameSetup(kind: .nassau, stakeCents: 500, pressMode: .manual), on: true)
        let manual = r.combinedNetCents
        XCTAssertNotEqual(manual, off)
        r.setGame(GameSetup(kind: .nassau, stakeCents: 500, pressMode: .off), on: true)
        XCTAssertEqual(r.combinedNetCents, off, "off ignores called presses")
        r.removeLastManualPress()
        XCTAssertTrue(r.manualPresses.isEmpty)
        XCTAssertFalse(r.addManualPress(startHole: 12, segment: .front), "press start must be inside its segment")
    }
}
