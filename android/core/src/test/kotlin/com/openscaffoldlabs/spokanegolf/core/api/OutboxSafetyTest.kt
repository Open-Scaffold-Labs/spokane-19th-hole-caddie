package com.openscaffoldlabs.spokanegolf.core.api

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.nio.file.Files

/** M3 (an unreadable queue is never overwritten) and S3 (every queued score is bound to its server). */
class OutboxSafetyTest {
    private val outingJson = com.openscaffoldlabs.spokanegolf.core.TestPaths.repoFile("server/tests/fixtures/outing-view.json").readText()
    private val dir = Files.createTempDirectory("outbox-safety").toFile().apply { deleteOnExit() }
    private val file = File(dir, "score-outbox.json")

    private fun sampleBox(server: String = "http://api.test") = ScoreOutbox().apply {
        enqueue("K7M2PQ", 3, 5, authorGolferId = "golferA", tenantId = "tenant1", nowMillis = 7, serverUrl = server)
    }

    private fun corruptCopies() = dir.listFiles().orEmpty().filter { ".corrupt-" in it.name }

    // ---- M3 ----------------------------------------------------------------------------------------------------------

    @Test fun m3_anUndecodableQueueIsMovedAsideNotOverwritten() {
        file.writeText("{ this is not json")
        val store = FileOutboxStore(file) { 1234L }
        assertTrue(store.load().isEmpty)
        assertNotNull(store.problem)
        val kept = corruptCopies().single()
        assertEquals("score-outbox.json.corrupt-1234", kept.name)
        assertEquals("{ this is not json", kept.readText())
        // A later save starts a fresh queue but cannot touch the preserved copy.
        store.save(sampleBox())
        assertEquals("{ this is not json", kept.readText())
        assertEquals(1, FileOutboxStore(file).load().count)
    }

    @Test fun m3_anUnreadableQueueIsLeftInPlaceAndSavingIsRefused() {
        FileOutboxStore(file).save(sampleBox())
        val original = file.readText()
        file.delete(); file.mkdir() // reading a directory as a file fails with an IOException, like a storage error
        File(file, "keep").writeText("x")
        val store = FileOutboxStore(file)
        assertTrue(store.load().isEmpty)
        assertNotNull(store.problem)
        try { store.save(sampleBox("http://other.test")); fail("must not overwrite") } catch (e: ScoreOutboxException) { }
        assertTrue(file.isDirectory)
        assertTrue(corruptCopies().isEmpty())
        file.listFiles()!!.forEach { it.delete() }; file.delete()
        file.writeText(original)
        assertEquals(1, store.load().count) // readable again: loads, and saving works
        assertNull(store.problem)
    }

    @Test fun m3_theCoordinatorQueuesNothingWhenTheQueueCannotBeStoredAndKeepsMemoryInStep() {
        val tokens = InMemoryTokenStore().apply { save(StoredSession("tokA", "golferA", "tenant1")) }
        val failing = object : OutboxStore {
            var fail = false
            var saved = ScoreOutbox()
            override fun load() = ScoreOutbox()
            override fun save(outbox: ScoreOutbox) { if (fail) throw ScoreOutboxException("disk"); saved = ScoreOutbox(outbox.pending.toMutableList()) }
        }
        val transport = object : HttpTransport { override fun send(request: HttpRequest): HttpResponse = throw TransportFailure("down") }
        val sync = SyncCoordinator(SpokaneApiClient("http://api.test", tokens, transport), failing) { 1L }
        assertTrue(sync.enqueue("K7M2PQ", 1, 4))
        failing.fail = true
        try { sync.enqueue("K7M2PQ", 2, 4); fail() } catch (e: ScoreOutboxException) { }
        assertEquals(1, sync.pendingCount)
    }

    @Test fun m3_savingReplacesTheOldFileAtomicallyAndLeavesNoTempFile() {
        val store = FileOutboxStore(file)
        store.save(sampleBox())
        store.save(sampleBox().also { it.enqueue("K7M2PQ", 4, 4, authorGolferId = "golferA", tenantId = "tenant1", nowMillis = 8, serverUrl = "http://api.test") })
        assertEquals(2, FileOutboxStore(file).load().count)
        assertFalse(File(dir, "score-outbox.json.tmp").exists())
    }

    // ---- S3 ----------------------------------------------------------------------------------------------------------

