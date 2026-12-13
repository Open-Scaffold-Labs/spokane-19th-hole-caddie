package com.openscaffoldlabs.spokanegolf.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Random

class SettlementTest {
    private fun card(vararg rows: Pair<String, List<Int>>): Scores =
        rows.associate { (id, strokes) -> id to strokes.mapIndexed { i, s -> i + 1 to s }.toMap() }

    private fun all(strokes: Int) = List(18) { strokes }

    // ---- Skins -----------------------------------------------------------------------------------------------------

    @Test fun skinsPaysTheOutrightWinnerFromEveryoneElse() {
        val s = card("a" to listOf(3), "b" to listOf(4), "c" to listOf(5))
        val r = Settlement.settleSkins(listOf("a", "b", "c"), 200, true, s)
        assertEquals(mapOf("a" to 400, "b" to -200, "c" to -200), r.net)
        assertEquals(GameStatus.IN_PROGRESS, r.status)
    }

    @Test fun skinsCarryoverAddsToTheNextWinner() {
        val s = card("a" to listOf(4, 3), "b" to listOf(4, 5))
        val r = Settlement.settleSkins(listOf("a", "b"), 100, true, s)
        assertEquals(mapOf("a" to 200, "b" to -200), r.net)
    }

    @Test fun skinsWithoutCarryoverKillTiedHoles() {
        val s = card("a" to listOf(4, 3), "b" to listOf(4, 5))
        val r = Settlement.settleSkins(listOf("a", "b"), 100, false, s)
        assertEquals(mapOf("a" to 100, "b" to -100), r.net)
    }

    @Test fun skinsStillCarryingAtTheEndPayNothingAndSayWhy() {
        val s = card("a" to listOf(4, 4), "b" to listOf(4, 4))
        val r = Settlement.settleSkins(listOf("a", "b"), 100, true, s)
        assertEquals(0, Settlement.sumNet(r.net))
        assertEquals("2 skins are carrying.", r.message)
        val one = Settlement.settleSkins(listOf("a", "b"), 100, true, card("a" to listOf(4), "b" to listOf(4)))
        assertEquals("1 skin is carrying.", one.message)
    }

    @Test fun skinsStopAtTheFirstHoleNotEveryoneScored() {
        val s = mapOf("a" to mapOf(1 to 3, 3 to 3), "b" to mapOf(1 to 4, 2 to 4, 3 to 4))
        val r = Settlement.settleSkins(listOf("a", "b"), 100, true, s)
        assertEquals(mapOf("a" to 100, "b" to -100), r.net)
    }

    @Test fun skinsSettleAfterEighteenHoles() {
        val r = Settlement.settleSkins(listOf("a", "b"), 100, true, card("a" to all(4), "b" to all(5)))
        assertEquals(GameStatus.SETTLED, r.status)
        assertEquals(1800, r.net["a"])
    }

    // ---- Match play and best ball ----------------------------------------------------------------------------------

    @Test fun matchPlayPaysOnlyWhenClosedOrComplete() {
        val open = Settlement.settleMatchPlay("a", "b", 500, card("a" to listOf(3, 3), "b" to listOf(4, 4)))
        assertEquals(GameStatus.IN_PROGRESS, open.status)
        assertEquals(0, open.net["a"])
        val closed = Settlement.settleMatchPlay("a", "b", 500, card("a" to all(3).take(10), "b" to all(4).take(10)))
        // 10 holes up with 8 to play: closed out.
        assertEquals(GameStatus.SETTLED, closed.status)
        assertEquals(mapOf("a" to 500, "b" to -500), closed.net)
    }

    @Test fun matchPlayHalvedPaysNothing() {
        val r = Settlement.settleMatchPlay("a", "b", 500, card("a" to all(4), "b" to all(4)))
        assertEquals(GameStatus.SETTLED, r.status)
        assertEquals(0, r.net["a"])
    }

    @Test fun bestBallPaysEachTeamMember() {
        val ids = listOf("a", "c")
        val others = listOf("b", "d")
        val s = card("a" to all(3), "c" to all(6), "b" to all(4), "d" to all(5))
        val r = Settlement.settleBestBall(ids, others, 300, s)
        assertEquals(GameStatus.SETTLED, r.status)
        assertEquals(300, r.net["a"])
        assertEquals(300, r.net["c"])
        assertEquals(-300, r.net["b"])
        assertEquals(-300, r.net["d"])
    }

    // ---- Nassau ----------------------------------------------------------------------------------------------------

