package com.openscaffoldlabs.spokanegolf.state

import com.openscaffoldlabs.spokanegolf.core.api.StoredSession
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Regression tests for review round 1: M1, M2, S2 and the app side of S3. */
class SharedOutingSafetyTest {
    private val authJson = Fixtures.read("auth-session.json")
    private val meJson = Fixtures.read("me.json")
    private val profileJson = Fixtures.read("profile.json")
    private val me = "55555555-5555-4555-8555-555555555555"
    private val oldToken = "AbCdEfGhIjKlMnOpQrStUvWxYz0123456789-_AbCde"

    /** The fixture outing, but with the signed-in golfer standing in for its first player (so they have holes 1 to 3 on the server). */
    private val outingWithMyScores = Fixtures.read("outing-view.json").replace("11111111-1111-4111-8111-111111111111", me)

    private fun server(outing: String = Fixtures.read("outing-view.json")) = FakeServer { r ->
        when {
            r.url.endsWith("/auth/login") -> 200 to authJson
            r.url.endsWith("/auth/me") -> 200 to meJson
            r.url.endsWith("/profile") -> 200 to profileJson
            r.url.endsWith("/auth/logout") -> 200 to envelope("""{"signedOut":true}""")
            r.url.contains("/outings") -> 200 to outing
            else -> 404 to """{"schemaVersion":1,"error":{"code":"not_found","message":"Nothing there."}}"""
        }
    }

    private fun joined(server: FakeServer = server()): Pair<Harness, AppController> {
        val h = Harness(server, com.openscaffoldlabs.spokanegolf.data.Settings(apiBaseUrl = "http://api.test"))
        val c = h.controller()
        assertTrue(c.signIn("dale@example.org", "correct horse battery"))
        c.joinSharedOuting("K7M2PQ") // a Downriver outing
        assertNotNull(c.state.value.shared)
        h.server.requests.clear()
        return h to c
    }

    private fun scorePuts(h: Harness) = h.server.requests.filter { it.url.endsWith("/scores") }

    // ---- M1 ----------------------------------------------------------------------------------------------------------

    @Test fun m1_scoresForAnotherCourseNeverQueueToTheOuting() {
        val (h, c) = joined()
        c.selectCourse("esmeralda")
        assertTrue(c.state.value.sharedCourseMismatch)
        c.setOwnScore(1, 4)
        assertEquals(4, c.state.value.round.scores[1]) // kept on the phone's own card
        assertEquals(0, c.state.value.pendingScores)
        assertEquals(0, h.outbox.load().count)
        c.flushPending()
        assertTrue(scorePuts(h).isEmpty())
        val message = c.state.value.notice!!
        assertTrue(message, message.contains("stay on this phone") && message.contains("not sent"))
    }

    @Test fun m1_switchingBackToTheOutingsCourseQueuesAgain() {
        val (h, c) = joined()
        c.selectCourse("esmeralda")
        c.selectCourse("downriver")
        assertFalse(c.state.value.sharedCourseMismatch)
        c.setOwnScore(2, 5)
        assertEquals(1, h.outbox.load().count)
        c.flushPending()
        assertEquals(1, scorePuts(h).size)
    }

    // ---- M2 ----------------------------------------------------------------------------------------------------------

    @Test fun m2_aPendingSignOutIsNeverSentToANewServer() {
        val (h, c) = joined()
        val reachable = h.server.route
        h.server.route = { null }
        c.signOut() // the old server cannot be told
        assertEquals(listOf(oldToken), h.tokens.pendingRevocationsFor("http://api.test"))
        h.server.route = reachable
        h.server.requests.clear()

        assertNull(c.setApiBaseUrl("https://new.example.org"))
        c.signIn("dale@example.org", "correct horse battery")
        c.flushPending()
        val toNew = h.server.requests.filter { it.url.startsWith("https://new.example.org") }
        assertTrue(toNew.none { it.url.endsWith("/auth/logout") })
        assertTrue(h.server.requests.none { it.url.endsWith("/auth/logout") })
        assertEquals(listOf(oldToken), h.tokens.pendingRevocationsFor("http://api.test")) // still pending, not dropped
        assertEquals(1, c.state.value.heldSignOuts)

        // When the old server is set again, it (and only it) is told.
        assertNull(c.setApiBaseUrl("http://api.test/"))
        c.flushPending()
        val logout = h.server.requests.single { it.url.endsWith("/auth/logout") }
        assertEquals("http://api.test/api/v1/auth/logout", logout.url)
        assertTrue(oldToken !in h.tokens.pendingRevocations())
    }

