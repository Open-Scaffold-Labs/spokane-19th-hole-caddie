package com.openscaffoldlabs.spokanegolf.core.voice

import com.openscaffoldlabs.spokanegolf.core.Club
import org.junit.Assert.assertEquals
import org.junit.Test

class VoiceCommandGateTest {
    private val parser = VoiceCaddieParser()

    private val allowedInCompetition: List<ParsedVoiceCommand> = listOf(
        ParsedVoiceCommand.Query(VoiceQuery.DISTANCE_TO_PIN),
        ParsedVoiceCommand.Query(VoiceQuery.DISTANCE_TO_PIN, DistanceEdge.FRONT),
        ParsedVoiceCommand.Query(VoiceQuery.WHICH_HOLE),
        ParsedVoiceCommand.Query(VoiceQuery.REPEAT_LAST),
        ParsedVoiceCommand.Query(VoiceQuery.GAME_STANDINGS),
        ParsedVoiceCommand.Shot(ShotDraft(hole = 3, club = Club.IRON7)),
        ParsedVoiceCommand.HoleResult(HoleDraft(hole = 3, strokes = 4)),
        ParsedVoiceCommand.SetHole(5),
        ParsedVoiceCommand.NextHole,
        ParsedVoiceCommand.PreviousHole,
        ParsedVoiceCommand.Undo,
        ParsedVoiceCommand.Redo,
        ParsedVoiceCommand.Note("windy"),
        ParsedVoiceCommand.EditLastClub(Club.IRON8),
        ParsedVoiceCommand.SetCompetitionMode(true),
        ParsedVoiceCommand.SetCompetitionMode(false),
        ParsedVoiceCommand.Unknown("x"),
    )

    @Test fun clubSuggestionIsRefusedOnlyInCompetitionMode() {
        val ask = ParsedVoiceCommand.Query(VoiceQuery.CLUB_SUGGESTION)
        assertEquals(
            GateDecision.Refused("Competition mode is on. I can't suggest a club."),
            VoiceCommandGate.decide(ask, competitionMode = true),
        )
        assertEquals(GateDecision.Allowed, VoiceCommandGate.decide(ask, competitionMode = false))
    }

    @Test fun everythingElseStaysAllowedInCompetitionMode() {
        for (command in allowedInCompetition) {
            assertEquals("$command", GateDecision.Allowed, VoiceCommandGate.decide(command, competitionMode = true))
            assertEquals("$command", GateDecision.Allowed, VoiceCommandGate.decide(command, competitionMode = false))
        }
    }

    @Test fun parsedPhrasesFlowThroughTheGate() {
        val ctx = VoiceContext(currentHole = 2, par = 4)
        val refused = parser.parse("what club should I hit", ctx).command
        assertEquals(GateDecision.Refused(VoiceCaddieReplyBuilder.COMPETITION_CLUB_REFUSAL), VoiceCommandGate.decide(refused, true))
        for (text in listOf("how far to the back", "who's winning", "next hole", "undo", "competition mode off", "driver, fairway, 250")) {
            assertEquals(text, GateDecision.Allowed, VoiceCommandGate.decide(parser.parse(text, ctx).command, true))
        }
    }

    @Test fun repliesWithClubOrPlaysLikeAdviceAreMarkedAndNeverReplayedInCompetitionMode() {
        val club = VoiceCaddieReplyBuilder.clubReply(Club.IRON7, competitionMode = false)
        val withClub = VoiceCaddieReplyBuilder.distanceReply(
            DistanceReading(com.openscaffoldlabs.spokanegolf.core.GreenDistances(142, 150, 158, com.openscaffoldlabs.spokanegolf.core.GreenDistances.Source.GPS), suggestedClub = Club.IRON7),
            competitionMode = false,
        )
        val plays = VoiceCaddieReplyBuilder.distanceReply(
            DistanceReading(com.openscaffoldlabs.spokanegolf.core.GreenDistances(142, 150, 158, com.openscaffoldlabs.spokanegolf.core.GreenDistances.Source.GPS), elevationDeltaFeet = 20.0),
            competitionMode = false,
        )
        for (reply in listOf(club, withClub, plays)) {
            assertEquals(reply.text, true, reply.containsAdvice)
            assertEquals(reply.text, false, VoiceCommandGate.mayReplay(reply, competitionMode = true))
            assertEquals(reply.text, true, VoiceCommandGate.mayReplay(reply, competitionMode = false))
        }
    }

    @Test fun flatRepliesAreNotAdviceAndCanAlwaysBeReplayed() {
        val flat = VoiceCaddieReplyBuilder.distanceReply(
            DistanceReading(com.openscaffoldlabs.spokanegolf.core.GreenDistances(142, 150, 158, com.openscaffoldlabs.spokanegolf.core.GreenDistances.Source.GPS), suggestedClub = Club.IRON7),
            competitionMode = true,
        )
        val edge = VoiceCaddieReplyBuilder.distanceReply(
            DistanceReading(com.openscaffoldlabs.spokanegolf.core.GreenDistances(142, 150, 158, com.openscaffoldlabs.spokanegolf.core.GreenDistances.Source.GPS), suggestedClub = Club.IRON7),
            competitionMode = false, edge = DistanceEdge.BACK,
        )
        for (reply in listOf(flat, edge, VoiceCaddieReplyBuilder.holeReply(4), VoiceCaddieReplyBuilder.clubReply(null, competitionMode = true))) {
            assertEquals(reply.text, false, reply.containsAdvice)
            assertEquals(reply.text, true, VoiceCommandGate.mayReplay(reply, competitionMode = true))
        }
    }
}
