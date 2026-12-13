package com.openscaffoldlabs.spokanegolf.core.voice

import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceParserCommandTest {
    private val parser = VoiceCaddieParser()

    private fun command(transcript: String, context: VoiceContext = VoiceContext(currentHole = 4, par = 4)): ParsedVoiceCommand =
        parser.parse(transcript, context).command

    private fun query(q: VoiceQuery, edge: DistanceEdge? = null) = ParsedVoiceCommand.Query(q, edge)

    @Test fun distanceQueries() {
        for (text in listOf("I'm at my ball", "Im at my ball", "how far to the pin", "how far", "yardage", "what's the distance", "how many yards")) {
            assertEquals(text, query(VoiceQuery.DISTANCE_TO_PIN), command(text))
        }
        assertEquals(0.95, parser.parse("I'm at my ball", VoiceContext()).confidence, 0.001)
    }

    @Test fun frontAndBackDistanceQueriesCarryTheEdge() {
        assertEquals(query(VoiceQuery.DISTANCE_TO_PIN, DistanceEdge.FRONT), command("how far to the front"))
        assertEquals(query(VoiceQuery.DISTANCE_TO_PIN, DistanceEdge.BACK), command("distance to the back"))
        assertEquals(query(VoiceQuery.DISTANCE_TO_PIN, DistanceEdge.CENTER), command("how far to the middle"))
        assertEquals(query(VoiceQuery.DISTANCE_TO_PIN, DistanceEdge.CENTER), command("how far to the center"))
        assertEquals(query(VoiceQuery.DISTANCE_TO_PIN), command("front center back"))
    }

    @Test fun standingsQueries() {
        for (text in listOf("standings", "who's winning", "whos winning", "leaderboard", "how am I doing", "what's the score", "what is the score")) {
            assertEquals(text, query(VoiceQuery.GAME_STANDINGS), command(text))
        }
    }

    @Test fun undoPhrases() {
        for (text in listOf("undo", "undo last shot", "undo that", "scratch that", "take that back", "Undo.")) {
            assertEquals(text, ParsedVoiceCommand.Undo, command(text))
        }
        assertTrue(parser.parse("undo", VoiceContext()).canAutoCommit)
    }

    @Test fun redo() {
        assertEquals(ParsedVoiceCommand.Redo, command("redo"))
    }

    @Test fun setHoleAndNextHole() {
        assertEquals(ParsedVoiceCommand.SetHole(4), command("hole four"))
        assertEquals(ParsedVoiceCommand.SetHole(12), command("hole 12"))
        assertEquals(ParsedVoiceCommand.SetHole(7), command("on hole seven"))
        assertEquals(ParsedVoiceCommand.NextHole, command("next hole"))
        assertEquals(ParsedVoiceCommand.Unknown("hole twenty"), command("hole twenty"))
    }

    @Test fun previousHole() {
        assertEquals(ParsedVoiceCommand.PreviousHole, command("previous hole"))
        assertEquals(ParsedVoiceCommand.PreviousHole, command("go back a hole"))
        assertEquals("Previous hole.", VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.PreviousHole).text)
    }

    @Test fun notePreservesOriginalCase() {
        assertEquals(ParsedVoiceCommand.Note("pin was tucked behind the Bunker"), command("Note, pin was tucked behind the Bunker"))
    }

    @Test fun changeClub() {
        assertEquals(ParsedVoiceCommand.EditLastClub(Club.IRON8), command("change club to eight iron"))
        assertEquals(ParsedVoiceCommand.EditLastClub(Club.IRON9), command("make that a nine iron"))
    }

    @Test fun clubAndOtherQuestions() {
        assertEquals(query(VoiceQuery.CLUB_SUGGESTION), command("what club"))
        assertEquals(query(VoiceQuery.CLUB_SUGGESTION), command("which club should I hit"))
        assertEquals(query(VoiceQuery.WHICH_HOLE), command("what hole am I on"))
        assertEquals(query(VoiceQuery.REPEAT_LAST), command("repeat that"))
    }

    @Test fun competitionModeCommands() {
        assertEquals(ParsedVoiceCommand.SetCompetitionMode(true), command("competition mode on"))
        assertEquals(ParsedVoiceCommand.SetCompetitionMode(false), command("turn competition mode off"))
        assertFalse("turning it off is never silent", parser.parse("competition mode off", VoiceContext()).canAutoCommit)
    }

    // Onboarding intake

    private fun intake(text: String): OnboardingIntake? =
        (parser.parse(text, VoiceContext(intent = VoiceContext.Intent.ONBOARDING)).command as? ParsedVoiceCommand.Onboarding)?.intake

    @Test fun onboardingSentence() {
        val outcome = parser.parse("I'm a 14 handicap, play Downriver, hit my driver 240, miss right", VoiceContext())
        val intake = (outcome.command as ParsedVoiceCommand.Onboarding).intake
        assertEquals(14, intake.handicap)
        assertEquals(HandicapRange.ELEVEN_TO_FIFTEEN, intake.handicapRange)
        assertEquals("downriver", intake.course?.slug)
        assertEquals(240, intake.driverYards)
        assertEquals(TypicalMiss.RIGHT, intake.typicalMiss)
        assertTrue(outcome.confidence >= 0.9)
    }

    @Test fun onboardingWithNumberWords() {
        val outcome = parser.parse(
            "I'm a fourteen handicap, I play Indian Canyon, I hit my driver two forty, I miss left",
            VoiceContext(intent = VoiceContext.Intent.ONBOARDING),
        )
        val intake = (outcome.command as ParsedVoiceCommand.Onboarding).intake
        assertEquals(14, intake.handicap)
        assertEquals("indian-canyon", intake.course?.slug)
        assertEquals(240, intake.driverYards)
        assertEquals(TypicalMiss.LEFT, intake.typicalMiss)
    }

    @Test fun onboardingPartialAndDifferentPhrasings() {
        assertEquals(HandicapRange.ZERO_TO_FIVE, intake("scratch golfer")?.handicapRange)
        assertEquals(HandicapRange.SIX_TO_TEN, intake("single digit handicap")?.handicapRange)
        assertEquals(HandicapRange.JUST_GETTING_STARTED, intake("I'm just getting started")?.handicapRange)
        assertEquals(HandicapRange.TWENTY_ONE_PLUS, intake("handicap of 22")?.handicapRange)
        assertEquals("esmeralda", intake("my home course is Esmeralda")?.course?.slug)
        assertEquals("creek-at-qualchan", intake("I play the Creek at Qualchan")?.course?.slug)
        assertEquals(TypicalMiss.RIGHT, intake("I slice it")?.typicalMiss)
        assertEquals(TypicalMiss.SHORT, intake("I usually miss short")?.typicalMiss)
        assertEquals(255, intake("I drive it about 255")?.driverYards)
        assertNull(intake("blah blah"))
    }

    @Test fun onboardingIgnoresImplausibleDriverAndHandicap() {
        val outcome = parser.parse("I'm a 90 handicap, driver 20", VoiceContext(intent = VoiceContext.Intent.ONBOARDING))
        assertEquals(ParsedVoiceCommand.Unknown("I'm a 90 handicap, driver 20"), outcome.command)
    }

    @Test fun shotWithDriverIsNotMistakenForOnboarding() {
        assertTrue("a driver shot is a shot", command("driver, fairway, 265") is ParsedVoiceCommand.Shot)
    }

    // Pending shot question

    @Test fun answeringDistanceMeaningQuestion() {
        val first = parser.parse("hybrid 190", VoiceContext(currentHole = 3, par = 4))
        val draft = (first.command as ParsedVoiceCommand.Shot).draft
        val question = first.needsQuestion
        assertNotNull(question)
        val context = VoiceContext(currentHole = 3, par = 4, pendingQuestion = question, pendingShot = draft)
        val toPin = (parser.parse("190 to the pin", context).command as ParsedVoiceCommand.Shot).draft
        assertEquals(190, toPin.yardsToPinBefore)
        assertNull(toPin.shotLengthYards)
        assertFalse(toPin.distanceIsGuess)
        val hit = (parser.parse("190 hit", context).command as ParsedVoiceCommand.Shot).draft
        assertEquals(190, hit.shotLengthYards)
        assertNull(hit.yardsToPinBefore)
    }
}
