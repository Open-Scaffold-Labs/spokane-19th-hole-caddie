package com.openscaffoldlabs.spokanegolf.core.journal

import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.voice.LieType
import com.openscaffoldlabs.spokanegolf.core.voice.MissDirection
import com.openscaffoldlabs.spokanegolf.core.voice.ShotDraft
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mirrors the iPhone ShotJournalTests that apply to a one-round journal without stored transcripts. */
class ShotJournalTest {
    private fun at(s: Long) = 1_800_000_000_000L + s * 1000

    private fun ShotJournal.shot(s: ShotDraft, t: Long) = appendShot(s, at(t)).journal
    private fun ShotJournal.undo(t: Long) = undoLast(at(t))!!.journal
    private fun ShotJournal.clubs() = activeShots().map { it.club }

    @Test fun appendKeepsEveryEntryInOrder() {
        var j = ShotJournal()
        j = j.shot(ShotDraft(1, Club.DRIVER, shotLengthYards = 250), 0)
        j = j.appendNote(1, "windy", at(1)).journal
        j = j.appendScore(1, null, 4, at(2)).journal
        assertEquals(3, j.entries.size)
        assertEquals(listOf(JournalKind.SHOT, JournalKind.NOTE, JournalKind.SCORE), j.entries.map { it.kind })
        assertEquals(listOf("windy"), j.activeNotes(1))
    }

    @Test fun undoAppendsReversalAndKeepsTheOriginal() {
        val first = ShotJournal().appendShot(ShotDraft(1, Club.DRIVER), at(0))
        val undone = first.journal.undoLast(at(1))!!
        assertEquals(first.entry.id, undone.entry.id)
        assertEquals("undo appends; nothing is deleted", 2, undone.journal.entries.size)
        assertTrue(undone.journal.activeShots().isEmpty())
        assertTrue(undone.journal.isUndone(first.entry.id))
        val reversal = undone.journal.entries.last()
        assertEquals(JournalKind.VOIDED, reversal.kind)
        assertEquals(first.entry.id, reversal.targetId)
    }

    @Test fun undoWalksBackwardThroughTheHole() {
        var j = ShotJournal()
        j = j.shot(ShotDraft(2, Club.DRIVER), 0).shot(ShotDraft(2, Club.IRON7), 1).shot(ShotDraft(2, Club.PUTTER), 2)
        j = j.undo(3)
        assertEquals(listOf(Club.DRIVER, Club.IRON7), j.clubs())
        j = j.undo(4)
        assertEquals(listOf(Club.DRIVER), j.clubs())
        j = j.undo(5)
        assertNull("nothing left to undo", j.undoLast(at(6)))
        assertEquals(3 + 3, j.entries.size)
    }

    @Test fun redoRestoresLastUndone() {
        var j = ShotJournal().shot(ShotDraft(1, Club.DRIVER), 0).shot(ShotDraft(1, Club.IRON7), 1)
        j = j.undo(2)
        assertEquals(1, j.activeShots().size)
        val restored = j.redoLast(at(3))
        assertNotNull(restored)
        assertEquals(listOf(Club.DRIVER, Club.IRON7), restored!!.journal.clubs())
        assertNull("nothing left to redo", restored.journal.redoLast(at(4)))
    }

    @Test fun redoIsOnlyOfferedUntilSomethingNewIsLogged() {
        var j = ShotJournal().shot(ShotDraft(1, Club.DRIVER), 0)
        j = j.undo(1).shot(ShotDraft(1, Club.IRON5), 2)
        assertNull(j.redoLast(at(3)))
        assertEquals(listOf(Club.IRON5), j.clubs())
    }

    @Test fun undoneScoreChangeIsTheLastActiveEntryNoMore() {
        var j = ShotJournal().appendScore(4, null, 5, at(0)).journal.appendScore(4, 5, 6, at(1)).journal
        val change = j.undoLast(at(2))!!
        assertEquals(6, change.entry.afterStrokes)
        assertEquals(5, change.entry.beforeStrokes)
        j = change.journal.undoLast(at(3))!!.journal
        assertTrue(j.activeEntries().isEmpty())
    }

