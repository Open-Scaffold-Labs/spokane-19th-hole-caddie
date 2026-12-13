package com.openscaffoldlabs.spokanegolf.core.api

import com.openscaffoldlabs.spokanegolf.core.OutingCode
import com.openscaffoldlabs.spokanegolf.core.TestPaths
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File

class SyncCoordinatorTest {
    private val outingJson = TestPaths.repoFile("server/tests/fixtures/outing-view.json").readText()
    private val tokens = InMemoryTokenStore()
    private val store = InMemoryOutboxStore()
    private var now = 1_000_000L

    /** A scripted transport: each call pops the next reply; a null reply is a network failure. */
    private class Script(val replies: MutableList<Pair<Int, String>?>) : HttpTransport {
        val requests = mutableListOf<HttpRequest>()
        override fun send(request: HttpRequest): HttpResponse {
            requests += request
            val reply = if (replies.isEmpty()) 200 to """{"schemaVersion":1,"data":{"signedOut":true}}""" else replies.removeAt(0)
            if (reply == null) throw TransportFailure("down")
            return HttpResponse(reply.first, reply.second.toByteArray())
        }
    }

    /** Fails every call as the connection layer would: [beforeSend] says whether anything could have been written. */
    private class Failing(val beforeSend: Boolean) : HttpTransport {
        override fun send(request: HttpRequest): HttpResponse = throw TransportFailure("failed", beforeSend = beforeSend)
    }

    private fun setup(script: Script, signedInAs: StoredSession? = StoredSession("tokA", "golferA", "tenant1")): SyncCoordinator {
        signedInAs?.let { tokens.save(it) }
        return SyncCoordinator(SpokaneApiClient("http://api.test", tokens, script), store) { now }
    }

    private val err403 = 403 to """{"schemaVersion":1,"error":{"code":"outing_final","message":"This outing is finished, so it can no longer change."}}"""

    @Test fun nothingHappensWithoutAServerAddress() {
        val sync = SyncCoordinator(null, store) { now }
        assertEquals(SyncCoordinator.SkipReason.NOT_CONFIGURED, sync.queueScore("K7M2PQ", 1, 4).skipped)
        assertEquals(0, sync.pendingCount)
        val blank = SyncCoordinator(SpokaneApiClient("", tokens, Script(mutableListOf())), store) { now }
        assertEquals(SyncCoordinator.SkipReason.NOT_CONFIGURED, blank.queueScore("K7M2PQ", 1, 4).skipped)
        assertEquals(0, blank.pendingCount)
    }

    @Test fun signedOutQueuesNothing() {
        val script = Script(mutableListOf())
        val sync = setup(script, signedInAs = null)
        assertEquals(SyncCoordinator.SkipReason.SIGNED_OUT, sync.queueScore("K7M2PQ", 1, 4).skipped)
        assertEquals(0, sync.pendingCount)
        assertTrue(script.requests.isEmpty())
    }

    @Test fun aScoreIsSentAndLeavesTheQueue() {
        val script = Script(mutableListOf(200 to outingJson))
        val report = setup(script).queueScore("k7m-2pq", 3, 5)
        assertEquals(1, report.sent)
        assertEquals(0, report.remaining)
        assertEquals("""{"hole":3,"strokes":5}""", script.requests.single().body!!.toString(Charsets.UTF_8))
        assertEquals("Bearer tokA", script.requests.single().headers["Authorization"])
        assertEquals("K7M2PQ", report.latestView!!.outing.code)
    }

    @Test fun offlineKeepsTheScoreAndBacksOff() {
        val script = Script(mutableListOf(null))
        val sync = setup(script)
        val first = sync.queueScore("K7M2PQ", 1, 4)
        assertEquals(SyncCoordinator.SkipReason.OFFLINE, first.skipped)
        assertEquals(1, first.remaining)
        // Too soon: no request is made.
        val soon = sync.flush()
        assertEquals(SyncCoordinator.SkipReason.WAITING_TO_RETRY, soon.skipped)
        assertEquals(1, script.requests.size)
        // After the delay it goes through.
        now += SyncBackoff.delayMillis(1) + 1
        script.replies += (200 to outingJson)
        val later = sync.flush()
        assertEquals(1, later.sent)
        assertEquals(0, later.remaining)
    }

