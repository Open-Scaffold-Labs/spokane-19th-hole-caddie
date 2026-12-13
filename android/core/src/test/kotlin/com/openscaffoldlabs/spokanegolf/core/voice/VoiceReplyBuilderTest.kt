package com.openscaffoldlabs.spokanegolf.core.voice

import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.GreenDistances
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceReplyBuilderTest {
    private val distances = GreenDistances(front = 158, center = 166, back = 174, source = GreenDistances.Source.GPS)

    private fun richReading() = DistanceReading(distances, elevationDeltaFeet = 24.0, suggestedClub = Club.IRON6)

    @Test fun competitionOnGivesFlatDistancesOnly() {
        val reply = VoiceCaddieReplyBuilder.distanceReply(richReading(), competitionMode = true)
        assertEquals("Front 158, center 166, back 174.", reply.text)
        assertEquals(ReplyHaptic.LONG_TAP, reply.haptic)
    }

    @Test fun competitionOnNeverMentionsElevationPlaysLikeClubOrTendency() {
        val readings = listOf(
            richReading(),
            DistanceReading(distances, elevationDeltaFeet = -40.0, suggestedClub = Club.DRIVER),
            DistanceReading(distances, elevationDeltaFeet = 90.0, suggestedClub = Club.SAND_WEDGE),
            DistanceReading(distances, suggestedClub = Club.WOOD3),
        )
        for (reading in readings) {
            for (edge in listOf(null, DistanceEdge.FRONT, DistanceEdge.CENTER, DistanceEdge.BACK)) {
                val reply = VoiceCaddieReplyBuilder.distanceReply(reading, competitionMode = true, edge = edge)
                val lower = (reply.text + " " + reply.spoken).lowercase()
                for (word in VoiceCaddieReplyBuilder.competitionForbiddenWords) {
                    assertFalse("competition reply must not contain '$word': ${reply.text}", lower.contains(word))
                }
                assertFalse("no unit chatter", lower.contains("yards"))
            }
        }
    }

    @Test fun competitionOffAddsPlaysLikeAndClub() {
        val reply = VoiceCaddieReplyBuilder.distanceReply(richReading(), competitionMode = false)
        assertTrue(reply.text, reply.text.contains("plays 174 uphill"))
        assertTrue(reply.text, reply.text.contains("Smooth 6 iron."))
        assertTrue(reply.text.contains("Front 158, center 166, back 174."))
    }

    @Test fun competitionOffSkipsPlaysLikeWhenFlatEnough() {
        val reading = DistanceReading(distances, elevationDeltaFeet = 1.0, suggestedClub = null)
        val reply = VoiceCaddieReplyBuilder.distanceReply(reading, competitionMode = false)
        assertFalse(reply.text.contains("plays"))
        assertFalse(reply.text.contains("Smooth"))
    }

    @Test fun clubQueryIsRefusedInCompetitionMode() {
        val reply = VoiceCaddieReplyBuilder.clubReply(Club.IRON7, competitionMode = true)
        assertEquals("Competition mode is on. I can't suggest a club.", reply.text)
        assertFalse(reply.text.contains("7"))
        assertEquals("Smooth 7 iron.", VoiceCaddieReplyBuilder.clubReply(Club.IRON7, competitionMode = false).text)
        assertTrue(VoiceCaddieReplyBuilder.clubReply(null, competitionMode = false).text.contains("more logged shots"))
    }

    @Test fun weakGpsGivesNoNumber() {
        for (competition in listOf(true, false)) {
            val reply = VoiceCaddieReplyBuilder.distanceReply(DistanceReading(distances, isWeakGps = true), competitionMode = competition)
            assertEquals("GPS is weak. Try again in the open.", reply.text)
            assertFalse(reply.text.contains("158"))
        }
    }

    @Test fun noMappedGreenSaysSo() {
        val reply = VoiceCaddieReplyBuilder.distanceReply(DistanceReading(distances = null), competitionMode = false)
        assertEquals(VoiceCaddieReplyBuilder.NO_MAPPED_GREEN, reply.text)
    }

    @Test fun spokenReplyIsCappedAtTwelveWords() {
        val reply = VoiceReply("one two three four five six seven eight nine ten eleven twelve thirteen fourteen")
        assertEquals(12, reply.spoken.split(" ").size)
        val long = VoiceCaddieReplyBuilder.distanceReply(richReading(), competitionMode = false)
        assertTrue(long.spoken.split(" ").size <= 12)
        assertTrue(long.text.split(" ").size > long.spoken.split(" ").size - 1)
    }

    @Test fun loggedRepliesNeverGiveAdvice() {
        val shot = ShotDraft(hole = 3, club = Club.IRON7, yardsToPinBefore = 150, miss = MissDirection.SHORT_RIGHT)
        val lower = VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.Shot(shot)).text.lowercase()
        assertEquals("logged 7i · 150 out · short right.", lower)
        assertFalse(lower.contains("smooth"))
        assertEquals("Hole 3: 5 logged.", VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.HoleResult(HoleDraft(hole = 3, strokes = 5))).text)
        assertEquals("Undone.", VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.Undo).text)
        assertEquals("Competition mode on.", VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.SetCompetitionMode(true)).text)
        assertEquals(VoiceCaddieReplyBuilder.DID_NOT_CATCH, VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.Unknown("x")).text)
    }

    @Test fun questionReplyUsesTheFixedTemplate() {
        assertEquals("165 to the pin, or 165 hit?", VoiceCaddieReplyBuilder.questionReply(VoiceQuestion.DistanceMeaning(165)).text)
    }

    // Additions for the Android app

    @Test fun edgeReplyGivesOnlyThatNumber() {
        assertEquals("Front 158.", VoiceCaddieReplyBuilder.distanceReply(richReading(), false, DistanceEdge.FRONT).text)
        assertEquals("Center 166.", VoiceCaddieReplyBuilder.distanceReply(richReading(), false, DistanceEdge.CENTER).text)
        assertEquals("Back 174.", VoiceCaddieReplyBuilder.distanceReply(richReading(), true, DistanceEdge.BACK).text)
        val weak = VoiceCaddieReplyBuilder.distanceReply(DistanceReading(distances, isWeakGps = true), false, DistanceEdge.FRONT)
        assertEquals(VoiceCaddieReplyBuilder.WEAK_GPS, weak.text)
    }

    @Test fun standingsReplyJoinsPlainLines() {
        val reply = VoiceCaddieReplyBuilder.standingsReply(listOf("Dale leads the skins with 3", " Sam is 2 down. "))
        assertEquals("Dale leads the skins with 3. Sam is 2 down.", reply.text)
        assertEquals(VoiceCaddieReplyBuilder.NO_STANDINGS, VoiceCaddieReplyBuilder.standingsReply(emptyList()).text)
        assertEquals(VoiceCaddieReplyBuilder.NO_STANDINGS, VoiceCaddieReplyBuilder.standingsReply(listOf("  ", ".")).text)
    }

    @Test fun playsLikeRoundsHalfAwayFromZeroAndCompetitionForcesFlat() {
        val calc = PlaysLikeCalculator(competitionMode = false)
        assertEquals(8, calc.playsLikeYards(24.0))
        assertEquals(-8, calc.playsLikeYards(-24.0))
        assertEquals(2, calc.playsLikeYards(4.5))
        assertEquals(-2, calc.playsLikeYards(-4.5))
        assertEquals(174, calc.playsLikeYards(166, 24.0))
        val flat = PlaysLikeCalculator(competitionMode = true)
        assertEquals(0, flat.playsLikeYards(90.0))
        assertEquals(166, flat.playsLikeYards(166, 90.0))
        assertEquals(0, calc.playsLikeYards(Double.NaN))
    }
}
