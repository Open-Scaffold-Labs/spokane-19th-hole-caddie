package com.openscaffoldlabs.spokanegolf.state

import com.openscaffoldlabs.spokanegolf.core.api.OutboxStore
import com.openscaffoldlabs.spokanegolf.core.api.ScoreOutbox
import com.openscaffoldlabs.spokanegolf.core.api.ScoreOutboxException
import com.openscaffoldlabs.spokanegolf.core.api.SpokaneApiClient
import com.openscaffoldlabs.spokanegolf.data.RoundState
import com.openscaffoldlabs.spokanegolf.data.Settings
import com.openscaffoldlabs.spokanegolf.data.ValueStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** Review round 3, findings (c) and (d): a process death between two writes never loses or hides a shared score. */
class CrashSafetyTest {
    private val authJson = Fixtures.read("auth-session.json")
    private val meJson = Fixtures.read("me.json")
    private val profileJson = Fixtures.read("profile.json")
    private val emptyOuting = Fixtures.read("outing-view.json")
    private val me = "55555555-5555-4555-8555-555555555555"

    /** The fixture outing with the signed-in golfer's id standing in for its first player, so the server "has" holes 1 to 3. */
    private val outingWithMyScores = emptyOuting.replace("11111111-1111-4111-8111-111111111111", me)

    private fun server(outing: String = emptyOuting) = FakeServer { r ->
        when {
            r.url.endsWith("/auth/login") -> 200 to authJson
            r.url.endsWith("/auth/me") -> 200 to meJson
            r.url.endsWith("/profile") -> 200 to profileJson
            r.url.contains("/outings") -> 200 to outing
            else -> 404 to """{"schemaVersion":1,"error":{"code":"not_found","message":"Nothing there."}}"""
        }
    }

    /** A card store whose next save "kills the process" (throws) once armed. */
    private class DyingRoundStore(private val inner: ValueStore<RoundState>) : ValueStore<RoundState> {
        var armed = false
        override fun load() = inner.load()
        override fun save(value: RoundState) {
            if (armed) throw IllegalStateException("process died")
            inner.save(value)
        }
    }

    private fun controller(h: Harness, round: ValueStore<RoundState>, outbox: OutboxStore = h.outbox) = AppController(
        AppDependencies(
            settings = h.settingsStore, profile = h.profileStore, account = h.accountStore, round = round,
            local = h.localStore, shared = h.sharedStore, tokens = h.tokens, outbox = outbox,
            clientFor = { base, t -> SpokaneApiClient(base, t, h.server) },
            clock = { h.now },
        ),
    )

    private fun harness(server: FakeServer = server()) = Harness(server, Settings(apiBaseUrl = "http://api.test"))

    private fun scorePuts(h: Harness) = h.server.requests.filter { it.url.endsWith("/scores") }

    @Test fun c_aCrashBetweenQueueingAndSavingTheCardStillSendsTheScore() {
        val h = harness()
        val dying = DyingRoundStore(h.roundStore)
        val first = controller(h, dying)
        assertTrue(first.signIn("dale@example.org", "correct horse battery"))
        first.joinSharedOuting("K7M2PQ")
        h.server.requests.clear()

        dying.armed = true
        // S3-B: a failed card save no longer escapes as a crash; the golfer gets a plain notice instead.
        first.setOwnScore(7, 4)
        assertEquals(AppController.SAVE_FAILED_MESSAGE, first.state.value.notice)
        // The card on disk never got the score, but the outbox already holds it.
        assertNull(h.roundStore.load().scores[7])
        assertEquals(1, h.outbox.load().count)

        // Restart: a new controller loads the same stores and its flush delivers the score.
        val second = controller(h, h.roundStore)
        second.flushPending()
        val put = scorePuts(h).single()
        assertTrue(put.body!!.decodeToString().let { "\"hole\":7" in it && "\"strokes\":4" in it })
        assertEquals(0, second.state.value.pendingScores)
    }