    @Test fun backoffDoublesAndIsCapped() {
        assertEquals(0, SyncBackoff.delayMillis(0))
        assertEquals(2_000, SyncBackoff.delayMillis(1))
        assertEquals(4_000, SyncBackoff.delayMillis(2))
        assertEquals(8_000, SyncBackoff.delayMillis(3))
        assertEquals(300_000, SyncBackoff.delayMillis(30))
        assertEquals(300_000, SyncBackoff.delayMillis(1000))
    }

    @Test fun aNewScoreIsTriedEvenWhileBackingOff() {
        val script = Script(mutableListOf(null, 200 to outingJson, 200 to outingJson))
        val sync = setup(script)
        sync.queueScore("K7M2PQ", 1, 4) // offline
        val second = sync.queueScore("K7M2PQ", 2, 5)
        assertEquals(2, second.sent)
        assertEquals(0, second.remaining)
    }

    @Test fun clientErrorsAreDroppedWithTheReason() {
        val script = Script(mutableListOf(err403))
        val sync = setup(script)
        val report = sync.queueScore("K7M2PQ", 1, 4)
        assertEquals(0, report.sent)
        assertEquals(0, report.remaining)
        assertEquals("This outing is finished, so it can no longer change.", report.dropped.single().message)
        assertEquals(0, sync.pendingCount)
    }

    @Test fun serverErrorsAndUnauthorizedStayQueued() {
        val sync = setup(Script(mutableListOf(503 to """{"schemaVersion":1,"error":{"code":"x","message":"later"}}""")))
        assertEquals(1, sync.queueScore("K7M2PQ", 1, 4).remaining)
        tokens.clear()
        val sync2 = setup(Script(mutableListOf(401 to """{"schemaVersion":1,"error":{"code":"unauthorized","message":"Sign in again."}}""")))
        assertEquals(1, sync2.queueScore("K7M2PQ", 1, 4).remaining)
        assertEquals(1, sync2.pendingCount)
    }

    @Test fun aNewerScoreForTheSameHoleReplacesTheWaitingOne() {
        val sync = setup(Script(mutableListOf(null)))
        sync.queueScore("K7M2PQ", 5, 4)
        now += 10_000_000
        val script2 = Script(mutableListOf(null))
        val s2 = SyncCoordinator(SpokaneApiClient("http://api.test", tokens, script2), store) { now }
        s2.queueScore("K7M2PQ", 5, 6)
        assertEquals(1, s2.pendingCount)
        assertEquals(6, store.load().pending.single().strokes)
    }

    @Test fun scoresAreSentOnlyByTheirAuthorWithTheirAuthorsToken() {
        val offline = Script(mutableListOf(null))
        val sync = setup(offline) // golferA queues, offline
        sync.queueScore("K7M2PQ", 1, 4)
        // golferA signs out (local only: pending scores are discarded for A), then B signs in.
        // Instead, simulate a plain switch of the stored session without sign-out: A's score must stay put.
        tokens.save(StoredSession("tokB", "golferB", "tenant1"))
        val script = Script(mutableListOf(200 to outingJson))
        val asB = SyncCoordinator(SpokaneApiClient("http://api.test", tokens, script), store) { now }
        val report = asB.flush(force = true)
        assertEquals(0, report.sent)
        assertEquals(0, report.remaining)
        assertEquals(1, asB.pendingCount) // A's score is still queued
        assertTrue(script.requests.none { it.url.endsWith("/scores") })
        // B's own score goes out under B's token only.
        asB.queueScore("K7M2PQ", 2, 5)
        assertEquals("Bearer tokB", script.requests.last().headers["Authorization"])
        assertEquals(1, asB.pendingCount)
    }

    @Test fun differentTenantsDoNotMix() {
        val sync = setup(Script(mutableListOf(null)))
        sync.queueScore("K7M2PQ", 1, 4)
        tokens.save(StoredSession("tokX", "golferA", "tenant2"))
        val script = Script(mutableListOf())
        val other = SyncCoordinator(SpokaneApiClient("http://api.test", tokens, script), store) { now }
        assertEquals(0, other.flush(force = true).sent)
        assertEquals(0, script.requests.count { it.url.endsWith("/scores") })
    }

