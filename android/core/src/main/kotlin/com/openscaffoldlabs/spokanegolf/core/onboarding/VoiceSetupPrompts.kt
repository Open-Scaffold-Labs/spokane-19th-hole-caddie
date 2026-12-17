package com.openscaffoldlabs.spokanegolf.core.onboarding

import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.voice.TypicalMiss

/** Every sentence voice setup speaks. The iPhone app carries the same text, so both phones sound alike. */
object VoiceSetupPrompts {
    const val GREETING = "Let's get you set up. You can say skip, repeat, or go back any time."
    const val NAME_NEEDED = "I do need something to call you on the scorecard. A first name is fine."
    const val OFFER_TYPING = "Still not getting it. Say it once more, or say switch to typing."
    const val FIRST_QUESTION = "That's the first question."
    const val CHANGE_PROMPT = "Okay. Say change and a field name, like change handicap, or say save."
    const val REVIEW_HINT = "Say save to finish, or change and the field you want to fix."

    fun question(field: VoiceSetupField): String = when (field) {
        VoiceSetupField.NAME -> "What should I call you?"
        VoiceSetupField.PASS_ID -> "Do you have a Spokane Course Pass ID? Read it out, or say skip."
        VoiceSetupField.HANDICAP -> "What's your handicap index? Say a number, scratch, or just getting started. Or say skip."
        VoiceSetupField.HOME_COURSE -> "Which Spokane course do you play most? Downriver, Esmeralda, Indian Canyon, or the Creek at Qualchan."
        VoiceSetupField.DRIVER -> "About how far do you carry your driver, in yards? Or say skip."
        VoiceSetupField.MISS -> "What's your typical miss? Left, right, short, long, or pretty straight."
        VoiceSetupField.GAMES -> "Which games do you like to play? Nassau, skins, match play, stableford, best ball, or wolf. Or say none."
    }

    /** A short, rephrased nudge after something was not understood. */
    fun hint(field: VoiceSetupField): String = when (field) {
        VoiceSetupField.NAME -> "Sorry, I didn't catch a name. Just say your first name, like Dale."
        VoiceSetupField.PASS_ID -> "I didn't get a pass ID. Read the letters and numbers one at a time, or say skip."
        VoiceSetupField.HANDICAP -> "I didn't catch a handicap. Try a number like twelve point four, or say scratch, just getting started, or skip."
        VoiceSetupField.HOME_COURSE -> "I only know the four City courses. Say Downriver, Esmeralda, Indian Canyon, or Creek at Qualchan, or say skip."
        VoiceSetupField.DRIVER -> "Try a distance like two fifty, or say skip."
        VoiceSetupField.MISS -> "Try left, right, short, long, or straight."
        VoiceSetupField.GAMES -> "Name any of Nassau, skins, match play, stableford, best ball, or wolf. Or say none."
    }

    /** What was heard, said back before the next question. */
    fun acknowledgement(field: VoiceSetupField, values: VoiceSetupValues): String = when (field) {
        VoiceSetupField.NAME -> "Got it, ${firstName(values.name ?: "")}."
        VoiceSetupField.PASS_ID -> values.coursePassID?.let { "Pass ID ${spelledOut(it)}." } ?: "No pass ID, that's fine."
        VoiceSetupField.HANDICAP -> {
            val handicap = values.handicap
            when {
                handicap == null -> "No problem, I'll use a typical handicap."
                handicap.range == HandicapRange.JUST_GETTING_STARTED -> "Just getting started. Welcome."
                handicap.tenths == 0 -> "Scratch. Nice."
                else -> "Handicap ${handicap.spoken}."
            }
        }
        VoiceSetupField.HOME_COURSE -> values.homeCourseName?.let { "Home course, $it." } ?: "No home course for now."
        VoiceSetupField.DRIVER -> values.driverYards?.let { "Driver, $it yards." } ?: "No problem, I'll estimate it from your handicap."
        VoiceSetupField.MISS -> values.typicalMiss?.let { "Typical miss, ${spokenMiss(it)}." } ?: "Okay, I'll leave that for now."
        VoiceSetupField.GAMES -> {
            val games = values.favoriteGames
            when {
                games == null -> "Okay, I'll keep the usual games."
                games.isEmpty() -> "No favorites yet."
                else -> "${joinList(games.map { it.displayName })}."
            }
        }
    }

    /** The final review, read aloud. */
    fun reviewSpeech(values: VoiceSetupValues): String {
        val parts = mutableListOf("Here's what I have.")
        for (field in VoiceSetupField.entries) parts += "${field.label}: ${values.spokenValue(field)}."
        parts += "Say save if that's right, or say change and a field name."
        return parts.joinToString(" ")
    }

    // ---- Small helpers shared with the parser and the screen ---------------------------------------------------------

    fun firstName(name: String): String = name.split(" ").firstOrNull { it.isNotEmpty() } ?: name

    /** "AB12" -> "A B 1 2", so the speech engine reads it one character at a time. */
    fun spelledOut(text: String): String = text.map { it.toString() }.joinToString(" ")

    /** "Nassau", "Nassau and Skins", "Nassau, Skins and Wolf". */
    fun joinList(items: List<String>): String = when (items.size) {
        0 -> ""
        1 -> items[0]
        2 -> "${items[0]} and ${items[1]}"
        else -> items.dropLast(1).joinToString(", ") + " and " + items.last()
    }

    fun spokenRange(range: HandicapRange): String = when (range) {
        HandicapRange.ZERO_TO_FIVE -> "0 to 5"
        HandicapRange.SIX_TO_TEN -> "6 to 10"
        HandicapRange.ELEVEN_TO_FIFTEEN -> "11 to 15"
        HandicapRange.SIXTEEN_TO_TWENTY -> "16 to 20"
        HandicapRange.TWENTY_ONE_PLUS -> "21 and up"
        HandicapRange.JUST_GETTING_STARTED -> "just getting started"
    }

    fun spokenMiss(miss: TypicalMiss): String = if (miss == TypicalMiss.STRAIGHT) "pretty straight" else miss.name.lowercase()
}
