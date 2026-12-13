package com.openscaffoldlabs.spokanegolf.voice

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
}
