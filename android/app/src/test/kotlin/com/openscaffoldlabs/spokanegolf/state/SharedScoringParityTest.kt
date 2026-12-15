package com.openscaffoldlabs.spokanegolf.state

import com.openscaffoldlabs.spokanegolf.core.api.ApiJson
import com.openscaffoldlabs.spokanegolf.core.api.Envelope
import com.openscaffoldlabs.spokanegolf.core.api.OutingView
import com.openscaffoldlabs.spokanegolf.core.api.ScoreEvent
import com.openscaffoldlabs.spokanegolf.core.api.sentence
import kotlinx.serialization.encodeToString
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Parity with the web client and the iPhone app: the outing's creator can score and clear anyone's card, everyone
 * else only their own, and the append-only score history reaches the screen. The server enforces the same rules;
 * these pin the phone side.
 */
class SharedScoringParityTest {
    private val authJson = Fixtures.read("auth-session.json")
    private val meJson = Fixtures.read("me.json")
    private val profileJson = Fixtures.read("profile.json")
    private val me = "55555555-5555-4555-8555-555555555555"
    private val ben = "22222222-2222-4222-8222-222222222222"

    /** The fixture outing with the signed-in golfer standing in for its first player — the outing's creator, with holes 1 to 3. */
    private val outingMine = Fixtures.read("outing-view.json").replace("11111111-1111-4111-8111-111111111111", me)

    /** The same outing created by Ben, so the signed-in golfer is just a player. */
    private val outingBens = transform(Fixtures.read("outing-view.json")) {
        it.copy(outing = it.outing.copy(createdByGolferId = ben))
    }.replace("11111111-1111-4111-8111-111111111111", me)

    private companion object {
        fun transform(outingJson: String, change: (OutingView) -> OutingView): String {
            val parsed = ApiJson.json.decodeFromString(Envelope.serializer(OutingView.serializer()), outingJson)
            return ApiJson.json.encodeToString(Envelope.serializer(OutingView.serializer()), parsed.copy(data = change(parsed.data)))
        }
    }

    private fun server(outing: String) = FakeServer { r ->
        when {
            r.url.endsWith("/auth/login") -> 200 to authJson
            r.url.endsWith("/auth/me") -> 200 to meJson
            r.url.endsWith("/profile") -> 200 to profileJson
            r.url.contains("/outings") -> 200 to outing
            else -> 404 to """{"schemaVersion":1,"error":{"code":"not_found","message":"Nothing there."}}"""
        }
    }

    private fun joined(outing: String = outingMine): Pair<Harness, AppController> {
        val h = Harness(server(outing), com.openscaffoldlabs.spokanegolf.data.Settings(apiBaseUrl = "http://api.test"))
        val c = h.controller()
        check(c.signIn("dale@example.org", "correct horse battery"))
        c.joinSharedOuting("K7M2PQ")
        checkNotNull(c.state.value.shared)
        h.server.requests.clear()
        return h to c
    }

    private fun scoreWrites(h: Harness) = h.server.requests.filter { it.url.endsWith("/scores") }

    // ---- Who can score whose card -------------------------------------------------------------------------------------

    @Test fun theEditRuleMatchesTheWeb() {
        val (_, c) = joined()
        assertTrue(c.state.value.canEditSharedScore(me))
        assertTrue("the creator scores anyone", c.state.value.canEditSharedScore(ben))
        val (_, guest) = joined(outingBens)
        assertTrue("everyone scores their own card", guest.state.value.canEditSharedScore(me))
        assertFalse("but nobody else's", guest.state.value.canEditSharedScore(ben))
    }

    @Test fun aFinishedOutingTakesNoEdits() {
        val finalOuting = transform(outingMine) { it.copy(outing = it.outing.copy(status = "final")) }
        val (_, c) = joined(finalOuting)
        assertFalse(c.state.value.canEditSharedScore(me))
        assertFalse(c.state.value.canEditSharedScore(ben))
    }

