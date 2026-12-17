package com.openscaffoldlabs.spokanegolf.core.onboarding

import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourses
import com.openscaffoldlabs.spokanegolf.core.voice.TypicalMiss

/** One question in voice setup, in the order they are asked. Mirrors the Swift VoiceSetupField. */
enum class VoiceSetupField(val label: String) {
    NAME("Name"),
    PASS_ID("Pass ID"),
    HANDICAP("Handicap"),
    HOME_COURSE("Home course"),
    DRIVER("Driver"),
    MISS("Typical miss"),
    GAMES("Favorite games");

    /** Only the name has no "skip": every scorecard needs something to call the golfer. */
    val isRequired: Boolean get() = this == NAME

    val next: VoiceSetupField? get() = entries.getOrNull(ordinal + 1)
    val previous: VoiceSetupField? get() = entries.getOrNull(ordinal - 1)

    /** 1-based position, for "Question 3 of 7". */
    val number: Int get() = ordinal + 1

    companion object {
        val count: Int get() = entries.size
    }
}

/** A spoken handicap. The index is kept in tenths so 12.4 stays exact; only the range is saved to the profile. */
data class VoiceHandicap(val tenths: Int?, val range: HandicapRange) {
    val index: Double? get() = tenths?.let { it / 10.0 }

    /** "12.4", "+2.0" or "0.0". */
    val indexText: String?
        get() = tenths?.let { "${if (it < 0) "+" else ""}${Math.abs(it) / 10}.${Math.abs(it) % 10}" }

    /** Shown in the summary: "12.4 (11 to 15)", "Just getting started", or the bare range. */
    val summary: String
        get() {
            if (range == HandicapRange.JUST_GETTING_STARTED) return range.displayName
            val text = indexText ?: return range.displayName
            return "$text (${range.displayName})"
        }

    /** Said aloud: "12.4, 11 to 15". */
    val spoken: String
        get() {
            if (range == HandicapRange.JUST_GETTING_STARTED) return "just getting started"
            val text = indexText ?: return VoiceSetupPrompts.spokenRange(range)
            return "${text.replace("+", "plus ")}, ${VoiceSetupPrompts.spokenRange(range)}"
        }

    companion object {
        /** A spoken index mapped to the existing range buckets. Plus handicaps (below zero) land in 0 to 5. */
        fun fromTenths(tenths: Int): VoiceHandicap = VoiceHandicap(tenths, rangeFor(tenths))

        private fun rangeFor(tenths: Int): HandicapRange {
            if (tenths < 0) return HandicapRange.ZERO_TO_FIVE
            return when ((tenths + 5) / 10) {
                in Int.MIN_VALUE..5 -> HandicapRange.ZERO_TO_FIVE
                in 6..10 -> HandicapRange.SIX_TO_TEN
                in 11..15 -> HandicapRange.ELEVEN_TO_FIFTEEN
                in 16..20 -> HandicapRange.SIXTEEN_TO_TWENTY
                else -> HandicapRange.TWENTY_ONE_PLUS
            }
        }
    }
}

