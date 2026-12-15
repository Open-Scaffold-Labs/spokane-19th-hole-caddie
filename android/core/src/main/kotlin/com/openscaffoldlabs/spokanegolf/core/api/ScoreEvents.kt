package com.openscaffoldlabs.spokanegolf.core.api

/**
 * One score-history entry as a sentence, worded exactly as the web client and the iPhone app word it, so the record
 * reads the same on every screen. A clear carries no strokes; every other kind does. [nameOf] turns a golfer id into
 * the name the group sees.
 */
fun ScoreEvent.sentence(nameOf: (String) -> String): String {
    val who = nameOf(golferId)
    val by = if (actorGolferId == golferId) "" else " by ${nameOf(actorGolferId)}"
    return when (kind) {
        "entered" -> "$who entered ${strokes ?: 0} on hole $hole$by"
        "corrected" -> "$who's hole $hole was corrected to ${strokes ?: 0}$by"
        "cleared" -> "$who's hole $hole was cleared$by"
        "restored" -> "$who's hole $hole was restored at ${strokes ?: 0}$by"
        // A kind from a newer server still reads plainly instead of vanishing.
        else -> "$who's hole $hole changed$by"
    }
}
