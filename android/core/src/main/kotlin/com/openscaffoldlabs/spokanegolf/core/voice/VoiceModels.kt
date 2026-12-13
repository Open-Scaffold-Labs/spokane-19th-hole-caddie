package com.openscaffoldlabs.spokanegolf.core.voice

import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourse
import kotlinx.serialization.Serializable

/** One shot spoken by the golfer. Every field is optional except the hole; the parser fills what it heard. */
@Serializable
data class ShotDraft(
    val hole: Int,
    val club: Club? = null,
    /** Yards to the pin before the shot ("165 out"). */
    val yardsToPinBefore: Int? = null,
    /** How far the shot went ("driver, fairway, 265"). */
    val shotLengthYards: Int? = null,
    val resultLie: LieType? = null,
    /** Lie the ball was in when hit ("sand wedge from the bunker"). */
    val startLie: LieType? = null,
    val miss: MissDirection? = null,
    val penaltyStrokes: Int = 0,
    /** Putt length in feet, only for the putter. */
    val puttLengthFeet: Int? = null,
    /** Feet left to the hole after a non-putt shot ("sand wedge, 12 feet"). */
    val leaveFeet: Int? = null,
    /** True when the result changes the stroke count in a way that needs a tap, not just silence (out of bounds). */
    val requiresTapToCommit: Boolean = false,
    /** True when a bare number could not be placed with certainty (yards to the pin or shot length). */
    val distanceIsGuess: Boolean = false,
    val note: String? = null,
) {
    /** Short chip summary, for example "7i · 150 out · short right". */
    val summary: String
        get() {
            val parts = mutableListOf<String>()
            club?.let { parts += it.shortName }
            yardsToPinBefore?.let { parts += "$it out" }
            shotLengthYards?.let { parts += "$it yd" }
            puttLengthFeet?.let { parts += "$it ft putt" }
            leaveFeet?.let { parts += "$it ft left" }
            startLie?.let { parts += "from ${it.displayName}" }
            resultLie?.let { parts += it.displayName }
            miss?.let { parts += it.displayName }
            if (penaltyStrokes > 0) parts += "+$penaltyStrokes penalty"
            return parts.joinToString(" · ")
        }
}

/** One hole result spoken by the golfer. */
data class HoleDraft(
    val hole: Int,
    /** Final strokes for the hole. Null while the par is unknown and only a relative score ("double bogey") was heard. */
    val strokes: Int? = null,
    /** Strokes relative to par as spoken ("birdie" = -1). Null when the golfer gave an explicit count. */
    val relativeToPar: Int? = null,
    val putts: Int? = null,
    val greenInRegulation: GirValue = GirValue.UNKNOWN,
    val missDirection: MissDirection? = null,
    val penaltyStrokes: Int = 0,
) {
    /** Fills [greenInRegulation] from strokes, putts and par when the golfer did not say it. A stated value always wins. */
    fun inferringGir(par: Int?): HoleDraft {
        if (greenInRegulation != GirValue.UNKNOWN) return this
        if (strokes == null || putts == null || par == null) return this
        return copy(greenInRegulation = if (strokes - putts <= par - 2) GirValue.INFERRED_YES else GirValue.INFERRED_NO)
    }

    val summary: String
        get() {
            val parts = mutableListOf<String>()
            if (strokes != null) parts += "Hole $hole: $strokes"
            else if (relativeToPar != null) parts += "Hole $hole: ${relativeName(relativeToPar)}"
            else parts += "Hole $hole"
            putts?.let { parts += "$it ${if (it == 1) "putt" else "putts"}" }
            when (greenInRegulation) {
                GirValue.YES -> parts += "hit the green"
                GirValue.NO -> parts += "missed the green" + (missDirection?.let { " ${it.displayName}" } ?: "")
                GirValue.INFERRED_YES -> parts += "green in regulation (inferred)"
                GirValue.INFERRED_NO -> parts += "no green in regulation (inferred)"
                GirValue.UNKNOWN -> Unit
            }
            return parts.joinToString(" · ")
        }

    companion object {
        fun relativeName(relative: Int): String = when {
            relative < -3 -> "${-relative} under"
            relative == -3 -> "albatross"
            relative == -2 -> "eagle"
            relative == -1 -> "birdie"
            relative == 0 -> "par"
            relative == 1 -> "bogey"
            relative == 2 -> "double bogey"
            relative == 3 -> "triple bogey"
            else -> "$relative over"
        }
    }
}

enum class VoiceQuery { DISTANCE_TO_PIN, WHICH_HOLE, CLUB_SUGGESTION, REPEAT_LAST, GAME_STANDINGS }

/** Which part of the green a distance question names. Null on a query means the golfer did not name one. */
enum class DistanceEdge { FRONT, CENTER, BACK }

/** What an onboarding sentence told us ("I'm a 14 handicap, play Downriver, hit my driver 240, miss right"). */
data class OnboardingIntake(
    val handicap: Int? = null,
    val handicapRange: HandicapRange? = null,
    val course: SpokaneCourse? = null,
    val driverYards: Int? = null,
    val typicalMiss: TypicalMiss? = null,
) {
    val filledSlotCount: Int
        get() = listOf(handicapRange != null, course != null, driverYards != null, typicalMiss != null).count { it }
}

