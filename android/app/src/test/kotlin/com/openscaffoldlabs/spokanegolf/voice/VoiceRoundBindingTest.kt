package com.openscaffoldlabs.spokanegolf.voice

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceRoundBindingTest {
    private fun controller(host: VoiceHost) = VoiceCaddieController(host) { false }

    private val changed = VoiceCaddieController.ROUND_CHANGED

    @Test fun a_aScoreStagedBeforeARoundChangeIsDroppedAtCommit() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("hole 3 I made a five")
        host.roundGeneration += 1
        c.commitDraft()
        assertTrue("nothing lands in the new round", host.scores.isEmpty())
        assertTrue(host.journal.isEmpty)
        assertEquals(changed, c.lastReply?.text)
        assertEquals(null, c.draft)
    }

    @Test fun a_aScoreStagedBeforeARoundChangeIsDroppedByAutoCommit() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("hole 3 I made a five")
        val id = c.draft!!.id
        assertTrue(c.draft!!.autoCommits)
        host.roundGeneration += 1
        c.autoCommit(id)
        assertTrue(host.scores.isEmpty())
        assertTrue(host.journal.isEmpty)
        assertEquals(changed, c.lastReply?.text)
    }

    @Test fun a_aShotAndANoteStagedBeforeARoundChangeAreDroppedAtCommit() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("driver 250 yards")
        host.roundGeneration += 1
        c.commitDraft()
        assertTrue(host.journal.isEmpty)
        assertEquals(changed, c.lastReply?.text)

        c.submit("note: pin was tucked")
        host.roundGeneration += 1
        c.commitDraft()
        assertTrue(host.journal.isEmpty)
        assertEquals(changed, c.lastReply?.text)
    }

    @Test fun a_aDraftStagedAfterTheRoundChangeCommitsNormally() {
        val host = FakeVoiceHost()
        val c = controller(host)
        host.roundGeneration += 1
        c.submit("hole 3 I made a five")
        c.commitDraft()
        assertEquals(5, host.scores[3])
        assertEquals(1, host.journal.activeEntries().size)
    }
}