    private class Script : HttpTransport {
        val requests = mutableListOf<HttpRequest>()
        var down = false
        override fun send(request: HttpRequest): HttpResponse {
            requests += request
            if (down) throw TransportFailure("down")
            return HttpResponse(200, TestOutingBody.text.toByteArray())
        }
    }

    private object TestOutingBody { lateinit var text: String }

    @Test fun s3_anEntryIsOnlySentToTheServerItWasEnteredFor() {
        TestOutingBody.text = outingJson
        val store = InMemoryOutboxStore()
        val tokens = InMemoryTokenStore().apply { save(StoredSession("tokA", "golferA", "tenant1")) }
        val oldServer = Script().apply { down = true }
        SyncCoordinator(SpokaneApiClient("https://old.example.org", tokens, oldServer), store) { 1L }.queueScore("K7M2PQ", 1, 4)
        assertEquals(1, store.load().count)

        // The URL changes; the same golfer and tenant ids sign in on the new server.
        val newServer = Script()
        val sync = SyncCoordinator(SpokaneApiClient("https://new.example.org", tokens, newServer), store) { 1L }
        val report = sync.flush(force = true)
        assertEquals(0, report.sent)
        assertTrue(report.dropped.isEmpty())
        assertTrue(newServer.requests.none { it.url.endsWith("/scores") })
        assertEquals(1, sync.pendingCount) // not dropped
        assertEquals(1, sync.heldElsewhere)
        assertEquals(0, sync.pendingHere)

        // A new score on the new server goes only there, and the old one is still held.
        sync.queueScore("K7M2PQ", 2, 5)
        assertEquals(1, newServer.requests.count { it.url.endsWith("/scores") })
        assertEquals(1, sync.heldElsewhere)

        // Using the old address again releases the old entry to the old server only.
        oldServer.down = false
        val back = SyncCoordinator(SpokaneApiClient("HTTPS://Old.Example.org/", tokens, oldServer), store) { 1L }
        assertEquals(1, back.flush(force = true).sent)
        assertEquals(0, back.heldElsewhere)
    }

    @Test fun s3_anEntryFromAnOlderVersionHasNoServerAndIsKeptButNeverSent() {
        TestOutingBody.text = outingJson
        val legacy = """{"items":[{"outingCode":"K7M2PQ","hole":1,"strokes":4,"authorGolferId":"golferA","tenantId":"tenant1","queuedAtMillis":5}]}"""
        file.writeText(legacy)
        val loaded = FileOutboxStore(file).load()
        assertEquals(1, loaded.count)
        assertNull(loaded.pending.single().serverUrl)
        val store = FileOutboxStore(file)
        val tokens = InMemoryTokenStore().apply { save(StoredSession("tokA", "golferA", "tenant1")) }
        val server = Script()
        val sync = SyncCoordinator(SpokaneApiClient("https://api.example.org", tokens, server), store) { 1L }
        val report = sync.flush(force = true)
        assertEquals(0, report.sent)
        assertTrue(server.requests.none { it.url.endsWith("/scores") })
        assertEquals(1, sync.heldElsewhere)
        assertEquals(1, FileOutboxStore(file).load().count)
    }

    @Test fun s3_aNewerScoreOnlyReplacesAWaitingScoreForTheSameServer() {
        val box = sampleBox("http://a.test")
        box.enqueue("K7M2PQ", 3, 6, authorGolferId = "golferA", tenantId = "tenant1", nowMillis = 9, serverUrl = "http://b.test")
        assertEquals(2, box.count)
    }

    @Test fun s3_signOutOnlyDiscardsScoresForTheCurrentServer() {
        val store = InMemoryOutboxStore(sampleBox("https://old.example.org"))
        val tokens = InMemoryTokenStore().apply { save(StoredSession("tokA", "golferA", "tenant1")) }
        val sync = SyncCoordinator(SpokaneApiClient("https://new.example.org", tokens, Script().apply { down = true }), store) { 1L }
        assertEquals(0, sync.signOut().discardedScores)
        assertEquals(1, store.load().count)
    }

    @Test fun baseUrlsAreComparedByTheirNormalizedSpelling() {
        assertEquals("https://golf.example.org", ApiBaseUrl.normalized(" HTTPS://Golf.Example.ORG/ "))
        assertEquals("http://10.0.2.2:8080/Api", ApiBaseUrl.normalized("http://10.0.2.2:8080/Api/"))
    }
}