    @Test fun signOutDiscardsOwnScoresAndRevokes() {
        val sync = setup(Script(mutableListOf(null)))
        sync.queueScore("K7M2PQ", 1, 4)
        sync.queueScore("K7M2PQ", 2, 4)
        val report = sync.signOut()
        assertEquals(2, report.discardedScores)
        assertTrue(report.serverRevoked)
        assertEquals(0, sync.pendingCount)
        assertNull(tokens.session())
    }

    @Test fun signOutWithoutAServerIsSimple() {
        val report = SyncCoordinator(null, store) { now }.signOut()
        assertTrue(report.serverRevoked)
    }

    @Test fun invalidInputIsRejectedNotClamped() {
        val sync = setup(Script(mutableListOf()))
        for ((code, hole, strokes) in listOf(Triple("SHORT", 1, 4), Triple("K7M2PQ", 0, 4), Triple("K7M2PQ", 19, 4), Triple("K7M2PQ", 1, 0), Triple("K7M2PQ", 1, 21))) {
            try { sync.queueScore(code, hole, strokes); fail("$code $hole $strokes") } catch (e: ScoreOutboxException) { }
        }
        assertEquals(0, sync.pendingCount)
    }

    @Test fun theQueueSurvivesARestartThroughTheJsonFile() {
        val file = File.createTempFile("outbox", ".json").apply { deleteOnExit() }
        val fileStore = FileOutboxStore(file)
        val sync = SyncCoordinator(SpokaneApiClient("http://api.test", tokens.also { it.save(StoredSession("tokA", "golferA", "tenant1")) }, Script(mutableListOf(null))), fileStore) { now }
        sync.queueScore("K7M2PQ", 7, 5)
        val reloaded = FileOutboxStore(file).load()
        assertEquals(1, reloaded.count)
        assertEquals(PendingScorePost("K7M2PQ", 7, 5, null, "golferA", "tenant1", now, "http://api.test", possiblySent = true), reloaded.pending.single())
        file.writeText("not json")
        assertTrue(FileOutboxStore(file).load().isEmpty)
    }

    @Test fun outboxCapacityIsEnforced() {
        val box = ScoreOutbox()
        repeat(ScoreOutbox.CAPACITY) { i ->
            box.enqueue("K7M2PQ", 1 + i % 18, 4, golferId = "g$i", authorGolferId = "a", tenantId = "t", nowMillis = 1, serverUrl = "http://api.test")
        }
        try { box.enqueue("K7M2PQ", 1, 4, golferId = "extra", authorGolferId = "a", tenantId = "t", nowMillis = 1, serverUrl = "http://api.test"); fail() } catch (e: ScoreOutboxException) { }
        assertEquals(OutingCode.parse("K7M2PQ")!!.value, box.pending.first().outingCode)
    }

    /** A transport whose send waits on a latch, so a test can act while a score is on its way. */
    private class Gated(val reply: Pair<Int, String>) : HttpTransport {
        val started = java.util.concurrent.CountDownLatch(1)
        val release = java.util.concurrent.CountDownLatch(1)
        override fun send(request: HttpRequest): HttpResponse {
            started.countDown()
            check(release.await(10, java.util.concurrent.TimeUnit.SECONDS)) { "test never released the send" }
            return HttpResponse(reply.first, reply.second.toByteArray())
        }
    }

    @Test fun s2_4_aClearThatOverlapsAnInFlightSendIsRefusedAndTheScoreStaysSent() {
        val gate = Gated(200 to outingJson)
        val sync = SyncCoordinator(SpokaneApiClient("http://api.test", tokens.also { it.save(StoredSession("tokA", "golferA", "tenant1")) }, gate), store) { now }
        sync.enqueue("K7M2PQ", 3, 5)
        val sending = java.util.concurrent.Executors.newSingleThreadExecutor()
        try {
            val report = sending.submit<SyncCoordinator.Report> { sync.flush(force = true) }
            assertTrue(gate.started.await(10, java.util.concurrent.TimeUnit.SECONDS))
            // The request is on the wire: the clear must not pretend it can stop it.
            assertEquals(SyncCoordinator.CancelResult.ALREADY_SENT, sync.cancelQueued("K7M2PQ", 3))
            gate.release.countDown()
            assertEquals(1, report.get(10, java.util.concurrent.TimeUnit.SECONDS).sent)
            // After it landed it still cannot be removed.
            assertEquals(SyncCoordinator.CancelResult.ALREADY_SENT, sync.cancelQueued("K7M2PQ", 3))
        } finally {
            gate.release.countDown()
            sending.shutdownNow()
        }
    }

