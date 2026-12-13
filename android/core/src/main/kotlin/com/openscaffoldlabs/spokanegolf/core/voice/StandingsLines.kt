package com.openscaffoldlabs.spokanegolf.core.voice

import com.openscaffoldlabs.spokanegolf.core.LeaderboardRow
import kotlin.math.abs

/**
 * Turns leaderboard rows into the short sentences the Voice Caddie reads for "how am I doing". Standings are scores, not
 * advice, so the same lines are used with Competition Mode on or off. Gross, as the leaderboard is.
 */
object StandingsLines {
    const val MAX_LINES = 3

    fun lines(rows: List<LeaderboardRow>): List<String> {
        val played = rows.filter { it.thru > 0 }
        if (played.isEmpty()) return emptyList()
        return played.take(MAX_LINES).map { row ->
            val place = (if (row.isTied) "Tied for " else "") + ordinal(row.rank)
            "$place, ${row.name}, ${toPar(row.toPar)}, through ${row.thru}"
        }
    }

    fun toPar(toPar: Int): String = when {
        toPar == 0 -> "even"
        toPar > 0 -> "$toPar over"
        else -> "${abs(toPar)} under"
    }

    private fun ordinal(rank: Int): String = when (rank) {
        1 -> "first"
        2 -> "second"
        3 -> "third"
        else -> "${rank}th"
    }.replaceFirstChar { it.uppercase() }
}
