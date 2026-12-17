package com.openscaffoldlabs.spokanegolf.core.onboarding

import com.openscaffoldlabs.spokanegolf.core.DefaultBag
import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourseAllowlist
import com.openscaffoldlabs.spokanegolf.core.voice.NumberWords
import com.openscaffoldlabs.spokanegolf.core.voice.TypicalMiss

/** What one spoken answer turned into. */
sealed interface VoiceSetupParse<out T> {
    data class Value<T>(val value: T) : VoiceSetupParse<T>
    data object Skipped : VoiceSetupParse<Nothing>
    data object NotUnderstood : VoiceSetupParse<Nothing>
}

/**
 * Pulls a clean value out of a spoken answer, one function per field. Pure text in, value out: no speech engine, no UI.
 * Home courses can only ever be one of the four City of Spokane courses. Mirrors the Swift VoiceSetupParser.
 */
object VoiceSetupParser {
    const val NAME_LIMIT = 40
    const val PASS_ID_LIMIT = 24
    const val MINIMUM_PASS_ID_LENGTH = 3
    val HEARD_DRIVER_RANGE = 50..500
    val HANDICAP_TENTHS_RANGE = -100..540

    // ---- Text helpers ------------------------------------------------------------------------------------------------

    /**
     * Lowercase words separated by single spaces. Apostrophes vanish ("don't" -> "dont"), a "+" becomes "plus", and a
     * period survives only between digits ("12.4").
     */
    fun normalize(text: String): String {
        val chars = text.lowercase().toCharArray()
        val out = StringBuilder()
        for ((index, ch) in chars.withIndex()) {
            when {
                ch == '\'' || ch == '’' || ch == '‘' -> Unit
                ch.isLetter() || ch.isDigit() -> out.append(ch)
                ch == '.' && index > 0 && index + 1 < chars.size && chars[index - 1].isDigit() && chars[index + 1].isDigit() -> out.append('.')
                ch == '+' -> out.append(" plus ")
                else -> out.append(' ')
            }
        }
        return out.toString().split(' ').filter { it.isNotEmpty() }.joinToString(" ")
    }

    internal fun words(text: String): List<String> = normalize(text).split(' ').filter { it.isNotEmpty() }

    /** Index of the first place [phrase] appears inside [tokens] as consecutive words. */
    internal fun find(phrase: List<String>, tokens: List<String>): Int? {
        if (phrase.isEmpty() || tokens.size < phrase.size) return null
        for (start in 0..(tokens.size - phrase.size)) {
            if (tokens.subList(start, start + phrase.size) == phrase) return start
        }
        return null
    }

