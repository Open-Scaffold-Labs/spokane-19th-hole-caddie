package com.openscaffoldlabs.spokanegolf.core.api

import com.openscaffoldlabs.spokanegolf.core.TestPaths
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Review round 3, finding (d): an accepted score is remembered in the queue file until a saved outing view shows it. */
class DeliveredRecordTest {
    private val outingJson = TestPaths.repoFile("server/tests/fixtures/outing-view.json").readText()
    private val tokens = InMemoryTokenStore().apply { save(StoredSession("tokA", "golferA", "tenant1")) }
    private var now = 1_000_000L

    private class Steps(val steps: MutableList<Any>) : HttpTransport {
        override fun send(request: HttpRequest): HttpResponse {
            @Suppress("UNCHECKED_CAST")
            return when (val step = steps.removeAt(0)) {
                "refused" -> throw TransportFailure("refused", beforeSend = true)
                else -> (step as Pair<Int, String>).let { HttpResponse(it.first, it.second.toByteArray()) }
            }
        }
    }

    private fun file() = File.createTempFile("outbox", ".json").apply { deleteOnExit() }

    /** A new process: a fresh store and coordinator that read only what is on disk. */
    private fun process(file: File, vararg steps: Any) =
        SyncCoordinator(SpokaneApiClient("http://api.test", tokens, Steps(steps.toMutableList())), FileOutboxStore(file)) { now }

    private fun onDisk(file: File) = FileOutboxStore(file).load()

    private fun viewWith(base: OutingView, hole: Int, strokes: Int) =
        base.copy(scores = base.scores + OutingScore("golferA", hole, strokes, "golferA", "2026-01-01T00:00:00Z"))

    @Test fun d_aCrashBetweenDequeueAndViewSaveStillRefusesTheClearAfterReload() {
        val f = file()
        val report = process(f, 200 to outingJson).queueScore("K7M2PQ", 3, 5)
        assertEquals(1, report.sent)
        // The process dies here: the returned view was never saved and settleDelivered never ran.
        val disk = onDisk(f)
        assertTrue(disk.isEmpty)
        assertEquals(listOf(3 to 5), disk.deliveredScores.map { it.hole to it.strokes })
        val restarted = process(f)
        assertEquals(0, restarted.pendingCount)
        assertEquals(SyncCoordinator.CancelResult.ALREADY_SENT, restarted.cancelQueued("K7M2PQ", 3))
        // A hole the server never had is still clearable (nothing to cancel).
        assertEquals(SyncCoordinator.CancelResult.NOTHING_WAITING, restarted.cancelQueued("K7M2PQ", 4))
    }

    @Test fun d_theRecordIsForgottenOnlyOnceASavedViewProvesTheScore() {
        val f = file()
        val base = process(f, 200 to outingJson).queueScore("K7M2PQ", 3, 5).latestView!!
        val restarted = process(f)
        restarted.settleDelivered(viewWith(base, 3, 4)) // a different number for that hole proves nothing
        assertEquals(1, onDisk(f).deliveredScores.size)
        restarted.settleDelivered(viewWith(base, 7, 5)) // another hole proves nothing
        assertEquals(1, onDisk(f).deliveredScores.size)
        restarted.settleDelivered(viewWith(base, 3, 5))
        assertTrue(onDisk(f).deliveredScores.isEmpty())
        assertEquals(SyncCoordinator.CancelResult.NOTHING_WAITING, process(f).cancelQueued("K7M2PQ", 3))
    }

    @Test fun d_aDeliveredRecordSupersededByANewerLocalEditPassesItsDoubtToTheNewScore() {
        val f = file()
        val base = process(f, 200 to outingJson).queueScore("K7M2PQ", 3, 5).latestView!!
        val restarted = process(f, 200 to outingJson)
        restarted.enqueue("K7M2PQ", 3, 6)
        val disk = onDisk(f)
        assertTrue(disk.deliveredScores.isEmpty()) // superseded: the queued entry carries the record now
        assertEquals(true, disk.pending.single().possiblySent)
        assertEquals(SyncCoordinator.CancelResult.ALREADY_SENT, process(f).cancelQueued("K7M2PQ", 3))

        // Once the newer score is accepted, the record is for the newer number, so the old number's view does not settle it.
        now += 10 * 60_000
        assertEquals(1, restarted.flush(force = true).sent)
        assertEquals(listOf(6), onDisk(f).deliveredScores.map { it.strokes })
        restarted.settleDelivered(viewWith(base, 3, 5))
        assertEquals(1, onDisk(f).deliveredScores.size)
        restarted.settleDelivered(viewWith(base, 3, 6))
        assertTrue(onDisk(f).deliveredScores.isEmpty())
    }

    @Test fun d_afterARestartANewScoreForADeliveredHoleCannotBeClearedWhileTheServerKeepsTheOldOne() {
        val f = file()
        process(f, 200 to outingJson).queueScore("K7M2PQ", 3, 5)
        val restarted = process(f, "refused")
        restarted.queueScore("K7M2PQ", 3, 6) // offline: waits in the queue
        assertEquals(1, restarted.pendingCount)
        assertEquals(SyncCoordinator.CancelResult.ALREADY_SENT, restarted.cancelQueued("K7M2PQ", 3))
        assertEquals(1, restarted.pendingCount)
    }

    @Test fun d_aQueueFileFromBeforeDeliveryRecordsStillLoads() {
        val f = file()
        f.writeText("""{"items":[{"outingCode":"K7M2PQ","hole":3,"strokes":5,"authorGolferId":"golferA","tenantId":"tenant1","queuedAtMillis":1,"serverUrl":"http://api.test","possiblySent":false}]}""")
        val box = onDisk(f)
        assertEquals(1, box.count)
        assertTrue(box.deliveredScores.isEmpty())
        assertEquals(SyncCoordinator.CancelResult.CANCELLED, process(f).cancelQueued("K7M2PQ", 3))
    }

    @Test fun d_signingOutForgetsThatGolfersDeliveryRecords() {
        val f = file()
        val sync = process(f, 200 to outingJson, 200 to """{"schemaVersion":1,"data":{"signedOut":true}}""")
        sync.queueScore("K7M2PQ", 3, 5)
        sync.signOut()
        assertTrue(onDisk(f).deliveredScores.isEmpty())
    }
}
