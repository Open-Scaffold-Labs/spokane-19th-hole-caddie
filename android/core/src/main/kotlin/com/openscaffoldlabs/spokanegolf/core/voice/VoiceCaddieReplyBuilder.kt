package com.openscaffoldlabs.spokanegolf.core.voice

import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.GreenDistances

/** What the phone should do with a reply when no earbuds are connected. */
enum class ReplyHaptic { NONE, SHORT_TAP, LONG_TAP }

/**
 * One reply. [containsAdvice] is true when the text carries club or plays-like advice; such a reply must never be shown
 * or spoken again while Competition Mode is on (see [VoiceCommandGate.mayReplay]).
 */
data class VoiceReply(val text: String, val haptic: ReplyHaptic = ReplyHaptic.SHORT_TAP, val containsAdvice: Boolean = false) {
    /** Short version for earbuds: at most [MAX_SPOKEN_WORDS] words. */
    val spoken: String = truncateToWords(text, MAX_SPOKEN_WORDS)

    companion object {
        const val MAX_SPOKEN_WORDS = 12

        internal fun truncateToWords(text: String, limit: Int): String {
            val words = text.split(' ').filter { it.isNotEmpty() }
            return if (words.size > limit) words.take(limit).joinToString(" ") else text
        }
    }
}

/** What the app knows when the golfer asks "how far". */
data class DistanceReading(
    val distances: GreenDistances?,
    /** Weak GPS: no number is given. */
    val isWeakGps: Boolean = false,
    /** Estimated elevation change to the green in feet (positive = uphill). Ignored in Competition Mode. */
    val elevationDeltaFeet: Double? = null,
    /** Club the golfer's own distances point to. Ignored in Competition Mode. */
    val suggestedClub: Club? = null,
)

/**
 * Builds every spoken or shown Voice Caddie reply from fixed templates. Competition Mode is enforced here, in core, not in
 * a view: when it is on, only flat GPS distances can come out. No elevation, plays-like, club advice or tendencies.
 */
object VoiceCaddieReplyBuilder {
    const val COMPETITION_CLUB_REFUSAL = "Competition mode is on. I can't suggest a club."
    const val WEAK_GPS = "GPS is weak. Try again in the open."
    const val NO_FIX = "I can't find you on the course yet."
    const val NO_MAPPED_GREEN = "I don't have a mapped green for this hole."
    const val DID_NOT_CATCH = "Didn't catch that. Try again or type it."
    const val NO_STANDINGS = "No standings yet. Log a few scores first."

    /** Words that must never appear in a Competition Mode distance reply. */
    val competitionForbiddenWords: List<String> = listOf(
        "plays", "elevation", "uphill", "downhill", "smooth", "tendency", "tendencies", "iron", "wood", "wedge", "driver", "hybrid", "club",
    )

    /**
     * Distance answer. A named [edge] gives just that number ("Front 158."); otherwise front, center and back. In
     * Competition Mode only flat numbers come out and the elevation and club inputs are not read.
     */
    fun distanceReply(reading: DistanceReading, competitionMode: Boolean, edge: DistanceEdge? = null): VoiceReply {
        if (reading.isWeakGps) return VoiceReply(WEAK_GPS, ReplyHaptic.SHORT_TAP)
        val d = reading.distances ?: return VoiceReply(NO_MAPPED_GREEN, ReplyHaptic.SHORT_TAP)
        if (edge != null) {
            val text = when (edge) {
                DistanceEdge.FRONT -> "Front ${d.front}."
                DistanceEdge.CENTER -> "Center ${d.center}."
                DistanceEdge.BACK -> "Back ${d.back}."
            }
            return VoiceReply(text, ReplyHaptic.LONG_TAP)
        }
        val flat = "Front ${d.front}, center ${d.center}, back ${d.back}."
        if (competitionMode) return VoiceReply(flat, ReplyHaptic.LONG_TAP)
        var text = "${d.center} to the center"
        var advice = false
        val delta = reading.elevationDeltaFeet
        if (delta != null && kotlin.math.abs(delta) >= 3) {
            val plays = PlaysLikeCalculator(competitionMode = false).playsLikeYards(d.center, delta)
            if (plays != d.center) {
                text += ", plays $plays ${if (delta > 0) "uphill" else "downhill"}"
                advice = true
            }
        }
        text += ". $flat"
        reading.suggestedClub?.let {
            text += " Smooth ${it.displayName.lowercase()}."
            advice = true
        }
        return VoiceReply(text, ReplyHaptic.LONG_TAP, containsAdvice = advice)
    }