    @Test fun m2_changingTheAddressKeepsTheLiveSessionsSignOutForItsOwnServerWithoutCallingAnyone() {
        val (h, c) = joined()
        h.server.requests.clear()
        assertNull(c.setApiBaseUrl("https://other.example.org"))
        assertTrue(h.server.requests.isEmpty())
        assertNull(h.tokens.session())
        assertEquals(listOf(oldToken), h.tokens.pendingRevocationsFor("http://api.test"))
    }

    // ---- S2 ----------------------------------------------------------------------------------------------------------

    @Test fun s2_clearingAHoleCancelsItsWaitingWrite() {
        val (h, c) = joined()
        h.server.route = { null }
        c.setOwnScore(7, 4)
        c.flushPending()
        assertEquals(1, c.state.value.pendingScores)
        c.setOwnScore(7, null)
        assertNull(c.state.value.round.scores[7])
        assertEquals(0, c.state.value.pendingScores)
        assertEquals(0, h.outbox.load().count)
        h.server.route = server().route
        h.server.requests.clear()
        h.now += 10 * 60_000
        c.flushPending()
        assertTrue(scorePuts(h).isEmpty()) // the cleared score is never sent later
    }

    @Test fun s2_aScoreTheGroupAlreadyHasCannotBeClearedAndSaysWhy() {
        val (h, c) = joined(server(outingWithMyScores))
        assertTrue(c.state.value.sharedScoreSent(1))
        c.setOwnScore(1, 4)
        c.flushPending()
        c.setOwnScore(1, null)
        assertEquals(4, c.state.value.round.scores[1]) // card and server stay consistent
        assertEquals(AppController.SHARED_SCORE_STAYS_MESSAGE, c.state.value.notice)
        assertTrue(AppController.SHARED_SCORE_STAYS_MESSAGE.contains("cannot be removed"))
        // A hole the server does not have yet can still be cleared.
        c.setOwnScore(9, 5)
        c.setOwnScore(9, null)
        assertNull(c.state.value.round.scores[9])
    }

    @Test fun s2_4_aClearDuringAnInFlightSendIsRefusedSoCardAndServerAgree() {
        val (h, c) = joined()
        val reachable = h.server.route
        val started = java.util.concurrent.CountDownLatch(1)
        val release = java.util.concurrent.CountDownLatch(1)
        h.server.route = { r ->
            if (r.url.endsWith("/scores")) {
                started.countDown()
                check(release.await(10, java.util.concurrent.TimeUnit.SECONDS))
            }
            reachable(r)
        }
        c.setOwnScore(6, 4)
        val sending = java.util.concurrent.Executors.newSingleThreadExecutor()
        try {
            val flush = sending.submit { c.flushPending() }
            assertTrue(started.await(10, java.util.concurrent.TimeUnit.SECONDS))
            c.setOwnScore(6, null) // the clear lands while the put is on the wire
            assertEquals(4, c.state.value.round.scores[6]) // the card still shows the score the server is receiving
            assertEquals(AppController.SHARED_SCORE_STAYS_MESSAGE, c.state.value.notice)
            release.countDown()
            flush.get(10, java.util.concurrent.TimeUnit.SECONDS)
        } finally {
            release.countDown()
            sending.shutdownNow()
        }
        assertEquals(1, scorePuts(h).size)
        // Once it has landed, a clear is still refused and the card still agrees with the server.
        c.setOwnScore(6, null)
        assertEquals(4, c.state.value.round.scores[6])
        assertEquals(0, c.state.value.pendingScores)
    }

    @Test fun s2_aSharedScoreCanStillBeChangedWithTheStepper() {
        val (h, c) = joined(server(outingWithMyScores))
        c.setOwnScore(1, 4)
        c.setOwnScore(1, 5)
        c.flushPending()
        assertEquals("""{"hole":1,"strokes":5}""", scorePuts(h).last().body!!.toString(Charsets.UTF_8))
    }