    @Test fun nassauFrontBackOverallAllWonByOneSide() {
        val r = Settlement.settleNassau(listOf("a"), listOf("b"), 500, false, card("a" to all(3), "b" to all(4)))
        assertEquals(GameStatus.SETTLED, r.status)
        assertEquals(1500, r.net["a"])
        assertEquals(-1500, r.net["b"])
    }

    @Test fun nassauSplitFrontAndBackPaysOnlyTheOverall() {
        val a = List(9) { 3 } + List(9) { 5 }
        val b = List(9) { 4 } + List(9) { 4 }
        val r = Settlement.settleNassau(listOf("a"), listOf("b"), 500, false, card("a" to a, "b" to b))
        assertEquals(0, r.net["a"]) // front +500, back -500, overall halved
    }

    @Test fun nassauAutoPressAddsBets() {
        val a = listOf(3, 3, 5, 5, 5, 5, 5, 5, 5)
        val b = listOf(4, 4, 4, 4, 4, 4, 4, 4, 4)
        val s = card("a" to a, "b" to b)
        val without = Settlement.settleNassau(listOf("a"), listOf("b"), 100, false, s)
        val with = Settlement.settleNassau(listOf("a"), listOf("b"), 100, true, s)
        val presses = Settlement.autoPresses(listOf("a"), listOf("b"), s, 2, 100)
        assertTrue(presses.isNotEmpty())
        assertEquals(Settlement.Segment.FRONT, presses.first().segment)
        assertEquals(3, presses.first().startHole)
        assertEquals(0, Settlement.sumNet(without.net))
        assertEquals(0, Settlement.sumNet(with.net))
    }

    @Test fun nassauTeamsUseJoinOrder() {
        val s = card("a" to all(4), "b" to all(5), "c" to all(4), "d" to all(5))
        val r = Settlement.settleOuting(
            listOf("a", "b", "c", "d"), listOf(GameConfig(GameKind.NASSAU, 100)), s, emptyMap(),
        ).single()
        assertEquals(300, r.net["a"])
        assertEquals(300, r.net["c"])
        assertEquals(-300, r.net["b"])
    }

    // ---- Stableford ------------------------------------------------------------------------------------------------

    @Test fun stablefordPointsTable() {
        assertEquals(0, Settlement.stablefordPoints(6, 4))
        assertEquals(1, Settlement.stablefordPoints(5, 4))
        assertEquals(2, Settlement.stablefordPoints(4, 4))
        assertEquals(3, Settlement.stablefordPoints(3, 4))
        assertEquals(4, Settlement.stablefordPoints(2, 4))
        assertEquals(5, Settlement.stablefordPoints(1, 4))
    }

    @Test fun stablefordSplitsAnOddPotOneCentAtATime() {
        val pars = (1..18).associateWith { 4 }
        // a and b tie for the lead, c trails: the pot is one stake, 101 cents, split 51 / 50 in join order.
        val s = card("a" to all(4), "b" to all(4), "c" to all(5))
        val r = Settlement.settleStableford(listOf("a", "b", "c"), 101, s, pars)
        assertEquals(GameStatus.SETTLED, r.status)
        assertEquals(mapOf("a" to 51, "b" to 50, "c" to -101), r.net)
    }

    @Test fun stablefordWaitsForPars() {
        val s = card("a" to all(4), "b" to all(5))
        val r = Settlement.settleStableford(listOf("a", "b"), 100, s, mapOf(1 to 4))
        assertEquals(GameStatus.IN_PROGRESS, r.status)
        assertEquals(0, r.net["a"])
        assertEquals("Stableford waits for published hole pars on this course, so it pays nothing yet.", r.message)
    }

    // ---- Whole outing ----------------------------------------------------------------------------------------------

    @Test fun needsSetupMessagesMatchTheServer() {
        val ids3 = listOf("a", "b", "c")
        fun msg(kind: GameKind, ids: List<String>) =
            Settlement.settleOuting(ids, listOf(GameConfig(kind, 100)), emptyMap(), emptyMap()).single().message
        assertEquals("Nassau needs 2 players, or 4 as two teams. This outing has 3.", msg(GameKind.NASSAU, ids3))
        assertEquals("Match Play is head to head. It needs exactly 2 players.", msg(GameKind.MATCH_PLAY, ids3))
        assertEquals("Best Ball needs 4 players in two teams. This outing has 3.", msg(GameKind.BEST_BALL, ids3))
        assertEquals("Skins needs at least 2 players.", msg(GameKind.SKINS, listOf("a")))
        assertEquals("Stableford needs at least 2 players.", msg(GameKind.STABLEFORD, listOf("a")))
        assertEquals(
            "Wolf needs a partner pick for every hole, which a shared outing does not store yet. It pays nothing here.",
            msg(GameKind.WOLF, ids3),
        )
        assertEquals(GameStatus.NEEDS_SETUP, Settlement.settleOuting(ids3, listOf(GameConfig(GameKind.WOLF, 100)), emptyMap(), emptyMap()).single().status)
    }