    @Test fun theCreatorScoresAnotherPlayersCard() {
        val (h, c) = joined()
        c.setSharedScore(ben, 4, 6)
        assertEquals(1, h.outbox.load().count)
        assertEquals(ben, h.outbox.load().pending.first().golferId)
        c.flushPending()
        val puts = scoreWrites(h).filter { it.method == "PUT" }
        assertEquals(1, puts.size)
        val body = puts.first().body!!.toString(Charsets.UTF_8)
        assertTrue(body, body.contains("\"hole\":4") && body.contains("\"strokes\":6") && body.contains("\"golferId\":\"$ben\""))
    }

    @Test fun aNonCreatorScoringAnotherStaysLocal() {
        val (h, c) = joined(outingBens)
        c.setSharedScore(ben, 4, 6)
        assertEquals(0, h.outbox.load().count)
        c.flushPending()
        assertTrue(scoreWrites(h).isEmpty())
    }

    @Test fun scoringYourselfThroughTheSharedPathKeepsThePhonesCards() {
        val (_, c) = joined()
        c.setSharedScore(me, 5, 4)
        assertEquals("an own score still lands on the Play card", 4, c.state.value.round.scores[5])
    }

    // ---- Who can clear whose score ------------------------------------------------------------------------------------

    @Test fun theCreatorClearsAnothersScoreWithTheirId() {
        val (h, c) = joined()
        assertTrue(c.state.value.sharedScoreSent(2, ben))
        c.clearSharedScore(2, ben)
        val deletes = scoreWrites(h).filter { it.method == "DELETE" }
        assertEquals(1, deletes.size)
        val body = deletes.first().body!!.toString(Charsets.UTF_8)
        assertTrue(body, body.contains("\"hole\":2") && body.contains("\"golferId\":\"$ben\""))
        assertEquals(AppController.SHARED_SCORE_CLEARED_MESSAGE, c.state.value.notice)
    }

    @Test fun clearingAnotherLeavesThePhonesOwnCardsAlone() {
        val (h, c) = joined()
        c.setOwnScore(7, 5)
        h.server.requests.clear()
        c.clearSharedScore(2, ben)
        assertEquals("the golfer's own card is not touched by another player's clear", 5, c.state.value.round.scores[7])
        assertEquals("and a score queued for the golfer is still queued", 1, h.outbox.load().count)
        assertNull(h.outbox.load().pending.first().golferId)
    }

    @Test fun aNonCreatorClearingAnotherStaysLocal() {
        val (h, c) = joined(outingBens)
        c.dismissNotice()
        c.clearSharedScore(2, ben)
        assertTrue(scoreWrites(h).isEmpty())
        assertNull(c.state.value.notice)
    }

    // ---- The append-only record reaches the screen --------------------------------------------------------------------

    @Test fun scoreHistoryRidesTheDisplay() {
        val events = listOf(
            ScoreEvent(golferId = me, hole = 3, kind = "entered", actorGolferId = me, createdAt = "2026-12-13T18:05:00Z", strokes = 6),
            ScoreEvent(golferId = ben, hole = 3, kind = "cleared", actorGolferId = me, createdAt = "2026-12-13T18:06:00Z"),
        )
        val withHistory = transform(outingMine) { it.copy(scoreEvents = events) }
        val (_, c) = joined(withHistory)
        val display = c.state.value.display!!
        assertEquals(2, display.scoreEvents.size)
        // The fixture's names travel with the players: the signed-in golfer stands in for "Ana".
        assertEquals("Ana entered 6 on hole 3", display.scoreEvents[0].sentence { display.nameOf(it) })
        assertEquals("Ben's hole 3 was cleared by Ana", display.scoreEvents[1].sentence { display.nameOf(it) })
    }

    @Test fun aPhoneOnlyScorecardHasNoHistory() {
        val (_, c) = joined()
        c.startLocalOuting("downriver", listOf("Mike"))
        assertTrue(OutingDisplays.fromLocal(c.state.value.localOuting!!).scoreEvents.isEmpty())
    }
}