    /** "What club?" in either mode. */
    fun clubReply(club: Club?, competitionMode: Boolean): VoiceReply {
        if (competitionMode) return VoiceReply(COMPETITION_CLUB_REFUSAL, ReplyHaptic.SHORT_TAP)
        if (club == null) return VoiceReply("I need a few more logged shots before I suggest a club.", ReplyHaptic.SHORT_TAP)
        return VoiceReply("Smooth ${club.displayName.lowercase()}.", ReplyHaptic.SHORT_TAP, containsAdvice = true)
    }

    fun holeReply(hole: Int): VoiceReply = VoiceReply("You're on hole $hole.", ReplyHaptic.SHORT_TAP)

    /**
     * Standings answer from lines the app already computed ("Dale leads, 3 up"). Standings are scores, not advice, so
     * they read the same in both modes.
     */
    fun standingsReply(lines: List<String>): VoiceReply {
        val cleaned = lines.map { it.trim().trimEnd('.') }.filter { it.isNotEmpty() }
        if (cleaned.isEmpty()) return VoiceReply(NO_STANDINGS, ReplyHaptic.SHORT_TAP)
        return VoiceReply(cleaned.joinToString(". ") + ".", ReplyHaptic.SHORT_TAP)
    }

    /** Confirmation after a parsed command is committed. Never gives advice, so it is the same in both modes. */
    fun loggedReply(command: ParsedVoiceCommand): VoiceReply = when (command) {
        is ParsedVoiceCommand.Shot -> {
            val summary = command.draft.summary
            VoiceReply(if (summary.isEmpty()) "Shot logged." else "Logged $summary.", ReplyHaptic.SHORT_TAP)
        }
        is ParsedVoiceCommand.HoleResult -> {
            val strokes = command.draft.strokes
            if (strokes != null) VoiceReply("Hole ${command.draft.hole}: $strokes logged.", ReplyHaptic.SHORT_TAP)
            else VoiceReply("Hole ${command.draft.hole} noted.", ReplyHaptic.SHORT_TAP)
        }
        is ParsedVoiceCommand.SetHole -> holeReply(command.hole)
        ParsedVoiceCommand.NextHole -> VoiceReply("Next hole.", ReplyHaptic.SHORT_TAP)
        ParsedVoiceCommand.PreviousHole -> VoiceReply("Previous hole.", ReplyHaptic.SHORT_TAP)
        ParsedVoiceCommand.Undo -> VoiceReply("Undone.", ReplyHaptic.SHORT_TAP)
        ParsedVoiceCommand.Redo -> VoiceReply("Restored.", ReplyHaptic.SHORT_TAP)
        is ParsedVoiceCommand.EditLastClub -> VoiceReply("Changed to ${command.club.displayName.lowercase()}.", ReplyHaptic.SHORT_TAP)
        is ParsedVoiceCommand.Note -> VoiceReply("Note saved.", ReplyHaptic.SHORT_TAP)
        is ParsedVoiceCommand.Query -> VoiceReply("", ReplyHaptic.NONE)
        is ParsedVoiceCommand.SetCompetitionMode ->
            VoiceReply(if (command.on) "Competition mode on." else "Competition mode off.", ReplyHaptic.SHORT_TAP)
        is ParsedVoiceCommand.Onboarding -> VoiceReply("Got it. Check the details below.", ReplyHaptic.SHORT_TAP)
        is ParsedVoiceCommand.Unknown -> VoiceReply(DID_NOT_CATCH, ReplyHaptic.SHORT_TAP)
    }

    /** Question the app asks instead of guessing. */
    fun questionReply(question: VoiceQuestion): VoiceReply = VoiceReply(question.text, ReplyHaptic.SHORT_TAP)
}
