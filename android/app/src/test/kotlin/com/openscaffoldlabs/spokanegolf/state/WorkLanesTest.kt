package com.openscaffoldlabs.spokanegolf.state

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors

/** S1: a score is always queued before the send that is meant to carry it. */
class WorkLanesTest {
    private val localLane = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    private val netLane = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
    private val controller = Harness().controller()
    private val lanes = WorkLanes(scope, localLane, netLane, controller)

    @After fun stop() { localLane.close(); netLane.close() }

    @Test fun s1_theSendWaitsForTheQueueingEvenWhenTheLocalLaneIsSlowAndTheNetworkLaneIsFree() = runBlocking {
        val order = CopyOnWriteArrayList<String>()
        repeat(20) {
            order.clear()
            lanes.localThenNet(
                change = { Thread.sleep(15); order += "queued" },
                send = { order += "sent" },
            ).join()
            assertEquals(listOf("queued", "sent"), order.toList())
        }
    }

    @Test fun s1_twoTapsKeepTheirOrderAndEachSendFollowsItsOwnQueueing() = runBlocking {
        val order = CopyOnWriteArrayList<String>()
        val first = lanes.localThenNet({ Thread.sleep(20); order += "queue1" }, { order += "send1" })
        val second = lanes.localThenNet({ order += "queue2" }, { order += "send2" })
        first.join(); second.join()
        assertEquals(listOf("queue1", "queue2"), order.filter { it.startsWith("queue") })
        assertEquals(true, order.indexOf("queue1") < order.indexOf("send1"))
        assertEquals(true, order.indexOf("queue2") < order.indexOf("send2"))
    }

    @Test fun s1_separateLaunchesCanSendBeforeTheyQueueWhichIsWhyTheyAreNotUsedForScores() = runBlocking {
        // Documents the old bug: two independent launches give no ordering between the lanes.
        val order = CopyOnWriteArrayList<String>()
        val a = lanes.local { Thread.sleep(50); order += "queued" }
        val b = lanes.net { order += "sent" }
        a.join(); b.join()
        assertEquals(listOf("sent", "queued"), order.toList())
    }
}