    @Test fun derivedStateExcludesUndoneEntriesAndCountsPenalties() {
        var j = ShotJournal()
        j = j.shot(ShotDraft(3, Club.DRIVER), 0)
        j = j.shot(ShotDraft(3, Club.IRON8, resultLie = LieType.HAZARD, penaltyStrokes = 1), 1)
        j = j.shot(ShotDraft(4, Club.DRIVER), 2)
        assertEquals(3, j.derivedStrokes(3))
        j = j.undo(3).undo(4)
        assertEquals(1, j.derivedStrokes(3))
        assertEquals(0, j.activeShots(4).size)
    }

    @Test fun editLastClubUndoesTheOldShotAndAppendsACorrectedOne() {
        var j = ShotJournal().shot(ShotDraft(5, Club.IRON7, yardsToPinBefore = 150, miss = MissDirection.SHORT_RIGHT), 0)
        val edited = j.editLastShotClub(Club.IRON8, at(1))!!
        j = edited.journal
        assertEquals(listOf(Club.IRON8), j.clubs())
        assertEquals("both the old and the corrected shot stay in the journal", 3, j.entries.size)
        val corrected = j.activeShots().single()
        assertEquals(150, corrected.yardsToPinBefore)
        assertEquals(MissDirection.SHORT_RIGHT, corrected.miss)
    }

    @Test fun editLastClubChangesTheShotEvenWhenANoteCameAfterIt() {
        val j = ShotJournal().shot(ShotDraft(5, Club.IRON7), 0).appendNote(5, "pulled it", at(1)).journal
        val edited = j.editLastShotClub(Club.IRON6, at(2))!!.journal
        assertEquals(listOf(Club.IRON6), edited.clubs())
        assertEquals(listOf("pulled it"), edited.activeNotes(5))
    }

    @Test fun editLastClubWithNoShotChangesNothing() {
        assertNull(ShotJournal().editLastShotClub(Club.IRON8, at(0)))
        val onlyNote = ShotJournal().appendNote(1, "x", at(0)).journal
        assertNull(onlyNote.editLastShotClub(Club.IRON8, at(1)))
    }

    @Test fun editedShotCanBeUndoneBackToNothingThenRedoneIsRefused() {
        val j = ShotJournal().shot(ShotDraft(5, Club.IRON7), 0).editLastShotClub(Club.IRON8, at(1))!!.journal
        assertNull("a new shot was logged after the void, so redo is not offered", j.redoLast(at(2)))
        val undone = j.undo(2)
        assertTrue(undone.activeShots().isEmpty())
    }

    @Test fun codableRoundTripKeepsUndoState() {
        var j = ShotJournal().shot(ShotDraft(1, Club.DRIVER, shotLengthYards = 250, resultLie = LieType.FAIRWAY), 0)
        j = j.appendNote(1, "good swing", at(1)).journal.appendScore(1, null, 4, at(2)).journal
        j = j.undo(3)
        val decoded = ShotJournal.decode(j.encoded())
        assertEquals(j, decoded)
        assertEquals(1, decoded.activeShots().size)
        assertFalse(decoded.isEmpty)
    }

    @Test fun anOldFileWithAnUnknownFieldStillLoads() {
        val j = ShotJournal.decode("""{"entries":[],"futureField":1}""")
        assertTrue(j.isEmpty)
    }

    @Test fun noteIsCappedAtOneHundredFortyCharacters() {
        val j = ShotJournal().appendNote(1, "a".repeat(300), at(0)).journal
        assertEquals(140, j.entries.first().text!!.length)
    }

    @Test fun g2_undoOrRestoreOfAnIdTheJournalDoesNotHaveReturnsNullInsteadOfThrowing() {
        val empty = ShotJournal()
        assertEquals(null, empty.undoEntry("gone", at(0)))
        assertEquals(null, empty.restoreEntry("gone", at(0)))
    }
}
