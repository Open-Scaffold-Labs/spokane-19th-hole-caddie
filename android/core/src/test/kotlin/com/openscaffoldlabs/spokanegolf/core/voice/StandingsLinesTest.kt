package com.openscaffoldlabs.spokanegolf.core.voice

import com.openscaffoldlabs.spokanegolf.core.LeaderboardRow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class StandingsLinesTest {
    private fun row(rank: Int, name: String, thru: Int, toPar: Int, tied: Boolean = false) =
        LeaderboardRow(rank, name.lowercase(), name, thru, 4 * thru + toPar, toPar, tied)

    @Test fun nobodyHasScoredSoThereAreNoLines() {
        assertTrue(StandingsLines.lines(emptyList()).isEmpty())
        assertTrue(StandingsLines.lines(listOf(row(1, "Dale", 0, 0))).isEmpty())
    }

    @Test fun readsPlaceNameScoreAndHolesPlayed() {
        val lines = StandingsLines.lines(listOf(row(1, "Dale", 5, -1), row(2, "Ben", 5, 2), row(3, "Cal", 4, 0)))
        assertEquals(
            listOf("First, Dale, 1 under, through 5", "Second, Ben, 2 over, through 5", "Third, Cal, even, through 4"),
            lines,
        )
    }

    @Test fun tiesAreSaidAndOnlyTheTopThreeAreRead() {
        val lines = StandingsLines.lines(listOf(row(1, "A", 3, 0, true), row(1, "B", 3, 0, true), row(3, "C", 3, 1), row(4, "D", 3, 2)))
        assertEquals(3, lines.size)
        assertEquals("Tied for First, A, even, through 3", lines[0])
    }

    @Test fun feedsTheStandingsReplyInBothModes() {
        val reply = VoiceCaddieReplyBuilder.standingsReply(StandingsLines.lines(listOf(row(1, "Dale", 2, 0))))
        assertTrue(reply.text.startsWith("First, Dale"))
        for (word in VoiceCaddieReplyBuilder.competitionForbiddenWords) assertTrue(word, !reply.text.lowercase().contains(word))
    }
}
