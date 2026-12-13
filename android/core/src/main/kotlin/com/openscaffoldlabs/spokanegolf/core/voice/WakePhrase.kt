package com.openscaffoldlabs.spokanegolf.core.voice

/** The "Hey Spokane" wake phrase. Recognizers hand over the whole running transcript; this finds the command after it. */
object WakePhrase {
    const val PHRASE = "hey spokane"

    /**
     * The command spoken after the last wake phrase, trimmed of spaces and punctuation, or null when the transcript has no
     * wake phrase. An empty string means the golfer said only the phrase so far.
     */
    fun strip(transcript: String): String? {
        val at = transcript.lowercase().lastIndexOf(PHRASE)
        if (at < 0) return null
        val after = transcript.substring(minOf(transcript.length, at + PHRASE.length))
        return after.trim { it.isWhitespace() || isPunctuation(it) }
    }

    private fun isPunctuation(ch: Char): Boolean = when (Character.getType(ch).toByte()) {
        Character.CONNECTOR_PUNCTUATION, Character.DASH_PUNCTUATION, Character.START_PUNCTUATION, Character.END_PUNCTUATION,
        Character.INITIAL_QUOTE_PUNCTUATION, Character.FINAL_QUOTE_PUNCTUATION, Character.OTHER_PUNCTUATION,
        -> true
        else -> false
    }
}
