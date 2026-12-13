package com.openscaffoldlabs.spokanegolf.core

import com.openscaffoldlabs.spokanegolf.core.api.ApiJson
import com.openscaffoldlabs.spokanegolf.core.api.Envelope
import com.openscaffoldlabs.spokanegolf.core.api.OutingView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Recomputes the leaderboard and settlement from the server fixture and requires an exact match. */
class FixtureParityTest {
    private val view: OutingView = ApiJson.json.decodeFromString(
        Envelope.serializer(OutingView.serializer()),
        TestPaths.repoFile("server/tests/fixtures/outing-view.json").readText(),
    ).data

    private val ids = view.players.map { it.golferId }
    private val scores: Scores = view.scores.groupBy { it.golferId }.mapValues { (_, v) -> v.associate { it.hole to it.strokes } }
    // The server fixture is built from synthetic pars (hole 1: 4, hole 2: 3, hole 3: 5), not Downriver's real card, so
    // the leaderboard can only match with those. The games in it do not depend on par, so settlement is checked with
    // both these pars and the generated catalog pars.
    private val pars: Pars = mapOf(1 to 4, 2 to 3, 3 to 5)
    private val catalogPars: Pars = SpokaneCourses.require(view.outing.courseSlug).pars

    @Test fun fixtureDecodes() {
        assertEquals("downriver", view.outing.courseSlug)
        assertEquals("Gross (stroke index pending)", view.settlement.scoringBasisLabel)
        assertEquals(Scoring.BASIS_LABEL, view.outing.scoringBasisLabel)
        assertEquals(4, view.players.size)
        assertTrue(view.games.size >= 4)
    }

    @Test fun leaderboardMatches() {
        val mine = Leaderboard.gross(view.players.map { Leaderboard.Player(it.golferId, it.name) }, scores, pars)
        assertEquals(view.leaderboard.size, mine.size)
        view.leaderboard.zip(mine).forEach { (expected, got) ->
            assertEquals(expected.rank, got.rank)
            assertEquals(expected.golferId, got.golferId)
            assertEquals(expected.name, got.name)
            assertEquals(expected.thru, got.thru)
            assertEquals(expected.grossStrokes, got.grossStrokes)
            assertEquals(expected.toPar, got.toPar)
            assertEquals(expected.isTied, got.isTied)
        }
    }

    @Test fun settlementMatchesWithTheFixtureParsAndWithTheCatalogPars() {
        assertSettlementMatches(pars)
        assertSettlementMatches(catalogPars)
    }

    @Test fun catalogParsGiveADifferentToParThanTheSyntheticFixture() {
        val players = view.players.map { Leaderboard.Player(it.golferId, it.name) }
        assertTrue(Leaderboard.gross(players, scores, catalogPars) != Leaderboard.gross(players, scores, pars))
    }

    private fun assertSettlementMatches(pars: Pars) {
        val games = Settlement.settleOuting(ids, view.games, scores, pars)
        assertEquals(view.settlement.games.size, games.size)
        view.settlement.games.zip(games).forEach { (expected, got) ->
            assertEquals(expected.gameKind, got.gameKind)
            assertEquals(expected.stakeCents, got.stakeCents)
            assertEquals(expected.status, got.status)
            assertEquals(expected.message, got.message)
            assertEquals(expected.netCents.map { it.golferId to it.netCents }, ids.map { it to got.net.getValue(it) })
        }
        val combined = Settlement.combineNet(ids, games)
        assertEquals(view.settlement.netCents.map { it.golferId to it.netCents }, ids.map { it to combined.getValue(it) })
        assertEquals(
            view.settlement.transfers.map { Triple(it.from, it.to, it.cents) },
            Settlement.tabTransfers(combined).map { Triple(it.from, it.to, it.cents) },
        )
    }

    @Test fun aSecondRoundWithRealMoneyAgreesWithTheServerRules() {
        // Not in the fixture: two golfers, a full card, so Match Play and Nassau actually pay.
        val a = (1..18).associateWith { 4 }
        val b = (1..18).associateWith { if (it <= 9) 5 else 4 }
        val s = mapOf("x" to a, "y" to b)
        val games = Settlement.settleOuting(
            listOf("x", "y"), listOf(GameConfig(GameKind.MATCH_PLAY, 1000), GameConfig(GameKind.NASSAU, 500)), s, pars,
        )
        assertEquals(mapOf("x" to 1000, "y" to -1000), games.first { it.gameKind == GameKind.MATCH_PLAY }.net)
        assertEquals(mapOf("x" to 1000, "y" to -1000), games.first { it.gameKind == GameKind.NASSAU }.net) // front and overall won, back halved
    }
}