    // ---- S3 (app side) -----------------------------------------------------------------------------------------------

    @Test fun s3_scoresQueuedForOneServerStayHeldAfterTheAddressChanges() {
        val (h, c) = joined()
        val reachable = h.server.route
        h.server.route = { null }
        c.setOwnScore(3, 4)
        c.flushPending()
        assertEquals(1, c.state.value.pendingScores)
        h.server.route = reachable
        h.server.requests.clear()
        c.setApiBaseUrl("https://other.example.org")
        assertEquals(0, c.state.value.pendingScores)
        assertEquals(1, c.state.value.heldScores)
        c.signIn("dale@example.org", "correct horse battery")
        c.flushPending()
        assertTrue(scorePuts(h).isEmpty())
        assertEquals(1, h.outbox.load().count)
        assertEquals("http://api.test", h.outbox.load().pending.single().serverUrl)
    }

    @Test fun p3_aSendFinishingAfterTheAddressChangedCannotRestoreTheOldOuting() {
        val (h, c) = joined()
        val reachable = h.server.route
        val started = java.util.concurrent.CountDownLatch(1)
        val release = java.util.concurrent.CountDownLatch(1)
        h.server.route = { r ->
            if (r.url.endsWith("/scores")) {
                started.countDown()
                check(release.await(10, java.util.concurrent.TimeUnit.SECONDS))
            }
            reachable(r)
        }
        c.setOwnScore(6, 4)
        val sending = java.util.concurrent.Executors.newSingleThreadExecutor()
        try {
            val flush = sending.submit { c.flushPending() }
            assertTrue(started.await(10, java.util.concurrent.TimeUnit.SECONDS))
            c.setApiBaseUrl("https://other.example.org")
            assertNull(c.state.value.shared)
            release.countDown()
            flush.get(10, java.util.concurrent.TimeUnit.SECONDS)
        } finally {
            release.countDown()
            sending.shutdownNow()
        }
        assertNull(h.sharedStore.load())
        assertNull(c.state.value.shared)
    }

    @Test fun t3_anAddressChangeCannotInterleaveBetweenTheStaleCheckAndSavingTheView() {
        val (h, c) = joined()
        c.setOwnScore(6, 4)
        val inside = java.util.concurrent.CountDownLatch(1)
        val release = java.util.concurrent.CountDownLatch(1)
        // Hold the send's result inside its save: it has already passed the "is this still the current server" check.
        h.sharedStore.beforeSave = { value ->
            if (value != null) {
                inside.countDown()
                check(release.await(10, java.util.concurrent.TimeUnit.SECONDS))
            }
        }
        val sending = java.util.concurrent.Executors.newSingleThreadExecutor()
        var change: Thread? = null
        try {
            val flush = sending.submit { c.flushPending() }
            assertTrue(inside.await(10, java.util.concurrent.TimeUnit.SECONDS))
            change = Thread { c.setApiBaseUrl("https://other.example.org") }.also { it.start() }
            // Either the change already finished (nothing orders it) or it is waiting for the send to finish applying.
            val deadline = System.nanoTime() + 10_000_000_000L
            while (change.isAlive && change.state != Thread.State.BLOCKED && System.nanoTime() < deadline) Thread.sleep(1)
            release.countDown()
            flush.get(10, java.util.concurrent.TimeUnit.SECONDS)
            change.join(10_000)
        } finally {
            release.countDown()
            sending.shutdownNow()
        }
        assertNull(h.sharedStore.load())
        assertNull(c.state.value.shared)
    }

    @Test fun p2_aTimeoutAfterTheServerCommittedKeepsTheCardAndTheServerInAgreement() {
        val (h, c) = joined()
        h.server.downBeforeSend = false // the request went out; the answer never came back
        h.server.route = { null }
        c.setOwnScore(8, 4)
        c.flushPending()
        h.server.route = server().route
        c.setOwnScore(8, null)
        assertEquals(4, c.state.value.round.scores[8])
        assertEquals(AppController.SHARED_SCORE_STAYS_MESSAGE, c.state.value.notice)
        assertEquals(1, c.state.value.pendingScores) // still queued; the next send settles it
    }
}