    @Test fun disabledGamesAreSkippedAndOrderIsFixed() {
        val games = listOf(
            GameConfig(GameKind.WOLF, 100), GameConfig(GameKind.SKINS, 100), GameConfig(GameKind.NASSAU, 100, enabled = false),
            GameConfig(GameKind.MATCH_PLAY, 100),
        )
        val kinds = Settlement.settleOuting(listOf("a", "b"), games, emptyMap(), emptyMap()).map { it.gameKind }
        assertEquals(listOf(GameKind.SKINS, GameKind.MATCH_PLAY, GameKind.WOLF), kinds)
    }

    @Test fun transfersNetGreedilyWithIdTieBreak() {
        val net = linkedMapOf("a" to 500, "b" to -300, "c" to -200, "d" to 0)
        assertEquals(listOf(Transfer("b", "a", 300), Transfer("c", "a", 200)), Settlement.tabTransfers(net))
        val tie = mapOf("z" to -100, "y" to -100, "a" to 100, "b" to 100)
        assertEquals(listOf(Transfer("y", "a", 100), Transfer("z", "b", 100)), Settlement.tabTransfers(tie))
        assertTrue(Settlement.tabTransfers(mapOf("a" to 0, "b" to 0)).isEmpty())
    }

    @Test fun transfersMoveExactlyTheNetMoney() {
        val random = Random(7)
        repeat(300) {
            val n = 2 + random.nextInt(7)
            val ids = List(n) { "p$it" }
            val net = LinkedHashMap<String, Int>()
            var total = 0
            for (i in 0 until n - 1) { val v = random.nextInt(20001) - 10000; net[ids[i]] = v; total += v }
            net[ids.last()] = -total
            val moved = ids.associateWith { 0 }.toMutableMap()
            for (t in Settlement.tabTransfers(net)) {
                moved[t.from] = moved.getValue(t.from) - t.cents
                moved[t.to] = moved.getValue(t.to) + t.cents
                assertTrue(t.cents > 0)
            }
            assertEquals(net.toMap(), moved)
        }
    }

    @Test fun everySettlementSumsToZeroInRandomizedTrials() {
        val random = Random(2026)
        val kinds = GameKind.entries
        repeat(1500) {
            val n = 2 + random.nextInt(7)
            val ids = List(n) { "p$it" }
            val scores = ids.associateWith { id ->
                (1..18).filter { random.nextInt(10) < 8 }.associateWith { 1 + random.nextInt(8) }
            }
            val pars = (1..18).filter { random.nextInt(10) < 9 }.associateWith { 3 + random.nextInt(3) }
            val games = kinds.map {
                GameConfig(it, random.nextInt(StakeRules.MAX_CENTS + 1), enabled = true, skinsCarryover = random.nextBoolean(), nassauAutoPress = random.nextBoolean())
            }
            val results = Settlement.settleOuting(ids, games, scores, pars)
            for (r in results) assertEquals("${r.gameKind} with $n players", 0, Settlement.sumNet(r.net))
            assertEquals(0, Settlement.combineNet(ids, results).values.sum())
        }
    }

    @Test fun fullFourPlayerRoundsSumToZeroAndSettle() {
        val random = Random(99)
        repeat(300) {
            val ids = listOf("a", "b", "c", "d")
            val scores = ids.associateWith { (1..18).associateWith { 2 + random.nextInt(6) } }
            val pars = (1..18).associateWith { 3 + random.nextInt(3) }
            val games = GameKind.entries.map { GameConfig(it, 100 + random.nextInt(5000)) }
            val results = Settlement.settleOuting(ids, games, scores, pars)
            for (r in results) {
                assertEquals(0, Settlement.sumNet(r.net))
                if (r.gameKind != GameKind.WOLF && r.gameKind != GameKind.MATCH_PLAY) assertEquals(r.gameKind.name, GameStatus.SETTLED, r.status)
            }
        }
    }

    @Test fun scoringBasisLabelIsExact() {
        assertEquals("Gross (stroke index pending)", Scoring.BASIS_LABEL)
        assertNull(SpokaneCourses.all.first().holes.first().strokeIndex)
    }
}
