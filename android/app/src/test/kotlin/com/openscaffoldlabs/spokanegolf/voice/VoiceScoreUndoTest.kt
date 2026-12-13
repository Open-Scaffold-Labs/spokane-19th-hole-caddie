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

    private fun FakeVoiceHost.newRound() { roundGeneration += 1; journal = ShotJournal(); scores.clear() }

    @Test fun q1_aScoreWrittenThenARoundChangeBeforeTheCallbackNeverReachesTheNewJournal() {
        val host = FakeVoiceHost().apply { scores[3] = 4 }
        val c = controller(host)
        // Complete the write itself, but hold the app's completion callback until the round has changed.
        var held: (() -> Unit)? = null
        val inner = host
        val late = object : VoiceHost by inner {
            override fun setScore(hole: Int, strokes: Int?, roundGeneration: Long, done: (ScoreResult) -> Unit) =
                inner.setScore(hole, strokes, roundGeneration) { r -> held = { done(r) } }
        }
        val lc = controller(late)
        lc.log("hole 3 I made a five")
        assertEquals(5, host.scores[3])
        host.newRound()
        held!!.invoke()
        assertTrue("old score is not appended to the new round", host.journal.isEmpty)
        assertEquals(VoiceCaddieController.ROUND_CHANGED, lc.lastReply?.text)
        lc.submit("undo")
        assertTrue(host.scores.isEmpty())
        assertTrue(host.journal.isEmpty)
        assertEquals(c.statusLine, VoiceCaddieController.IDLE_STATUS)
    }

    @Test fun q2_aShotAndANoteQueuedBehindAScoreAreDroppedAfterARoundChange() {
        val host = FakeVoiceHost().apply { deferScores = true }
        val c = controller(host)
        c.log("hole 3 I made a five")
        c.log("note: pin was tucked")
        c.log("driver 250 yards")
        assertEquals(1, host.pendingWrites.size)
        host.newRound()
        host.completeNextWrite()
        assertTrue("nothing from the old round lands in the new journal", host.journal.isEmpty)
        assertEquals(VoiceCaddieController.ROUND_CHANGED, c.lastReply?.text)
    }

    @Test fun q2_aQueuedEditLastClubIsDroppedAfterARoundChange() {
        val host = FakeVoiceHost().apply { deferScores = true }
        val c = controller(host)
        c.log("hole 3 I made a five")
        c.log("change club to seven iron")
        host.newRound()
        host.journal = host.journal.appendShot(com.openscaffoldlabs.spokanegolf.core.voice.ShotDraft(3, com.openscaffoldlabs.spokanegolf.core.Club.DRIVER), 1L).journal
        host.completeNextWrite()
        assertEquals("the new round's shot is not edited", 1, host.journal.entries.size)
        assertEquals(VoiceCaddieController.ROUND_CHANGED, c.lastReply?.text)
    }

    @Test fun q2_aQueuedUndoDoesNotTouchANonScoreEntryOfTheNewRound() {
        val host = FakeVoiceHost().apply { deferScores = true }
        val c = controller(host)
        c.log("hole 3 I made a five")
        c.submit("undo")
        host.newRound()
        val shot = com.openscaffoldlabs.spokanegolf.core.voice.ShotDraft(3, com.openscaffoldlabs.spokanegolf.core.Club.DRIVER)
        host.journal = host.journal.appendNote(3, "new round note", 1L).journal.appendShot(shot, 2L).journal
        host.completeNextWrite()
        assertEquals(2, host.journal.activeEntries().size)
        assertEquals(VoiceCaddieController.ROUND_CHANGED, c.lastReply?.text)
    }

    @Test fun q2_aQueuedRedoDoesNotRestoreAnythingInTheNewRound() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.log("note: first")
        host.deferScores = true
        c.log("hole 3 I made a five")
        c.submit("undo")
        c.submit("undo")
        c.submit("redo")
        host.newRound()
        host.journal = host.journal.appendNote(3, "n", 1L).journal.let { it.undoLast(2L)!!.journal }
        while (host.pendingWrites.isNotEmpty()) host.completeNextWrite()
        assertEquals("the new round's undone note stays undone", 0, host.journal.activeEntries().size)
        assertEquals(VoiceCaddieController.ROUND_CHANGED, c.lastReply?.text)
    }
}