    @Test fun s2_4_aClearThatWinsBeforeTheSendKeepsTheScoreOffTheWire() {
        val script = Script(mutableListOf(200 to outingJson))
        val sync = setup(script)
        sync.enqueue("K7M2PQ", 3, 5)
        assertEquals(SyncCoordinator.CancelResult.CANCELLED, sync.cancelQueued("K7M2PQ", 3))
        val report = sync.flush(force = true)
        assertEquals(0, report.sent)
        assertTrue(script.requests.none { it.url.endsWith("/scores") })
        assertEquals(SyncCoordinator.CancelResult.NOTHING_WAITING, sync.cancelQueued("K7M2PQ", 3))
    }

    @Test fun s2_4_aSendThatNeverLeftThePhoneLeavesTheScoreCancellable() {
        val sync = SyncCoordinator(SpokaneApiClient("http://api.test", tokens.also { it.save(StoredSession("tokA", "golferA", "tenant1")) }, Failing(beforeSend = true)), store) { now }
        sync.queueScore("K7M2PQ", 3, 5)
        assertEquals(1, sync.pendingCount)
        assertEquals(SyncCoordinator.CancelResult.CANCELLED, sync.cancelQueued("K7M2PQ", 3))
    }

    @Test fun s2_4_aRejectedScoreLeavesNothingToCancel() {
        val sync = setup(Script(mutableListOf(err403)))
        sync.queueScore("K7M2PQ", 3, 5)
        assertEquals(SyncCoordinator.CancelResult.NOTHING_WAITING, sync.cancelQueued("K7M2PQ", 3))
    }

    @Test fun p2_aTimeoutAfterTheServerCommittedRefusesTheClear() {
        val sync = SyncCoordinator(SpokaneApiClient("http://api.test", tokens.also { it.save(StoredSession("tokA", "golferA", "tenant1")) }, Failing(beforeSend = false)), store) { now }
        sync.queueScore("K7M2PQ", 3, 5)
        assertEquals(1, sync.pendingCount) // still queued for a retry
        assertEquals(SyncCoordinator.CancelResult.ALREADY_SENT, sync.cancelQueued("K7M2PQ", 3))
        assertEquals(1, sync.pendingCount) // and nothing was removed
    }

    @Test fun p2_aServerErrorOrUnreadableAnswerAlsoRefusesTheClear() {
        for (reply in listOf(500 to "{}", 200 to "not json")) {
            val localStore = InMemoryOutboxStore()
            val session = InMemoryTokenStore().apply { save(StoredSession("tokA", "golferA", "tenant1")) }
            val sync = SyncCoordinator(SpokaneApiClient("http://api.test", session, Script(mutableListOf(reply))), localStore) { now }
            sync.queueScore("K7M2PQ", 3, 5)
            assertEquals(reply.toString(), SyncCoordinator.CancelResult.ALREADY_SENT, sync.cancelQueued("K7M2PQ", 3))
        }
    }

    @Test fun p2_aLaterRejectionOfTheRetryDoesNotErasePossiblySent() {
        val script = Script(mutableListOf(null, err403))
        val sync = setup(script)
        sync.queueScore("K7M2PQ", 3, 5)
        assertEquals(SyncCoordinator.CancelResult.ALREADY_SENT, sync.cancelQueued("K7M2PQ", 3))
        now += SyncBackoff.delayMillis(1) + 1
        val report = sync.flush()
        assertTrue(report.dropped.isEmpty()) // never silently dropped: the first attempt may have committed
        assertEquals(1, sync.pendingCount)
        assertEquals(SyncCoordinator.CancelResult.ALREADY_SENT, sync.cancelQueued("K7M2PQ", 3))
        assertEquals(1, sync.pendingCount)
    }

