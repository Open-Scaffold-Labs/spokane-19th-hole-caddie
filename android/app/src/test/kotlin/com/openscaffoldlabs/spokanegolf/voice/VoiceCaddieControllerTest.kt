package com.openscaffoldlabs.spokanegolf.voice

import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.GreenDistances
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.voice.TypicalMiss
import com.openscaffoldlabs.spokanegolf.core.voice.DistanceReading
import com.openscaffoldlabs.spokanegolf.core.voice.ReplyHaptic
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceCaddieReplyBuilder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceCaddieControllerTest {
    private val spoken = mutableListOf<String>()
    private fun controller(host: VoiceHost, canSpeak: Boolean = true) = VoiceCaddieController(host) { text -> spoken += text; canSpeak }

    @Test fun holeScoreWaitsForALogTapThenSavesAndConfirms() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("hole 3 I made a five")
        val draft = c.draft!!
        assertTrue(host.scores.isEmpty())
        c.commitDraft()
        assertEquals(5, host.scores[3])
        assertNull(c.draft)
        assertEquals("Hole 3: 5 logged.", c.lastReply?.text)
        assertTrue(draft.id > 0)
    }

    @Test fun aConfidentScoreSavesByItselfOnlyForTheDraftThatIsStillShowing() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("hole 3 I made a four")
        val first = c.draft!!
        assertTrue(first.autoCommits)
        c.autoCommit(first.id + 99)
        assertTrue("a stale id must not save", host.scores.isEmpty())
        c.autoCommit(first.id)
        assertEquals(4, host.scores[3])
    }

    @Test fun relativeScoreWithNoParAsksInsteadOfGuessing() {
        val host = FakeVoiceHost(currentPar = null)
        val c = controller(host)
        c.submit("double bogey")
        assertNotNull(c.draft?.outcome?.needsQuestion)
        c.commitDraft()
        assertTrue(host.scores.isEmpty())
        c.submit("six")
        c.commitDraft()
        assertEquals(6, host.scores[3])
    }

    @Test fun undoTakesBackTheLastScoreAndRedoRestoresIt() {
        val host = FakeVoiceHost()
        host.scores[3] = 7
        val c = controller(host)
        c.submit("hole 3 I made a five")
        c.commitDraft()
        assertEquals(5, host.scores[3])
        c.submit("undo")
        assertEquals(7, host.scores[3])
        c.submit("redo")
        assertEquals(5, host.scores[3])
    }

    @Test fun nextHoleSetHoleAndWhichHole() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("next hole")
        assertEquals(4, host.currentHole)
        c.submit("previous hole")
        assertEquals(3, host.currentHole)
        c.submit("go to hole 12")
        assertEquals(12, host.currentHole)
        c.submit("what hole am I on")
        assertEquals("You're on hole 12.", c.lastReply?.text)
    }

    @Test fun standingsComeFromTheHostInBothModes() {
        for (competition in listOf(false, true)) {
            val host = FakeVoiceHost(competitionMode = competition)
            host.standings = listOf("First, Dale, even, through 3")
            val c = controller(host)
            c.submit("how am I doing")
            assertTrue("competition=$competition", c.lastReply!!.text.startsWith("First, Dale"))
        }
    }

    @Test fun distanceInCompetitionModeIsFlatAndNeverLooksUpAClub() {
        val host = FakeVoiceHost(competitionMode = true)
        val c = controller(host)
        c.submit("how far to the pin")
        assertEquals("Front 142, center 150, back 158.", c.lastReply?.text)
        assertEquals(0, host.clubLookups)
        for (word in VoiceCaddieReplyBuilder.competitionForbiddenWords) assertFalse(word, c.lastReply!!.text.lowercase().contains(word))
    }

    @Test fun distanceOutsideCompetitionAddsTheBagClub() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("how far to the pin")
        assertTrue(c.lastReply!!.text.contains("Smooth 7 iron"))
    }

    @Test fun frontAndBackQueriesGiveOneNumber() {
        val host = FakeVoiceHost(competitionMode = true)
        val c = controller(host)
        c.submit("how far to the front")
        assertEquals("Front 142.", c.lastReply?.text)
        c.submit("distance to the back")
        assertEquals("Back 158.", c.lastReply?.text)
    }

    @Test fun clubQuestionIsRefusedInCompetitionAndNeverReachesTheBag() {
        val host = FakeVoiceHost(competitionMode = true)
        val c = controller(host)
        c.submit("what club should I hit")
        assertEquals(VoiceCaddieReplyBuilder.COMPETITION_CLUB_REFUSAL, c.lastReply?.text)
        assertEquals(0, host.clubLookups)
        assertTrue(spoken.contains(VoiceCaddieReplyBuilder.COMPETITION_CLUB_REFUSAL))
    }

    @Test fun clubQuestionOutsideCompetitionUsesTheBag() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("what club should I hit")
        assertEquals("Smooth 7 iron.", c.lastReply?.text)
        assertEquals(1, host.clubLookups)
    }

    @Test fun scoreLoggingStillWorksInCompetitionMode() {
        val host = FakeVoiceHost(competitionMode = true)
        val c = controller(host)
        c.submit("hole 3 I made a five")
        c.commitDraft()
        assertEquals(5, host.scores[3])
    }

    @Test fun turningCompetitionOnIsImmediateAndOffMidRoundNeedsATap() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("competition mode on")
        assertTrue(host.competitionMode)
        host.confirmNeeded = true
        c.submit("competition mode off")
        assertTrue("must stay on until the golfer confirms by tap", host.competitionMode)
        assertEquals(VoiceCaddieController.CONFIRM_OFF_BY_TAP, c.lastReply?.text)
        host.confirmNeeded = false
        c.submit("competition mode off")
        assertFalse(host.competitionMode)
    }

    // ---- R1: Competition Mode turned on after advice was given ----------------------------------------------------------

    @Test fun repeatAfterClubAdviceThenCompetitionOnIsRefusedNotReplayed() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("what club should I hit")
        assertEquals("Smooth 7 iron.", c.lastReply?.text)
        host.competitionMode = true
        assertNull("the advice is gone from the screen as soon as the mode flips", c.lastReply)
        spoken.clear()
        c.submit("repeat that")
        assertEquals(VoiceCaddieReplyBuilder.COMPETITION_CLUB_REFUSAL, c.lastReply?.text)
        assertEquals(listOf(VoiceCaddieReplyBuilder.COMPETITION_CLUB_REFUSAL), spoken)
        assertFalse(spoken.any { it.contains("iron") })
    }

    @Test fun repeatAfterDistanceWithClubThenCompetitionOnNeverSpeaksTheClub() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("how far to the pin")
        assertTrue(c.lastReply!!.text.contains("Smooth 7 iron"))
        c.submit("competition mode on")
        assertTrue(host.competitionMode)
        spoken.clear()
        c.submit("repeat")
        assertTrue(spoken.none { it.contains("iron", ignoreCase = true) })
        assertFalse(c.lastReply!!.text.contains("iron", ignoreCase = true))
    }

    @Test fun aFlatReplyCanStillBeRepeatedInCompetitionMode() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("what hole am I on")
        host.competitionMode = true
        assertEquals("You're on hole 3.", c.lastReply?.text)
        spoken.clear()
        c.submit("repeat")
        assertEquals(listOf("You're on hole 3."), spoken)
    }

    @Test fun adviceReplyComesBackWhenCompetitionModeIsTurnedOffAgain() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("what club should I hit")
        host.competitionMode = true
        assertNull(c.visibleReply(true))
        host.competitionMode = false
        assertEquals("Smooth 7 iron.", c.lastReply?.text)
    }

    // ---- R3: shot logging, notes, edit last club, undo and redo ---------------------------------------------------------

    @Test fun aShotIsStagedThenSavedToTheJournalWithTheCurrentHole() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("seven iron one fifty out short right")
        val draft = c.draft!!
        assertTrue(host.journal.isEmpty)
        assertTrue(draft.summary.contains("7i"))
        c.commitDraft()
        val shot = host.journal.activeShots().single()
        assertEquals(3, shot.hole)
        assertEquals(Club.IRON7, shot.club)
        assertEquals(150, shot.yardsToPinBefore)
        assertNull(c.draft)
        assertTrue(c.lastReply!!.text.startsWith("Logged"))
    }

    @Test fun aConfidentShotSavesItselfForTheDraftStillShowing() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("driver fairway 250")
        val draft = c.draft!!
        assertTrue(draft.autoCommits)
        c.autoCommit(draft.id + 1)
        assertTrue(host.journal.isEmpty)
        c.autoCommit(draft.id)
        assertEquals(1, host.journal.activeShots().size)
    }

    @Test fun shotLoggingAndNotesStillWorkInCompetitionMode() {
        val host = FakeVoiceHost(competitionMode = true)
        val c = controller(host)
        c.submit("seven iron one fifty out")
        c.commitDraft()
        c.submit("note windy on this one")
        c.commitDraft()
        assertEquals(1, host.journal.activeShots().size)
        assertEquals(listOf("windy on this one"), host.journal.activeNotes(3))
    }

    @Test fun aNoteIsSavedAgainstTheCurrentHole() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("note pulled it left")
        assertTrue(c.draft!!.summary.startsWith("Note:"))
        c.commitDraft()
        assertEquals(listOf("pulled it left"), host.journal.activeNotes(3))
        assertEquals("Note saved.", c.lastReply?.text)
    }

    @Test fun anAmbiguousDistanceAsksFirstAndKeepsTheShotUntilAnswered() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("hybrid 190")
        assertNotNull(c.draft?.outcome?.needsQuestion)
        c.commitDraft()
        assertTrue("nothing is saved while the question is open", host.journal.isEmpty)
        c.submit("190 to the pin")
        c.commitDraft()
        assertEquals(190, host.journal.activeShots().single().yardsToPinBefore)
    }

    @Test fun editLastClubChangesTheLastLoggedShotAndKeepsTheRest() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("seven iron one fifty out")
        c.commitDraft()
        c.submit("change club to eight iron")
        assertTrue(c.draft!!.summary.contains("8 iron"))
        c.commitDraft()
        val shot = host.journal.activeShots().single()
        assertEquals(Club.IRON8, shot.club)
        assertEquals(150, shot.yardsToPinBefore)
        assertEquals("Changed to 8 iron.", c.lastReply?.text)
    }

    @Test fun editLastClubWithNothingLoggedSaysSoAndChangesNothing() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("change club to eight iron")
        c.commitDraft()
        assertEquals(VoiceCaddieController.NO_SHOT_TO_CHANGE, c.lastReply?.text)
        assertTrue(host.journal.isEmpty)
        assertNull(c.draft)
    }

    @Test fun undoAndRedoWalkOverShotsNotesAndScoresInOrder() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("seven iron one fifty out"); c.commitDraft()
        c.submit("note windy"); c.commitDraft()
        c.submit("hole 3 I made a five"); c.commitDraft()
        assertEquals(5, host.scores[3])
        c.submit("undo")
        assertNull("the score is taken back first", host.scores[3])
        c.submit("undo")
        assertTrue(host.journal.activeNotes(3).isEmpty())
        assertEquals(1, host.journal.activeShots().size)
        c.submit("undo")
        assertTrue(host.journal.activeShots().isEmpty())
        c.submit("undo")
        assertEquals("Nothing to undo.", c.lastReply?.text)
        c.submit("redo")
        assertEquals(1, host.journal.activeShots().size)
        c.submit("redo"); c.submit("redo")
        assertEquals(5, host.scores[3])
        c.submit("redo")
        assertEquals("Nothing to restore.", c.lastReply?.text)
    }

    @Test fun redoIsRefusedOnceSomethingNewWasLogged() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("seven iron one fifty out"); c.commitDraft()
        c.submit("undo")
        c.submit("note after"); c.commitDraft()
        c.submit("redo")
        assertEquals("Nothing to restore.", c.lastReply?.text)
        assertTrue(host.journal.activeShots().isEmpty())
    }

    @Test fun uncommittedShotDraftIsDroppedByUndoAndNothingIsLogged() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("seven iron one fifty out")
        c.undo()
        assertNull(c.draft)
        assertTrue(host.journal.isEmpty)
    }

    // ---- R3: voice setup ------------------------------------------------------------------------------------------------

    @Test fun aSpokenSetupSentenceIsAppliedAndEchoedBack() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("I'm a 14 handicap, I play Downriver, I hit my driver 240, I miss right")
        val intake = host.intakes.single()
        assertEquals(HandicapRange.ELEVEN_TO_FIFTEEN, intake.handicapRange)
        assertEquals(240, intake.driverYards)
        assertEquals(TypicalMiss.RIGHT, intake.typicalMiss)
        assertTrue(c.statusLine.startsWith("Heard: handicap 11 to 15"))
        assertTrue(c.statusLine.endsWith("Filled in for you."))
    }

    @Test fun setupWorksInCompetitionModeBecauseItIsNotAdvice() {
        val host = FakeVoiceHost(competitionMode = true)
        val c = controller(host)
        c.submit("I'm a 14 handicap and I hit my driver 240")
        assertEquals(1, host.intakes.size)
    }

    @Test fun repliesStayOnScreenWithAHapticWhenTheSpeakerIsNotAllowed() {
        val host = FakeVoiceHost()
        val c = controller(host, canSpeak = false)
        val before = c.hapticTick
        c.submit("what hole am I on")
        assertEquals(before + 1, c.hapticTick)
        assertEquals(ReplyHaptic.SHORT_TAP, c.hapticKind)
        val quiet = controller(host, canSpeak = true)
        quiet.submit("what hole am I on")
        assertEquals(0, quiet.hapticTick)
    }

    @Test fun garbageIsNotLogged() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.submit("blah blah")
        assertEquals(VoiceCaddieReplyBuilder.DID_NOT_CATCH, c.lastReply?.text)
        assertTrue(host.scores.isEmpty())
    }

    @Test fun editMovesThePhraseBackToTheTextBoxAndDropsTheDraft() {
        val c = controller(FakeVoiceHost())
        c.submit("hole 3 I made a five")
        c.editDraft()
        assertEquals("hole 3 I made a five", c.typedText)
        assertNull(c.draft)
    }

    @Test fun s3d_typedInputIsLabeledTypedAndSpeechIsLabeledHeard() {
        val host = FakeVoiceHost()
        val c = controller(host)
        c.typedText = "hole 3 I made a five"
        c.submitTyped()
        assertEquals("Typed", c.draft!!.sourceLabel)
        c.submit("hole 3 I made a five")
        assertEquals("Heard", c.draft!!.sourceLabel)
    }

    @Test fun s3d_aTypedPhraseTheCaddieDidNotCatchSaysTypedNotHeard() {
        val c = controller(FakeVoiceHost())
        c.typedText = "zzz qqq"
        c.submitTyped()
        assertTrue(c.statusLine.startsWith("Typed:"))
        c.submit("zzz qqq")
        assertTrue(c.statusLine.startsWith("Heard:"))
    }
}

class VoiceSetupConfirmationTest {
    @Test fun f3_theSpokenAndVisibleConfirmationSaysWhatChangedInTheBag() {
        val host = object : VoiceHost by FakeVoiceHost() {
            override fun applyIntake(intake: com.openscaffoldlabs.spokanegolf.core.voice.OnboardingIntake, done: (String?) -> Unit) =
                done("Driver set to 240 yards, other estimates updated. Your own distance for 1 club was kept.")
        }
        val spoken = mutableListOf<String>()
        val c = VoiceCaddieController(host) { spoken += it; true }
        c.submit("I'm a 14 handicap and I hit my driver 240")
        assertTrue(c.lastReply!!.text.startsWith("Driver set to 240 yards"))
        assertTrue(c.statusLine.contains("Your own distance for 1 club was kept."))
        assertTrue(spoken.single().startsWith("Driver set to 240"))
    }
}
