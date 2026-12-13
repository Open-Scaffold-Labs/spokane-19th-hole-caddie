package com.openscaffoldlabs.spokanegolf.voice

import com.openscaffoldlabs.spokanegolf.core.journal.JournalKind
import com.openscaffoldlabs.spokanegolf.core.journal.ShotJournal
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceScoreUndoTest {
    private fun controller(host: VoiceHost) = VoiceCaddieController(host) { false }

    private fun VoiceCaddieController.log(phrase: String) { submit(phrase); commitDraft() }

    @Test fun f1_twoQuickVoiceScoresUndoBackThroughTheCommittedValues() {
        val host = FakeVoiceHost().apply { scores[3] = 4; deferScores = true }
        val c = controller(host)
        c.log("hole 3 I made a five")
        c.log("hole 3 I made a six")
        assertEquals("only one write at a time", 1, host.pendingWrites.size)
        host.completeNextWrite()
        assertEquals(1, host.pendingWrites.size)
        host.completeNextWrite()
        assertEquals(6, host.scores[3])
        assertEquals(listOf(4, 5), host.journal.activeEntries().map { it.beforeStrokes })

        c.submit("undo"); host.completeNextWrite()
        assertEquals(5, host.scores[3])
        c.submit("undo"); host.completeNextWrite()
        assertEquals(4, host.scores[3])
        assertEquals("Undone.", c.statusLine)
    }

    @Test fun f1_theReplyAndJournalWaitForTheWrite() {
        val host = FakeVoiceHost().apply { deferScores = true }
        val c = controller(host)
        c.log("hole 3 I made a five")
        assertTrue(host.journal.isEmpty)
        assertEquals(null, c.lastReply)
        host.completeNextWrite()
        assertEquals("Hole 3: 5 logged.", c.lastReply?.text)
        assertEquals(1, host.journal.activeEntries().size)
    }

    @Test fun f1_undoOfAScoreTheGroupAlreadyHasIsNotMarkedUndoneOrSaidUndone() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.log("hole 3 I made a five")
        host.refuseClears = true
        c.submit("undo")
        assertEquals(5, host.scores[3])
        assertEquals("still active, not undone", 1, host.journal.activeEntries().size)
        assertEquals(FakeVoiceHost.SHARED_REFUSAL, c.lastReply?.text)
        assertFalse(c.statusLine.contains("Undone"))
        host.refuseClears = false
        c.submit("undo")
        assertEquals(null, host.scores[3])
        assertEquals("Undone.", c.statusLine)
    }

    @Test fun f1_redoOfAScoreOnlyRestoresWhenTheWriteApplied() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.log("hole 3 I made a five")
        c.submit("undo")
        c.submit("redo")
        assertEquals(5, host.scores[3])
        assertEquals(1, host.journal.activeEntries().size)
    }

    @Test fun g1_aNoteSaidAfterAPendingScoreIsJournaledAfterItAndUndoReversesTheNoteFirst() {
        val host = FakeVoiceHost().apply { deferScores = true }
        val c = controller(host)
        c.log("hole 3 I made a five")
        c.log("note: pin was back left")
        assertTrue("nothing written yet", host.journal.isEmpty)
        host.completeNextWrite()
        assertEquals(listOf(JournalKind.SCORE, JournalKind.NOTE), host.journal.activeEntries().map { it.kind })
        c.submit("undo")
        assertEquals(listOf(JournalKind.SCORE), host.journal.activeEntries().map { it.kind })
        assertEquals(5, host.scores[3])
    }

    @Test fun g2_undoOfAScoreAcrossANewRoundTouchesNothingAndDoesNotThrow() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.log("hole 3 I made a five")
        host.deferScores = true
        c.submit("undo")
        host.journal = ShotJournal() // new round clears the journal while the write is pending
        host.completeNextWrite()
        assertTrue(host.journal.isEmpty)
        assertEquals(VoiceCaddieController.ROUND_CHANGED, c.lastReply?.text)
        assertFalse(c.statusLine.contains("Undone"))
    }

    @Test fun g2_redoOfAScoreAcrossANewRoundDoesNotRestoreTheOldJournal() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.log("hole 3 I made a five")
        c.submit("undo")
        host.deferScores = true
        c.submit("redo")
        host.journal = ShotJournal()
        host.completeNextWrite()
        assertTrue(host.journal.isEmpty)
        assertEquals(VoiceCaddieController.ROUND_CHANGED, c.lastReply?.text)
    }

    @Test fun s23_aScoreIssuedInRoundAAndWrittenAfterASwitchWritesNothingToRoundB() {
        val host = FakeVoiceHost().apply { deferScores = true }
        val c = controller(host)
        c.log("hole 3 I made a five")
        host.roundGeneration += 1 // new round or course switch before the write lands
        host.journal = ShotJournal()
        host.completeNextWrite()
        assertTrue("nothing written into the new round", host.scores.isEmpty())
        assertTrue(host.journal.isEmpty)
        assertEquals(VoiceCaddieController.ROUND_CHANGED, c.lastReply?.text)
    }

    @Test fun s23_undoAndRedoInFlightAcrossARoundChangeWriteNothing() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.log("hole 3 I made a five")
        host.deferScores = true
        c.submit("undo")
        host.roundGeneration += 1
        host.completeNextWrite()
        assertEquals("the new round keeps its own state", 5, host.scores[3])
        assertEquals(VoiceCaddieController.ROUND_CHANGED, c.lastReply?.text)

        val other = FakeVoiceHost()
        val c2 = controller(other)
        c2.log("hole 3 I made a five")
        c2.submit("undo")
        other.deferScores = true
        c2.submit("redo")
        other.roundGeneration += 1
        other.completeNextWrite()
        assertTrue(other.scores.isEmpty())
        assertEquals(VoiceCaddieController.ROUND_CHANGED, c2.lastReply?.text)
    }
}
