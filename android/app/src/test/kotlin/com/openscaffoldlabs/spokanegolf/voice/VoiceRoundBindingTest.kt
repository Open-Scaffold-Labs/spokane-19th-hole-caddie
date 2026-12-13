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

    @Test fun b_aRoundChangeBetweenTheScoreCallbackAndTheJournalSaveLeavesTheNewJournalAlone() {
        val host = FakeVoiceHost().apply { deferJournal = true }
        val c = controller(host)
        c.submit("hole 3 I made a five")
        c.commitDraft()
        assertEquals("the score write itself landed", 5, host.scores[3])
        assertEquals(1, host.pendingCommits.size)
        host.roundGeneration += 1 // the round is replaced after the callback ran and before the save
        host.completeNextCommit()
        assertTrue("old score not staged into the new round", host.journal.isEmpty)
        assertEquals(changed, c.lastReply?.text)
    }

    @Test fun b_aRoundChangeBeforeAJournalCommandSavesLeavesTheNewJournalAlone() {
        val host = FakeVoiceHost().apply { deferJournal = true }
        val c = controller(host)
        c.submit("driver 250 yards"); c.commitDraft()
        host.roundGeneration += 1
        host.completeNextCommit()
        assertTrue(host.journal.isEmpty)
        assertEquals(changed, c.lastReply?.text)

        c.submit("note: pin was tucked"); c.commitDraft()
        host.roundGeneration += 1
        host.completeNextCommit()
        assertTrue(host.journal.isEmpty)
        assertEquals(changed, c.lastReply?.text)
    }

    @Test fun b_aRoundChangeBeforeUndoOrRedoSavesLeavesTheNewJournalAlone() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("hole 3 I made a five"); c.commitDraft()
        val kept = host.journal
        host.deferJournal = true
        c.submit("undo")
        host.roundGeneration += 1
        host.completeNextCommit()
        assertEquals("undo did not touch the new round's journal", kept, host.journal)
        assertEquals(changed, c.lastReply?.text)

        val other = FakeVoiceHost()
        val c2 = controller(other)
        c2.submit("hole 3 I made a five"); c2.commitDraft()
        c2.submit("undo")
        val undone = other.journal
        other.deferJournal = true
        c2.submit("redo")
        other.roundGeneration += 1
        other.completeNextCommit()
        assertEquals("redo did not touch the new round's journal", undone, other.journal)
        assertEquals(changed, c2.lastReply?.text)
    }
}
