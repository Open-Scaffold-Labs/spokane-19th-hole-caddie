package com.openscaffoldlabs.spokanegolf.voice

import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.GreenDistances
import com.openscaffoldlabs.spokanegolf.core.voice.DistanceReading
import com.openscaffoldlabs.spokanegolf.core.voice.ReplyHaptic
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceCaddieReplyBuilder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private class FakeHost(override var competitionMode: Boolean = false, override var currentPar: Int? = 4) : VoiceHost {
    override var currentHole = 3
    override val bagClubs = listOf(Club.DRIVER, Club.IRON7, Club.PUTTER)
    var distances: GreenDistances? = GreenDistances(142, 150, 158, GreenDistances.Source.GPS)
    var weak = false
    var club: Club? = Club.IRON7
    var clubLookups = 0
    var standings = emptyList<String>()
    val scores = mutableMapOf<Int, Int>()
    var confirmNeeded = false

    override fun distanceReading() = DistanceReading(distances, isWeakGps = weak)
    override fun suggestedClub(): Club? { clubLookups += 1; return club }
    override fun standingsLines() = standings
    override fun scoreFor(hole: Int) = scores[hole]
    override fun setScore(hole: Int, strokes: Int?) { if (strokes == null) scores.remove(hole) else scores[hole] = strokes }
    override fun selectHole(hole: Int) { currentHole = hole }
    override fun needsConfirmToTurnCompetitionOff() = confirmNeeded
    override fun applyCompetitionMode(on: Boolean) { competitionMode = on }
}

class VoiceCaddieControllerTest {
    private val spoken = mutableListOf<String>()
    private fun controller(host: VoiceHost, canSpeak: Boolean = true) = VoiceCaddieController(host) { text -> spoken += text; canSpeak }

    @Test fun holeScoreWaitsForALogTapThenSavesAndConfirms() {
        val host = FakeHost()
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
        val host = FakeHost()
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
        val host = FakeHost(currentPar = null)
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
        val host = FakeHost()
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
        val host = FakeHost()
        val c = controller(host)
        c.submit("next hole")
        assertEquals(4, host.currentHole)
        c.submit("go to hole 12")
        assertEquals(12, host.currentHole)
        c.submit("what hole am I on")
        assertEquals("You're on hole 12.", c.lastReply?.text)
    }

    @Test fun standingsComeFromTheHostInBothModes() {
        for (competition in listOf(false, true)) {
            val host = FakeHost(competitionMode = competition)
            host.standings = listOf("First, Dale, even, through 3")
            val c = controller(host)
            c.submit("how am I doing")
            assertTrue("competition=$competition", c.lastReply!!.text.startsWith("First, Dale"))
        }
    }

    @Test fun distanceInCompetitionModeIsFlatAndNeverLooksUpAClub() {
        val host = FakeHost(competitionMode = true)
        val c = controller(host)
        c.submit("how far to the pin")
        assertEquals("Front 142, center 150, back 158.", c.lastReply?.text)
        assertEquals(0, host.clubLookups)
        for (word in VoiceCaddieReplyBuilder.competitionForbiddenWords) assertFalse(word, c.lastReply!!.text.lowercase().contains(word))
    }

    @Test fun distanceOutsideCompetitionAddsTheBagClub() {
        val host = FakeHost()
        val c = controller(host)
        c.submit("how far to the pin")
        assertTrue(c.lastReply!!.text.contains("Smooth 7 iron"))
    }

    @Test fun frontAndBackQueriesGiveOneNumber() {
        val host = FakeHost(competitionMode = true)
        val c = controller(host)
        c.submit("how far to the front")
        assertEquals("Front 142.", c.lastReply?.text)
        c.submit("distance to the back")
        assertEquals("Back 158.", c.lastReply?.text)
    }

    @Test fun clubQuestionIsRefusedInCompetitionAndNeverReachesTheBag() {
        val host = FakeHost(competitionMode = true)
        val c = controller(host)
        c.submit("what club should I hit")
        assertEquals(VoiceCaddieReplyBuilder.COMPETITION_CLUB_REFUSAL, c.lastReply?.text)
        assertEquals(0, host.clubLookups)
        assertTrue(spoken.contains(VoiceCaddieReplyBuilder.COMPETITION_CLUB_REFUSAL))
    }

    @Test fun clubQuestionOutsideCompetitionUsesTheBag() {
        val host = FakeHost()
        val c = controller(host)
        c.submit("what club should I hit")
        assertEquals("Smooth 7 iron.", c.lastReply?.text)
        assertEquals(1, host.clubLookups)
    }

    @Test fun scoreLoggingStillWorksInCompetitionMode() {
        val host = FakeHost(competitionMode = true)
        val c = controller(host)
        c.submit("hole 3 I made a five")
        c.commitDraft()
        assertEquals(5, host.scores[3])
    }

    @Test fun turningCompetitionOnIsImmediateAndOffMidRoundNeedsATap() {
        val host = FakeHost()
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

    @Test fun shotLoggingIsNotInThisAppSoNothingIsSaved() {
        val host = FakeHost()
        val c = controller(host)
        c.submit("seven iron one fifty out short right")
        assertEquals(VoiceCaddieController.SHOT_LOG_NOT_HERE, c.lastReply?.text)
        assertNull(c.draft)
        assertTrue(host.scores.isEmpty())
    }

    @Test fun repliesStayOnScreenWithAHapticWhenTheSpeakerIsNotAllowed() {
        val host = FakeHost()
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
        val host = FakeHost()
        val c = controller(host)
        c.submit("blah blah")
        assertEquals(VoiceCaddieReplyBuilder.DID_NOT_CATCH, c.lastReply?.text)
        assertTrue(host.scores.isEmpty())
    }

    @Test fun editMovesThePhraseBackToTheTextBoxAndDropsTheDraft() {
        val c = controller(FakeHost())
        c.submit("hole 3 I made a five")
        c.editDraft()
        assertEquals("hole 3 I made a five", c.typedText)
        assertNull(c.draft)
    }
}