    internal fun levenshtein(a: String, b: String): Int {
        if (a.isEmpty()) return b.length
        if (b.isEmpty()) return a.length
        var previous = IntArray(b.length + 1) { it }
        for (i in 1..a.length) {
            val current = IntArray(b.length + 1)
            current[0] = i
            for (j in 1..b.length) {
                val cost = if (a[i - 1] == b[j - 1]) 0 else 1
                current[j] = minOf(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            previous = current
        }
        return previous[b.length]
    }

    // ---- Skip --------------------------------------------------------------------------------------------------------

    private val skipExact: Set<String> = setOf(
        "skip", "skip it", "skip this", "skip that", "skip this one", "skip question", "skip the question", "next", "next question",
        "pass on that", "none", "no", "nope", "nah", "nothing", "not sure", "im not sure", "i dont know", "dont know", "no idea",
        "not yet", "later", "no thanks", "no thank you", "i have none", "i dont have one", "dont have one", "i dont have it",
        "dont have it", "i do not have one", "no pass", "no pass id", "no id", "no home course", "no handicap",
    )

    /** "skip", "none", "I don't have one", "not sure". */
    fun isSkip(normalized: String): Boolean {
        if (normalized in skipExact) return true
        return listOf("dont have", "do not have", "dont know", "not sure", "no idea").any { normalized.contains(it) }
    }

    /** "skip" said on its own, as a command rather than an answer. */
    fun isSkipCommand(normalized: String): Boolean = normalized in setOf(
        "skip", "skip it", "skip this", "skip that", "skip this one", "skip question", "skip the question", "next question", "pass on that",
    )

    // ---- Name --------------------------------------------------------------------------------------------------------

    private val namePrefixes: List<List<String>> = listOf(
        listOf("you", "can", "call", "me"), listOf("they", "call", "me"), listOf("my", "name", "is"), listOf("my", "names"),
        listOf("the", "name", "is"), listOf("name", "is"), listOf("call", "me"), listOf("this", "is"), listOf("i", "am"), listOf("im"),
        listOf("its"), listOf("it", "is"), listOf("hello"), listOf("hi"), listOf("hey"), listOf("um"), listOf("uh"), listOf("well"),
        listOf("so"), listOf("yes"), listOf("yeah"),
    )

    /** "my name is dale raaen" -> "Dale Raaen". Rejects empty answers, digits, and anything longer than four words. */
    fun parseName(text: String): VoiceSetupParse<String> {
        val normalized = normalize(text)
        if (normalized.isEmpty()) return VoiceSetupParse.NotUnderstood
        if (isSkip(normalized)) return VoiceSetupParse.Skipped
        val original = text.split(Regex("\\s+")).filter { it.isNotEmpty() }.toMutableList()
        val keys = original.map { cleanKey(it) }.toMutableList()
        if (keys in namePrefixes) return VoiceSetupParse.NotUnderstood
        var stripped = true
        while (stripped) {
            stripped = false
            for (prefix in namePrefixes) {
                if (keys.size > prefix.size && keys.subList(0, prefix.size) == prefix) {
                    repeat(prefix.size) { original.removeAt(0); keys.removeAt(0) }
                    stripped = true
                    break
                }
            }
        }
        while (keys.size > 1 && keys.last() in setOf("please", "thanks", "thank", "you", "okay", "ok")) {
            keys.removeAt(keys.lastIndex)
            original.removeAt(original.lastIndex)
        }
        val pieces = original.mapNotNull { token ->
            val cleaned = token.filter { it.isLetter() || it == '\'' || it == '-' || it == '’' }
            if (cleaned.any { it.isLetter() }) cleaned else null
        }
        val hasDigit = original.any { word -> word.any { it.isDigit() } }
        if (pieces.isEmpty() || pieces.size > 4 || hasDigit) return VoiceSetupParse.NotUnderstood
        return VoiceSetupParse.Value(pieces.joinToString(" ") { titleCase(it) }.take(NAME_LIMIT))
    }

    private fun cleanKey(token: String): String = normalize(token).replace(" ", "")

    private fun titleCase(word: String): String {
        val out = StringBuilder()
        var capitalizeNext = true
        for (ch in word) {
            if (ch == '\'' || ch == '-' || ch == '’') {
                out.append(ch)
                capitalizeNext = true
            } else if (capitalizeNext) {
                out.append(ch.toString().uppercase())
                capitalizeNext = false
            } else {
                out.append(ch.toString().lowercase())
            }
        }
        return out.toString()
    }

    // ---- Pass ID -----------------------------------------------------------------------------------------------------

    private val passOnes = mapOf(
        "zero" to "0", "oh" to "0", "one" to "1", "two" to "2", "three" to "3", "four" to "4", "five" to "5", "six" to "6",
        "seven" to "7", "eight" to "8", "nine" to "9",
    )
    private val passTeens = mapOf(
        "ten" to "10", "eleven" to "11", "twelve" to "12", "thirteen" to "13", "fourteen" to "14", "fifteen" to "15",
        "sixteen" to "16", "seventeen" to "17", "eighteen" to "18", "nineteen" to "19",
    )
    private val passTens = mapOf(
        "twenty" to 20, "thirty" to 30, "forty" to 40, "fourty" to 40, "fifty" to 50, "sixty" to 60, "seventy" to 70,
        "eighty" to 80, "ninety" to 90,
    )
    private val passFiller = setOf(
        "my", "pass", "id", "is", "its", "it", "number", "num", "the", "uh", "um", "spokane", "course", "card", "here", "okay", "ok",
        "so", "well", "please", "read", "as", "for", "yes", "yeah", "i", "and", "dash", "hyphen", "to", "of", "an", "that", "this",
        "hundred", "thousand",
    )

    /** "my pass is one two three double five" -> "12355". Letters and numbers only, uppercased, at most 24 characters. */
    fun parsePassID(text: String): VoiceSetupParse<String> {
        val normalized = normalize(text)
        if (normalized.isEmpty()) return VoiceSetupParse.NotUnderstood
        if (isSkip(normalized)) return VoiceSetupParse.Skipped
        val tokens = normalized.split(' ')
        val out = StringBuilder()
        var index = 0
        while (index < tokens.size) {
            val token = tokens[index]
            if (token == "double" || token == "triple") {
                val piece = tokens.getOrNull(index + 1)?.let { singleCharacter(it) }
                if (piece != null) {
                    out.append(piece.repeat(if (token == "double") 2 else 3))
                    index += 2
                } else {
                    index += 1
                }
                continue
            }
            if (token in passFiller) { index += 1; continue }
            val ten = passTens[token]
            if (ten != null) {
                val one = tokens.getOrNull(index + 1)?.let { passOnes[it] }
                if (one != null && one != "0") {
                    out.append(ten + one.toInt())
                    index += 2
                } else {
                    out.append(ten)
                    index += 1
                }
                continue
            }
            val digit = passOnes[token]
            val teen = passTeens[token]
            when {
                digit != null -> out.append(digit)
                teen != null -> out.append(teen)
                token.any { it.isDigit() } -> out.append(token.filter { it.isLetter() || it.isDigit() }.uppercase())
                token.length == 1 -> out.append(token.uppercase())
            }
            index += 1
        }
        if (out.length < MINIMUM_PASS_ID_LENGTH) return VoiceSetupParse.NotUnderstood
        return VoiceSetupParse.Value(out.toString().take(PASS_ID_LIMIT))
    }

    private fun singleCharacter(token: String): String? {
        passOnes[token]?.let { return it }
        if (token.length == 1 && (token[0].isLetter() || token[0].isDigit())) return token.uppercase()
        return null
    }

    // ---- Handicap ----------------------------------------------------------------------------------------------------

    private val beginnerPhrases = listOf(
        "just getting started", "getting started", "just started", "just starting", "starting out", "beginner", "new to golf",
        "never played", "brand new", "first time", "no handicap yet",
    )

    /** "twelve point four", "12.4", "scratch", "plus two", "single digit", "just getting started". */
    fun parseHandicap(text: String): VoiceSetupParse<VoiceHandicap> {
        val normalized = normalize(text)
        if (normalized.isEmpty()) return VoiceSetupParse.NotUnderstood
        if (beginnerPhrases.any { normalized.contains(it) }) {
            return VoiceSetupParse.Value(VoiceHandicap(null, HandicapRange.JUST_GETTING_STARTED))
        }
        val tokens = normalized.split(' ')
        if ("scratch" in tokens) return VoiceSetupParse.Value(VoiceHandicap.fromTenths(0))
        if (normalized.contains("single digit") || normalized.contains("single figure")) {
            return VoiceSetupParse.Value(VoiceHandicap(null, HandicapRange.SIX_TO_TEN))
        }
        val plus = tokens.indexOf("plus")
        if (plus >= 0) {
            val tenths = spokenTenths(tokens.subList(plus + 1, tokens.size))
            if (tenths == null || tenths < 0 || tenths > 100) return VoiceSetupParse.NotUnderstood
            return VoiceSetupParse.Value(VoiceHandicap.fromTenths(-tenths))
        }
        if (isSkip(normalized)) return VoiceSetupParse.Skipped
        val tenths = spokenTenths(tokens)
        if (tenths == null || tenths !in HANDICAP_TENTHS_RANGE) return VoiceSetupParse.NotUnderstood
        return VoiceSetupParse.Value(VoiceHandicap.fromTenths(tenths))
    }

    /** The first number in the words, in tenths: "twelve point four" -> 124, "14" -> 140, "12.4" -> 124. */
    internal fun spokenTenths(tokens: List<String>): Int? {
        for (token in tokens) {
            if (token.contains('.')) {
                val value = token.toDoubleOrNull()
                if (value != null) return Math.round(value * 10).toInt()
            }
        }
        val point = tokens.indexOfFirst { it == "point" || it == "dot" }
        if (point >= 0) {
            val whole = numberRun(point - 1, tokens)?.let { NumberWords.valuesIn(it).lastOrNull() } ?: return null
            val digit = tokens.getOrNull(point + 1)?.let { NumberWords.smallValue(it) } ?: return null
            if (digit > 9) return null
            return whole * 10 + digit
        }
        val run = firstNumberRun(tokens) ?: return null
        val first = NumberWords.valuesIn(run.first).firstOrNull() ?: return null
        var tenths = first * 10
        val after = run.second + 1
        if (after + 2 < tokens.size && tokens[after] == "and" && tokens[after + 1] == "a" && tokens[after + 2] == "half") tenths += 5
        return tenths
    }

    /** The words of a number that ends at [end], reading backwards while they are number words. */
    private fun numberRun(end: Int, tokens: List<String>): List<String>? {
        if (end < 0 || end >= tokens.size || !NumberWords.isNumberWord(tokens[end])) return null
        var start = end
        while (start - 1 >= 0 && NumberWords.isNumberWord(tokens[start - 1])) start -= 1
        return tokens.subList(start, end + 1)
    }

    private fun firstNumberRun(tokens: List<String>): Pair<List<String>, Int>? {
        val start = tokens.indexOfFirst { NumberWords.isNumberWord(it) }
        if (start < 0) return null
        var end = start
        while (end + 1 < tokens.size && NumberWords.isNumberWord(tokens[end + 1])) end += 1
        return tokens.subList(start, end + 1) to end
    }

    // ---- Home course -------------------------------------------------------------------------------------------------

    private val courseFiller = setOf(
        "i", "play", "played", "playing", "at", "the", "my", "home", "course", "golf", "is", "its", "it", "usually", "mostly",
        "mainly", "most", "often", "always", "well", "um", "uh", "go", "to", "think", "probably", "would", "say", "a", "of", "city",
        "spokane", "municipal", "club", "that", "be", "pretty", "much", "like", "yeah", "yes",
    )
    private val courseAliases: List<Pair<String, String>> = listOf(
        "downriver" to "downriver", "esmeralda" to "esmeralda", "indiancanyon" to "indian-canyon",
        "creekatqualchan" to "creek-at-qualchan", "creekqualchan" to "creek-at-qualchan", "qualchancreek" to "creek-at-qualchan",
        "qualchan" to "creek-at-qualchan", "kwalchan" to "creek-at-qualchan", "creek" to "creek-at-qualchan",
    )

    /**
     * Only the four City courses, returned as a course slug. "Downriver", "down river", "Esmerelda", "Qualchan", "the Creek"
     * and close misrecognitions match; any other course name is not understood.
     */
    fun parseHomeCourse(text: String): VoiceSetupParse<String> {
        val normalized = normalize(text)
        if (normalized.isEmpty()) return VoiceSetupParse.NotUnderstood
        val remainder = normalized.split(' ').filter { it !in courseFiller }
        if (remainder.isEmpty()) return if (isSkip(normalized)) VoiceSetupParse.Skipped else VoiceSetupParse.NotUnderstood
        val joined = remainder.joinToString("")
        var bestDistance = Int.MAX_VALUE
        var bestSlug: String? = null
        for ((alias, slug) in courseAliases) {
            val allowed = if (alias.length >= 8) 2 else 0
            val distance = levenshtein(joined, alias)
            if (distance <= allowed && distance < bestDistance) {
                bestDistance = distance
                bestSlug = slug
            }
        }
        if (bestSlug != null && SpokaneCourseAllowlist.isAllowed(bestSlug)) return VoiceSetupParse.Value(bestSlug)
        return if (isSkip(normalized)) VoiceSetupParse.Skipped else VoiceSetupParse.NotUnderstood
    }

    // ---- Driver ------------------------------------------------------------------------------------------------------

    /** "two fifty", "250 yards", "about two hundred thirty" -> yards, kept inside the bag builder's driver range. */
    fun parseDriver(text: String): VoiceSetupParse<Int> {
        val normalized = normalize(text)
        if (normalized.isEmpty()) return VoiceSetupParse.NotUnderstood
        val tokens = normalized.split(' ').filter { it != "and" }
        val run = firstNumberRun(tokens)
        val yards = run?.let { NumberWords.valuesIn(it.first).firstOrNull() }
        if (yards != null && yards in HEARD_DRIVER_RANGE) {
            return VoiceSetupParse.Value(yards.coerceIn(DefaultBag.DRIVER_RANGE.first, DefaultBag.DRIVER_RANGE.last))
        }
        return if (isSkip(normalized)) VoiceSetupParse.Skipped else VoiceSetupParse.NotUnderstood
    }

    // ---- Typical miss ------------------------------------------------------------------------------------------------

    private val missPhrases: List<Pair<List<String>, TypicalMiss>> = listOf(
        listOf("slice") to TypicalMiss.RIGHT, listOf("slices") to TypicalMiss.RIGHT, listOf("fade") to TypicalMiss.RIGHT,
        listOf("fades") to TypicalMiss.RIGHT, listOf("push") to TypicalMiss.RIGHT, listOf("pushes") to TypicalMiss.RIGHT,
        listOf("right") to TypicalMiss.RIGHT, listOf("hook") to TypicalMiss.LEFT, listOf("hooks") to TypicalMiss.LEFT,
        listOf("draw") to TypicalMiss.LEFT, listOf("pull") to TypicalMiss.LEFT, listOf("pulls") to TypicalMiss.LEFT,
        listOf("left") to TypicalMiss.LEFT, listOf("short") to TypicalMiss.SHORT, listOf("long") to TypicalMiss.LONG,
        listOf("over", "the", "green") to TypicalMiss.LONG, listOf("past", "the", "green") to TypicalMiss.LONG,
        listOf("straight") to TypicalMiss.STRAIGHT, listOf("down", "the", "middle") to TypicalMiss.STRAIGHT,
        listOf("dont", "miss") to TypicalMiss.STRAIGHT, listOf("rarely", "miss") to TypicalMiss.STRAIGHT,
    )

    /** "I slice it" -> right, "hook" -> left. When two are named, the first one wins. */
    fun parseMiss(text: String): VoiceSetupParse<TypicalMiss> {
        val normalized = normalize(text)
        if (normalized.isEmpty()) return VoiceSetupParse.NotUnderstood
        val tokens = normalized.split(' ')
        var bestIndex = Int.MAX_VALUE
        var best: TypicalMiss? = null
        for ((phrase, miss) in missPhrases) {
            val index = find(phrase, tokens) ?: continue
            if (index < bestIndex) { bestIndex = index; best = miss }
        }
        if (best != null) return VoiceSetupParse.Value(best)
        return if (isSkip(normalized)) VoiceSetupParse.Skipped else VoiceSetupParse.NotUnderstood
    }

    // ---- Favorite games ----------------------------------------------------------------------------------------------

    private val gamePhrases: List<Pair<List<String>, GameKind>> = listOf(
        listOf("nassau") to GameKind.NASSAU, listOf("nassaus") to GameKind.NASSAU, listOf("nasau") to GameKind.NASSAU,
        listOf("nassaw") to GameKind.NASSAU,
        listOf("skins") to GameKind.SKINS, listOf("skin") to GameKind.SKINS,
        listOf("match") to GameKind.MATCH_PLAY, listOf("matchplay") to GameKind.MATCH_PLAY,
        listOf("stableford") to GameKind.STABLEFORD, listOf("stable", "ford") to GameKind.STABLEFORD,
        listOf("stapleford") to GameKind.STABLEFORD,
        listOf("best", "ball") to GameKind.BEST_BALL, listOf("bestball") to GameKind.BEST_BALL,
        listOf("better", "ball") to GameKind.BEST_BALL,
        listOf("wolf") to GameKind.WOLF, listOf("wolves") to GameKind.WOLF,
    )
    private val noGamesExact = setOf(
        "none", "no", "nope", "nothing", "no games", "none of them", "i dont play games", "i dont play any", "no favorites",
        "i dont have any", "dont have any", "no favorite games", "none of those",
    )

    /** "Nassau and skins", "wolf", "all of them". "none" gives an empty list; "skip" keeps the usual games. */
    fun parseGames(text: String): VoiceSetupParse<List<GameKind>> {
        val normalized = normalize(text)
        if (normalized.isEmpty()) return VoiceSetupParse.NotUnderstood
        val tokens = normalized.split(' ')
        val found = mutableSetOf<GameKind>()
        for ((phrase, kind) in gamePhrases) if (find(phrase, tokens) != null) found += kind
        if (found.isEmpty() && ("all" in tokens || "everything" in tokens)) found += GameKind.entries
        if (found.isNotEmpty()) return VoiceSetupParse.Value(GameKind.entries.filter { it in found })
        if (normalized in noGamesExact) return VoiceSetupParse.Value(emptyList())
        return if (isSkip(normalized)) VoiceSetupParse.Skipped else VoiceSetupParse.NotUnderstood
    }
}