sealed interface ParsedVoiceCommand {
    data class Shot(val draft: ShotDraft) : ParsedVoiceCommand
    data class HoleResult(val draft: HoleDraft) : ParsedVoiceCommand
    data class SetHole(val hole: Int) : ParsedVoiceCommand
    data object NextHole : ParsedVoiceCommand

    /** Not in the Swift parser; added for Android hole navigation. */
    data object PreviousHole : ParsedVoiceCommand
    data object Undo : ParsedVoiceCommand
    data object Redo : ParsedVoiceCommand
    data class EditLastClub(val club: Club) : ParsedVoiceCommand
    data class Note(val text: String) : ParsedVoiceCommand

    /** A question. [edge] is set only for a distance question that names the front, center or back of the green. */
    data class Query(val query: VoiceQuery, val edge: DistanceEdge? = null) : ParsedVoiceCommand
    data class SetCompetitionMode(val on: Boolean) : ParsedVoiceCommand
    data class Onboarding(val intake: OnboardingIntake) : ParsedVoiceCommand
    data class Unknown(val transcript: String) : ParsedVoiceCommand
}

/** A single short question the app asks instead of guessing. */
sealed interface VoiceQuestion {
    val text: String

    /** The hole's par is not published, so a relative score ("double bogey") cannot become strokes. */
    data class NeedsPar(val hole: Int) : VoiceQuestion {
        override val text: String get() = "I don't have par for hole $hole yet. How many strokes?"
    }

    /** A bare number that could be yards to the pin or shot length. */
    data class DistanceMeaning(val yards: Int) : VoiceQuestion {
        override val text: String get() = "$yards to the pin, or $yards hit?"
    }

    /** Strokes were out of range or contradicted the putts. */
    data class CheckStrokes(val hole: Int) : VoiceQuestion {
        override val text: String get() = "That score for hole $hole looks off. How many strokes?"
    }
}

enum class ParserStage { LEXICON }

data class ParseOutcome(
    val command: ParsedVoiceCommand,
    /** 0 to 1. At least 0.85 with all required slots may auto-commit; 0.5 to 0.85 waits for a tap; below 0.5 is "didn't catch that". */
    val confidence: Double,
    val stage: ParserStage = ParserStage.LEXICON,
    val needsQuestion: VoiceQuestion? = null,
    /** Plain notes for the chip ("260 is long for a 7 iron"). */
    val warnings: List<String> = emptyList(),
    val normalizedTranscript: String = "",
) {
    init {
        require(confidence in 0.0..1.0) { "confidence must be 0..1; use ParseOutcome.of to clamp" }
    }

    /** True when the app may log this without a tap. */
    val canAutoCommit: Boolean
        get() {
            if (needsQuestion != null) return false
            if (confidence < AUTO_COMMIT_THRESHOLD) return false
            return when (val c = command) {
                is ParsedVoiceCommand.Shot -> !c.draft.requiresTapToCommit && !c.draft.distanceIsGuess
                is ParsedVoiceCommand.HoleResult -> c.draft.strokes != null && c.draft.strokes < 8
                is ParsedVoiceCommand.Unknown, is ParsedVoiceCommand.Onboarding, is ParsedVoiceCommand.SetCompetitionMode -> false
                else -> true
            }
        }

    val isLowConfidence: Boolean get() = confidence < LOW_CONFIDENCE_THRESHOLD

    companion object {
        const val AUTO_COMMIT_THRESHOLD = 0.85
        const val LOW_CONFIDENCE_THRESHOLD = 0.5

        /** Builds an outcome with the confidence clamped to 0..1. */
        fun of(
            command: ParsedVoiceCommand,
            confidence: Double,
            needsQuestion: VoiceQuestion? = null,
            warnings: List<String> = emptyList(),
            normalizedTranscript: String = "",
        ): ParseOutcome = ParseOutcome(
            command, confidence.coerceIn(0.0, 1.0), ParserStage.LEXICON, needsQuestion, warnings, normalizedTranscript,
        )
    }
}

data class VoiceContext(
    val intent: Intent = Intent.ROUND,
    val currentHole: Int = 1,
    val par: Int? = null,
    val bagClubs: List<Club> = emptyList(),
    val competitionMode: Boolean = false,
    /** Set when the app asked a question and the next utterance is the answer. */
    val pendingQuestion: VoiceQuestion? = null,
    /** Hole draft carried over while waiting for the strokes answer. */
    val pendingHole: HoleDraft? = null,
    /** Shot draft carried over while waiting for "to the pin, or hit?". */
    val pendingShot: ShotDraft? = null,
) {
    enum class Intent { ROUND, ONBOARDING }

    /** The hole used by the parser, always inside 1..18. */
    val hole: Int get() = currentHole.coerceIn(ScoreRules.HOLE_RANGE.first, ScoreRules.HOLE_RANGE.last)
}