    @Test fun c_theOrderIsQueueThenCardSoTheCardNeverHoldsAScoreNothingWillSend() {
        val h = harness()
        val seenWhenCardSaved = mutableListOf<Int>()
        val watching = object : ValueStore<RoundState> {
            override fun load() = h.roundStore.load()
            override fun save(value: RoundState) {
                if (value.scores.containsKey(7)) seenWhenCardSaved += h.outbox.load().count
                h.roundStore.save(value)
            }
        }
        val c = controller(h, watching)
        assertTrue(c.signIn("dale@example.org", "correct horse battery"))
        c.joinSharedOuting("K7M2PQ")
        c.setOwnScore(7, 4)
        assertEquals(listOf(1), seenWhenCardSaved) // the outbox already had it when the card was written
    }

    @Test fun c_anOutboxFailureIsReportedAndTheCardStillKeepsTheScoreOnThePhone() {
        val h = harness()
        var failing = false
        val flaky = object : OutboxStore {
            override fun load() = h.outbox.load()
            override fun save(outbox: ScoreOutbox) { if (failing) throw ScoreOutboxException("The disk is full."); h.outbox.save(outbox) }
        }
        val c = controller(h, h.roundStore, flaky)
        assertTrue(c.signIn("dale@example.org", "correct horse battery"))
        c.joinSharedOuting("K7M2PQ")
        failing = true
        c.setOwnScore(7, 4)
        assertNotNull(c.state.value.notice)
        assertEquals(4, c.state.value.round.scores[7])
        assertEquals(0, h.outbox.load().count)
    }

    // ---- (d) ---------------------------------------------------------------------------------------------------------

    @Test fun d_aCrashBetweenDequeueAndSavingTheViewStillRefusesToClearTheScoreAfterReload() {
        val h = harness()
        val file = java.io.File.createTempFile("outbox", ".json").apply { deleteOnExit() }
        val first = controller(h, h.roundStore, com.openscaffoldlabs.spokanegolf.core.api.FileOutboxStore(file))
        assertTrue(first.signIn("dale@example.org", "correct horse battery"))
        first.joinSharedOuting("K7M2PQ")
        h.server.requests.clear()

        // The send succeeds (the outbox file is saved), then the process dies before the returned view is stored.
        h.sharedStore.beforeSave = { throw IllegalStateException("process died") }
        first.setOwnScore(7, 4)
        first.flushPending()
        h.sharedStore.beforeSave = null
        assertEquals(1, scorePuts(h).size)
        assertTrue(h.outbox.load().isEmpty) // nothing was ever put in the in-memory store; the file is what survives

        // Restart on what is on disk: the saved view still lacks hole 7 and the queue is empty.
        val second = controller(h, h.roundStore, com.openscaffoldlabs.spokanegolf.core.api.FileOutboxStore(file))
        assertEquals(0, second.state.value.pendingScores)
        assertTrue(second.state.value.shared!!.view!!.scores.none { it.hole == 7 && it.golferId == me })
        second.setOwnScore(7, null)
        assertEquals(4, second.state.value.round.scores[7]) // refused: the server holds it
        assertEquals(AppController.SHARED_SCORE_STAYS_MESSAGE, second.state.value.notice)
    }

    @Test fun s3b_aRoundSaveThatThrowsShowsAPlainNoticeInsteadOfCrashing() {
        val h = harness()
        val dying = DyingRoundStore(h.roundStore)
        val c = controller(h, dying)
        dying.armed = true
        c.selectHole(5) // changes the round, so the round store is saved
        assertEquals(5, c.state.value.round.hole) // the change stays on screen
        assertEquals(AppController.SAVE_FAILED_MESSAGE, c.state.value.notice)
        dying.armed = false
        c.dismissNotice()
        c.selectHole(6)
        assertEquals(6, h.roundStore.load().hole)
        assertNull(c.state.value.notice)
    }
}