    @Test fun p2_aLaterSuccessfulRetryKeepsTheClearRefused() {
        val script = Script(mutableListOf(null, 200 to outingJson))
        val sync = setup(script)
        sync.queueScore("K7M2PQ", 3, 5)
        now += SyncBackoff.delayMillis(1) + 1
        assertEquals(1, sync.flush().sent)
        assertEquals(SyncCoordinator.CancelResult.ALREADY_SENT, sync.cancelQueued("K7M2PQ", 3))
    }

    @Test fun p1_aSecondCoordinatorNeverLosesScoresTheFirstWrites() {
        val gate = Gated(200 to outingJson)
        val session = InMemoryTokenStore().apply { save(StoredSession("tokA", "golferA", "tenant1")) }
        val old = SyncCoordinator(SpokaneApiClient("http://old.test", session, gate), store) { now }
        old.enqueue("K7M2PQ", 1, 4)
        val sending = java.util.concurrent.Executors.newSingleThreadExecutor()
        try {
            val report = sending.submit<SyncCoordinator.Report> { old.flush(force = true) }
            assertTrue(gate.started.await(10, java.util.concurrent.TimeUnit.SECONDS))
            // The address changes while the old send is still on the wire; a score is queued for the new server.
            val fresh = SyncCoordinator(SpokaneApiClient("http://new.test", session, Script(mutableListOf())), store) { now }
            fresh.enqueue("K7M2PQ", 2, 5)
            gate.release.countDown()
            assertEquals(1, report.get(10, java.util.concurrent.TimeUnit.SECONDS).sent)
            // The old send finished and removed only its own score.
            val saved = store.load().pending
            assertEquals(listOf(2), saved.map { it.hole })
            assertEquals("http://new.test", saved.single().serverUrl)
            assertEquals(1, fresh.pendingHere)
            assertEquals(1, old.pendingCount)
        } finally {
            gate.release.countDown()
            sending.shutdownNow()
        }
    }

    /** Replies in order; a null entry fails before anything was written, otherwise a (status, body) reply. */
    private class Steps(val steps: MutableList<Any>) : HttpTransport {
        override fun send(request: HttpRequest): HttpResponse {
            @Suppress("UNCHECKED_CAST")
            return when (val step = steps.removeAt(0)) {
                "timeout" -> throw TransportFailure("timeout", beforeSend = false)
                "refused" -> throw TransportFailure("refused", beforeSend = true)
                else -> (step as Pair<Int, String>).let { HttpResponse(it.first, it.second.toByteArray()) }
            }
        }
    }

    private fun fileCoordinator(file: File, transport: HttpTransport) =
        SyncCoordinator(SpokaneApiClient("http://api.test", tokens.also { it.save(StoredSession("tokA", "golferA", "tenant1")) }, transport), FileOutboxStore(file)) { now }

    @Test fun t1_possiblySentSurvivesARestartSoTheClearIsStillRefused() {
        val file = File.createTempFile("outbox", ".json").apply { deleteOnExit() }
        fileCoordinator(file, Steps(mutableListOf("timeout"))).queueScore("K7M2PQ", 3, 5)
        // A new process: a fresh store and coordinator read only what is on disk.
        val restarted = fileCoordinator(file, Steps(mutableListOf()))
        assertEquals(1, restarted.pendingCount)
        assertEquals(SyncCoordinator.CancelResult.ALREADY_SENT, restarted.cancelQueued("K7M2PQ", 3))
        assertEquals(1, restarted.pendingCount)
    }

    @Test fun t1_aScoreThatNeverLeftThePhoneIsStillCancellableAfterARestart() {
        val file = File.createTempFile("outbox", ".json").apply { deleteOnExit() }
        fileCoordinator(file, Steps(mutableListOf("refused"))).queueScore("K7M2PQ", 3, 5)
        assertEquals(false, FileOutboxStore(file).load().pending.single().possiblySent)
        val restarted = fileCoordinator(file, Steps(mutableListOf()))
        assertEquals(SyncCoordinator.CancelResult.CANCELLED, restarted.cancelQueued("K7M2PQ", 3))
    }

