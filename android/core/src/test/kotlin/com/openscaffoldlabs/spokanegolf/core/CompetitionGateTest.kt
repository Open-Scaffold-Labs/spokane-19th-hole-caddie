package com.openscaffoldlabs.spokanegolf.core

import com.openscaffoldlabs.spokanegolf.core.swing.SwingCoachAccess
import com.openscaffoldlabs.spokanegolf.core.voice.GateDecision
import com.openscaffoldlabs.spokanegolf.core.voice.ParsedVoiceCommand
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceCaddieReplyBuilder
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceCommandGate
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceQuery
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CompetitionGateTest {
    private val alwaysAllowed = listOf(
        CompetitionGate.Feature.FLAT_DISTANCES,
        CompetitionGate.Feature.SCORE_LOGGING,
        CompetitionGate.Feature.HOLE_NAVIGATION,
        CompetitionGate.Feature.STANDINGS,
    )
    private val advice = listOf(
        CompetitionGate.Feature.CLUB_ADVICE,
        CompetitionGate.Feature.ELEVATION,
        CompetitionGate.Feature.PLAYS_LIKE,
        CompetitionGate.Feature.VOICE_ADVICE,
        CompetitionGate.Feature.SWING_COACH,
        CompetitionGate.Feature.COURSE_SURVEYS,
    )

    @Test fun plainDistancesScoresHolesAndStandingsStayAllowedInCompetition() {
        for (feature in alwaysAllowed) {
            assertTrue("$feature on", CompetitionGate.allows(feature, true))
            assertTrue("$feature off", CompetitionGate.allows(feature, false))
        }
    }

    @Test fun adviceAndSwingCoachAreBlockedOnlyInCompetition() {
        for (feature in advice) {
            assertFalse("$feature on", CompetitionGate.allows(feature, true))
            assertTrue("$feature off", CompetitionGate.allows(feature, false))
        }
    }

    @Test fun everyFeatureIsCoveredByOneOfTheTwoGroups() {
        assertTrue((alwaysAllowed + advice).toSet() == CompetitionGate.Feature.entries.toSet())
    }

    @Test fun gateAgreesWithTheExistingCompetitionModeSwitches() {
        for (on in listOf(true, false)) {
            assertTrue(CompetitionGate.allows(CompetitionGate.Feature.CLUB_ADVICE, on) == CompetitionMode.clubAdviceAllowed(on))
            assertTrue(CompetitionGate.allows(CompetitionGate.Feature.ELEVATION, on) == CompetitionMode.elevationAllowed(on))
            assertTrue(CompetitionGate.allows(CompetitionGate.Feature.PLAYS_LIKE, on) == CompetitionMode.playsLikeAllowed(on))
        }
    }

    @Test fun swingCoachIsLockedExactlyWhenCompetitionModeIsOn() {
        assertTrue(CompetitionGate.swingCoachLocked(true))
        assertFalse(CompetitionGate.swingCoachLocked(false))
    }

    @Test fun swingCoachAccessAndVoiceGateFollowThisGate() {
        for (on in listOf(true, false)) {
            assertEquals(CompetitionGate.swingCoachLocked(on), SwingCoachAccess.isLocked(on))
            val club = VoiceCommandGate.decide(ParsedVoiceCommand.Query(VoiceQuery.CLUB_SUGGESTION), on)
            assertEquals(!CompetitionGate.allows(CompetitionGate.Feature.VOICE_ADVICE, on), club is GateDecision.Refused)
            val plain = listOf(
                ParsedVoiceCommand.Query(VoiceQuery.DISTANCE_TO_PIN), ParsedVoiceCommand.Query(VoiceQuery.GAME_STANDINGS),
                ParsedVoiceCommand.NextHole, ParsedVoiceCommand.SetHole(7),
            )
            for (command in plain) assertEquals(GateDecision.Allowed, VoiceCommandGate.decide(command, on))
        }
        val refused = VoiceCommandGate.decide(ParsedVoiceCommand.Query(VoiceQuery.CLUB_SUGGESTION), true) as GateDecision.Refused
        assertEquals(VoiceCaddieReplyBuilder.COMPETITION_CLUB_REFUSAL, refused.plainReply)
    }
}
