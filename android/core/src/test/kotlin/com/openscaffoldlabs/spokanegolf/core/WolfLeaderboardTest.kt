package com.openscaffoldlabs.spokanegolf.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.util.Random

class WolfLeaderboardTest {
    private val ids = listOf("a", "b", "c", "d")

    private fun scores(vararg perPlayer: Pair<String, Map<Int, Int>>): Scores = mapOf(*perPlayer)

    @Test fun configRules() {
        assertEquals("b", WolfConfig(ids, 100).wolf(2))
        assertEquals("a", WolfConfig(ids, 100).wolf(5))
        assertEquals("c", WolfConfig(ids + "e", 100).wolf(18))
        for (bad in listOf(ids.take(3), ids + listOf("e", "f"), listOf("a", "a", "b", "c"))) {
            try { WolfConfig(bad, 100); fail("expected rejection for $bad") } catch (_: WolfConfigError) { }
        }
        try { WolfConfig(ids, 100_001); fail() } catch (e: WolfConfigError) { assertEquals(StakeRules.TOO_LARGE_MESSAGE, e.message) }
    }

    @Test fun partnerWinGivesEachWolfSideMemberOnePoint() {
        val config = WolfConfig(ids, 100)
        val s = scores("a" to mapOf(1 to 3), "b" to mapOf(1 to 4), "c" to mapOf(1 to 5), "d" to mapOf(1 to 5))
        val r = WolfEngine.evaluate(config, mapOf(1 to WolfDecision.Partner("b")), s)
        assertEquals(WolfHoleOutcome.WOLF_SIDE_WON, r.holes.single().outcome)
        assertEquals(mapOf("a" to 1, "b" to 1, "c" to 0, "d" to 0), r.totalPoints)
        assertEquals(0, r.netCents.values.sum())
        assertEquals(200, r.netCents["a"])
        assertEquals(-200, r.netCents["c"])
    }

    @Test fun loneWolfWinsThreeAndBlindDoubles() {
        val config = WolfConfig(ids, 50)
        val s = scores("a" to mapOf(1 to 3, 5 to 3), "b" to mapOf(1 to 4, 5 to 4), "c" to mapOf(1 to 4, 5 to 4), "d" to mapOf(1 to 4, 5 to 4))
        val lone = WolfEngine.evaluate(config, mapOf(1 to WolfDecision.LoneWolf), s)
        assertEquals(3, lone.totalPoints["a"])
        val blind = WolfEngine.evaluate(config, mapOf(1 to WolfDecision.BlindLoneWolf), s)
        assertEquals(6, blind.totalPoints["a"])
        assertEquals(6 * 3 * 50, blind.netCents["a"])
    }

    @Test fun loneWolfLosingGivesTheOthersOneEach() {
        val config = WolfConfig(ids, 100)
        val s = scores("a" to mapOf(1 to 6), "b" to mapOf(1 to 4), "c" to mapOf(1 to 5), "d" to mapOf(1 to 5))
        val r = WolfEngine.evaluate(config, mapOf(1 to WolfDecision.LoneWolf), s)
        assertEquals(mapOf("a" to 0, "b" to 1, "c" to 1, "d" to 1), r.totalPoints)
        val blind = WolfEngine.evaluate(config, mapOf(1 to WolfDecision.BlindLoneWolf), s)
        assertEquals(2, blind.totalPoints["b"])
    }

    @Test fun pushesInvalidAndPendingHolesScoreNothing() {
        val config = WolfConfig(ids, 100)
        val s = scores("a" to mapOf(1 to 4, 2 to 4), "b" to mapOf(1 to 4, 2 to 4), "c" to mapOf(1 to 4, 2 to 4), "d" to mapOf(1 to 4))
        val decisions = mapOf(
            1 to WolfDecision.LoneWolf, // push
            2 to WolfDecision.LoneWolf, // d has no score on hole 2
            3 to WolfDecision.Partner("a"), // a is the wolf of hole 1, not hole 3 (c is), partner z invalid below
            4 to WolfDecision.Partner("zed"),
            99 to WolfDecision.LoneWolf,
        )
        val r = WolfEngine.evaluate(config, decisions, s)
        assertEquals(WolfHoleOutcome.PUSH, r.holes.first().outcome)
        assertTrue(2 in r.pendingHoles)
        assertEquals(listOf(4, 99), r.invalidDecisionHoles)
        assertTrue(r.totalPoints.values.all { it == 0 })
        assertEquals(0, r.netCents.values.sum())
    }

    @Test fun wolfCannotPartnerThemself() {
        val config = WolfConfig(ids, 100)
        assertNotNull(WolfEngine.problem(WolfDecision.Partner("a"), 1, config))
        assertNull(WolfEngine.problem(WolfDecision.Partner("b"), 1, config))
        assertNotNull(WolfEngine.problem(WolfDecision.LoneWolf, 19, config))
    }

    @Test fun randomWolfRoundsSumToZero() {
        val random = Random(5)
        repeat(300) {
            val players = List(4 + random.nextInt(2)) { "p$it" }
            val config = WolfConfig(players, random.nextInt(2000))
            val s = players.associateWith { (1..18).associateWith { 2 + random.nextInt(6) } }
            val decisions = (1..18).associateWith { hole ->
                when (random.nextInt(3)) {
                    0 -> WolfDecision.LoneWolf
                    1 -> WolfDecision.BlindLoneWolf
                    else -> WolfDecision.Partner(players.filter { it != config.wolf(hole) }.random(kotlin.random.Random(random.nextLong())))
                }
            }
            val r = WolfEngine.evaluate(config, decisions, s)
            assertEquals(0, r.netCents.values.sum())
            assertTrue(r.invalidDecisionHoles.isEmpty())
            assertTrue(r.pendingHoles.isEmpty())
        }
    }

    // ---- Leaderboard -----------------------------------------------------------------------------------------------

    private val players = listOf(Leaderboard.Player("1", "Ana"), Leaderboard.Player("2", "Ben"), Leaderboard.Player("3", "Cal"))

    @Test fun ranksByToParThenHolesThenName() {
        val pars = mapOf(1 to 4, 2 to 4)
        val s = scores("1" to mapOf(1 to 5, 2 to 4), "2" to mapOf(1 to 4, 2 to 5), "3" to mapOf(1 to 3))
        val rows = Leaderboard.gross(players, s, pars)
        assertEquals(listOf("Cal", "Ana", "Ben"), rows.map { it.name })
        assertEquals(listOf(1, 2, 2), rows.map { it.rank })
        assertEquals(listOf(false, true, true), rows.map { it.isTied })
        assertEquals(-1, rows[0].toPar)
        assertEquals(1, rows[0].thru)
    }

    @Test fun missingParsDoNotCountTowardToPar() {
        val s = scores("1" to mapOf(1 to 9, 7 to 9), "2" to emptyMap(), "3" to emptyMap())
        val row = Leaderboard.gross(players, s, mapOf(1 to 4)).first { it.name == "Ana" }
        assertEquals(5, row.toPar)
        assertEquals(18, row.grossStrokes)
        assertEquals(2, row.thru)
    }

    @Test fun toParText() {
        assertEquals("E", Leaderboard.toParText(0))
        assertEquals("+3", Leaderboard.toParText(3))
        assertEquals("-2", Leaderboard.toParText(-2))
        assertFalse(Leaderboard.toParText(0).isEmpty())
    }
}