    @Test fun t1_theClaimIsOnDiskBeforeTheRequestLeavesThePhone() {
        val file = File.createTempFile("outbox", ".json").apply { deleteOnExit() }
        val gate = Gated(200 to outingJson)
        val sync = fileCoordinator(file, gate)
        sync.enqueue("K7M2PQ", 3, 5)
        assertEquals(false, FileOutboxStore(file).load().pending.single().possiblySent)
        val sending = java.util.concurrent.Executors.newSingleThreadExecutor()
        try {
            val report = sending.submit<SyncCoordinator.Report> { sync.flush(force = true) }
            assertTrue(gate.started.await(10, java.util.concurrent.TimeUnit.SECONDS))
            // The process could die here; what a restart would read already says the score may be on the server.
            assertEquals(true, FileOutboxStore(file).load().pending.single().possiblySent)
            gate.release.countDown()
            assertEquals(1, report.get(10, java.util.concurrent.TimeUnit.SECONDS).sent)
        } finally {
            gate.release.countDown()
            sending.shutdownNow()
        }
        assertTrue(FileOutboxStore(file).load().isEmpty)
    }

    @Test fun t1_anOldQueueFileWithoutTheFlagIsReadAsPossiblySent() {
        val file = File.createTempFile("outbox", ".json").apply { deleteOnExit() }
        file.writeText("""{"items":[{"outingCode":"K7M2PQ","hole":3,"strokes":5,"authorGolferId":"golferA","tenantId":"tenant1","queuedAtMillis":1,"serverUrl":"http://api.test"}]}""")
        val post = FileOutboxStore(file).load().pending.single()
        assertNull(post.possiblySent)
        assertTrue(post.maybeOnServer)
        assertEquals(SyncCoordinator.CancelResult.ALREADY_SENT, fileCoordinator(file, Steps(mutableListOf())).cancelQueued("K7M2PQ", 3))
    }

    @Test fun t2_aLaterPreSendFailureKeepsTheEarlierTimeoutsDoubt() {
        val file = File.createTempFile("outbox", ".json").apply { deleteOnExit() }
        val sync = fileCoordinator(file, Steps(mutableListOf("timeout", "refused")))
        sync.queueScore("K7M2PQ", 3, 5)
        now += SyncBackoff.delayMillis(1) + 1
        assertEquals(0, sync.flush().sent)
        assertEquals(SyncCoordinator.CancelResult.ALREADY_SENT, sync.cancelQueued("K7M2PQ", 3))
        assertEquals(true, FileOutboxStore(file).load().pending.single().possiblySent)
    }

    @Test fun t2_aLaterRejectionKeepsTheLocalScoreAndRefusesTheClearAfterARestart() {
        val file = File.createTempFile("outbox", ".json").apply { deleteOnExit() }
        val sync = fileCoordinator(file, Steps(mutableListOf("timeout", err403)))
        sync.queueScore("K7M2PQ", 3, 5)
        now += SyncBackoff.delayMillis(1) + 1
        assertTrue(sync.flush().dropped.isEmpty())
        val restarted = fileCoordinator(file, Steps(mutableListOf()))
        assertEquals(1, restarted.pendingCount)
        assertEquals(SyncCoordinator.CancelResult.ALREADY_SENT, restarted.cancelQueued("K7M2PQ", 3))
    }

    @Test fun t2_aRejectionOfAFirstAttemptStillDropsTheScore() {
        val sync = fileCoordinator(File.createTempFile("outbox", ".json").apply { deleteOnExit() }, Steps(mutableListOf(err403)))
        assertEquals(1, sync.queueScore("K7M2PQ", 3, 5).dropped.size)
        assertEquals(0, sync.pendingCount)
    }

    @Test fun t2_aNewerScoreForTheSameHoleInheritsTheDoubt() {
        val sync = fileCoordinator(File.createTempFile("outbox", ".json").apply { deleteOnExit() }, Steps(mutableListOf("timeout", "refused")))
        sync.queueScore("K7M2PQ", 3, 5)
        sync.queueScore("K7M2PQ", 3, 4) // replaces the waiting 5; the 5 may be on the server
        assertEquals(SyncCoordinator.CancelResult.ALREADY_SENT, sync.cancelQueued("K7M2PQ", 3))
    }
}