/** What voice setup has captured so far. A field is "answered" when it has a value or was skipped. */
data class VoiceSetupValues(
    val name: String? = null,
    val coursePassID: String? = null,
    val handicap: VoiceHandicap? = null,
    /** Slug of one of the four City courses. */
    val homeCourse: String? = null,
    val driverYards: Int? = null,
    val typicalMiss: TypicalMiss? = null,
    /** Null until asked. An empty list means "none". */
    val favoriteGames: List<GameKind>? = null,
    val skipped: Set<VoiceSetupField> = emptySet(),
) {
    fun hasValue(field: VoiceSetupField): Boolean = when (field) {
        VoiceSetupField.NAME -> name != null
        VoiceSetupField.PASS_ID -> coursePassID != null
        VoiceSetupField.HANDICAP -> handicap != null
        VoiceSetupField.HOME_COURSE -> homeCourse != null
        VoiceSetupField.DRIVER -> driverYards != null
        VoiceSetupField.MISS -> typicalMiss != null
        VoiceSetupField.GAMES -> favoriteGames != null
    }

    fun isAnswered(field: VoiceSetupField): Boolean = hasValue(field) || field in skipped

    /** Forgets the answer to one field, so it can be asked again. */
    fun cleared(field: VoiceSetupField): VoiceSetupValues {
        val base = copy(skipped = skipped - field)
        return when (field) {
            VoiceSetupField.NAME -> base.copy(name = null)
            VoiceSetupField.PASS_ID -> base.copy(coursePassID = null)
            VoiceSetupField.HANDICAP -> base.copy(handicap = null)
            VoiceSetupField.HOME_COURSE -> base.copy(homeCourse = null)
            VoiceSetupField.DRIVER -> base.copy(driverYards = null)
            VoiceSetupField.MISS -> base.copy(typicalMiss = null)
            VoiceSetupField.GAMES -> base.copy(favoriteGames = null)
        }
    }

    /** Marks a field as skipped. Whatever it held is dropped. */
    fun skipping(field: VoiceSetupField): VoiceSetupValues = cleared(field).let { it.copy(skipped = it.skipped + field) }

    val homeCourseName: String? get() = homeCourse?.let { SpokaneCourses.bySlug(it)?.displayName }

    /** The value as shown in a summary row. */
    fun displayValue(field: VoiceSetupField): String = when (field) {
        VoiceSetupField.NAME -> name ?: "Not set"
        VoiceSetupField.PASS_ID -> coursePassID ?: if (field in skipped) "None" else "Not set"
        VoiceSetupField.HANDICAP -> handicap?.summary ?: if (field in skipped) "Not set" else "Not asked yet"
        VoiceSetupField.HOME_COURSE -> homeCourseName ?: if (field in skipped) "Not set" else "Not asked yet"
        VoiceSetupField.DRIVER -> driverYards?.let { "$it yd" } ?: if (field in skipped) "Estimated from handicap" else "Not asked yet"
        VoiceSetupField.MISS -> typicalMiss?.displayName ?: if (field in skipped) "Not set" else "Not asked yet"
        VoiceSetupField.GAMES -> favoriteGames?.let { games ->
            if (games.isEmpty()) "None" else games.joinToString(", ") { it.displayName }
        } ?: if (field in skipped) "Keep the usual" else "Not asked yet"
    }

    /** The value as read aloud in the final review. */
    fun spokenValue(field: VoiceSetupField): String = when (field) {
        VoiceSetupField.NAME -> name ?: "not set"
        VoiceSetupField.PASS_ID -> coursePassID?.let { VoiceSetupPrompts.spelledOut(it) } ?: "none"
        VoiceSetupField.HANDICAP -> handicap?.spoken ?: "not set"
        VoiceSetupField.HOME_COURSE -> homeCourseName ?: "not set"
        VoiceSetupField.DRIVER -> driverYards?.let { "$it yards" } ?: "estimated from your handicap"
        VoiceSetupField.MISS -> typicalMiss?.let { VoiceSetupPrompts.spokenMiss(it) } ?: "not set"
        VoiceSetupField.GAMES -> favoriteGames?.takeIf { it.isNotEmpty() }
            ?.let { games -> VoiceSetupPrompts.joinList(games.map { it.displayName }) } ?: "none"
    }
}

/** Where the conversation is. */
sealed interface VoiceSetupPhase {
    data class Question(val field: VoiceSetupField) : VoiceSetupPhase
    data object Review : VoiceSetupPhase
    data object Finished : VoiceSetupPhase
    data object SwitchedToManual : VoiceSetupPhase
}

/** Everything that can happen to the conversation: speech or a tap. */
sealed interface VoiceSetupEvent {
    data object Start : VoiceSetupEvent
    data class Heard(val text: String) : VoiceSetupEvent
    data object Skip : VoiceSetupEvent
    data object Back : VoiceSetupEvent
    data object RepeatPrompt : VoiceSetupEvent

    /** A tap on a captured row: hand the field to the manual form. */
    data class EditByHand(val field: VoiceSetupField) : VoiceSetupEvent
    data object SwitchToTyping : VoiceSetupEvent

    /** The Save button in the review. */
    data object Confirm : VoiceSetupEvent
}

/** What the screen should do next. */
sealed interface VoiceSetupEffect {
    /** Say this, then listen for the answer (unless [VoiceSetupConversation.listensAfterSpeaking] is false). */
    data class Speak(val text: String) : VoiceSetupEffect

    /** Nothing to say; just keep listening. */
    data object Listen : VoiceSetupEffect

    /** The conversation is over; nothing to do. */
    data object Idle : VoiceSetupEffect

    /** Voice setup is done. Save these values. */
    data class Finished(val values: VoiceSetupValues) : VoiceSetupEffect

    /** Leave voice and continue in the manual form with what was captured. [focus] is the field to open. */
    data class SwitchToManual(val values: VoiceSetupValues, val focus: VoiceSetupField?) : VoiceSetupEffect
}
