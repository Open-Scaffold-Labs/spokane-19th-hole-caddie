package com.openscaffoldlabs.spokanegolf.core.voice

import com.openscaffoldlabs.spokanegolf.core.Club

/** Hole and stroke limits the voice parser validates against. Mirrors the Swift ScoreRules. */
object ScoreRules {
    val HOLE_RANGE: IntRange = 1..18
    val STROKE_RANGE: IntRange = 1..15
}

/** True for pitching, gap, sand and lob wedges. */
val Club.isWedge: Boolean
    get() = when (this) {
        Club.PITCHING_WEDGE, Club.GAP_WEDGE, Club.SAND_WEDGE, Club.LOB_WEDGE -> true
        else -> false
    }

/** Clubs that normally start a hole or a long second shot. A bare number after one of these is a shot length. */
val Club.isDistanceClub: Boolean
    get() = when (this) {
        Club.DRIVER, Club.WOOD3, Club.WOOD5, Club.WOOD7 -> true
        else -> false
    }

/**
 * Longest and shortest shot, in yards, a golfer could plausibly mean with this club. Outside this range a transcript is
 * probably misheard, so the parser lowers its confidence.
 */
val Club.plausibleYards: IntRange
    get() = when (this) {
        Club.DRIVER -> 120..400
        Club.WOOD3, Club.WOOD5, Club.WOOD7 -> 100..330
        Club.HYBRID3, Club.HYBRID4, Club.HYBRID5, Club.HYBRID6 -> 80..270
        Club.IRON3, Club.IRON4 -> 70..250
        Club.IRON5, Club.IRON6, Club.IRON7 -> 60..230
        Club.IRON8, Club.IRON9 -> 40..200
        Club.PITCHING_WEDGE, Club.GAP_WEDGE -> 10..180
        Club.SAND_WEDGE, Club.LOB_WEDGE -> 5..150
        Club.PUTTER -> 0..0
    }

/** Which side of the green a golfer usually misses on. */
enum class TypicalMiss(val displayName: String) {
    LEFT("Left"), RIGHT("Right"), SHORT("Short"), LONG("Long"), STRAIGHT("Pretty straight"),
}

enum class GirValue { YES, NO, INFERRED_YES, INFERRED_NO, UNKNOWN }

enum class MissDirection(val displayName: String) {
    SHORT("short"), LONG("long"), LEFT("left"), RIGHT("right"),
    SHORT_LEFT("short left"), SHORT_RIGHT("short right"), LONG_LEFT("long left"), LONG_RIGHT("long right"),
    PIN_HIGH_LEFT("pin high left"), PIN_HIGH_RIGHT("pin high right");

    enum class Depth { SHORT, LONG, PIN_HIGH }
    enum class Side { LEFT, RIGHT }

    /** Collapses a detailed miss to the profile's four-way tendency. */
    val typicalMiss: TypicalMiss
        get() = when (this) {
            LEFT, SHORT_LEFT, LONG_LEFT, PIN_HIGH_LEFT -> TypicalMiss.LEFT
            RIGHT, SHORT_RIGHT, LONG_RIGHT, PIN_HIGH_RIGHT -> TypicalMiss.RIGHT
            SHORT -> TypicalMiss.SHORT
            LONG -> TypicalMiss.LONG
        }

    companion object {
        /** Combines a depth word (short, long, pin high) with a side word. */
        fun combine(depth: Depth?, side: Side?): MissDirection? = when (depth) {
            null -> when (side) { null -> null; Side.LEFT -> LEFT; Side.RIGHT -> RIGHT }
            Depth.SHORT -> when (side) { null -> SHORT; Side.LEFT -> SHORT_LEFT; Side.RIGHT -> SHORT_RIGHT }
            Depth.LONG -> when (side) { null -> LONG; Side.LEFT -> LONG_LEFT; Side.RIGHT -> LONG_RIGHT }
            Depth.PIN_HIGH -> when (side) { null -> null; Side.LEFT -> PIN_HIGH_LEFT; Side.RIGHT -> PIN_HIGH_RIGHT }
        }
    }
}

enum class LieType(val displayName: String) {
    TEE("tee"), FAIRWAY("fairway"), FIRST_CUT("first cut"), ROUGH("rough"), BUNKER("bunker"), TREES("trees"),
    HAZARD("hazard"), OUT_OF_BOUNDS("out of bounds"), FRINGE("fringe"), GREEN("green"),
}

/** Spoken-number conversion: "one sixty five" -> 165, "a hundred sixty-five" -> 165, "twelve" -> 12. */
internal object NumberWords {
    private val ones = mapOf(
        "zero" to 0, "one" to 1, "two" to 2, "three" to 3, "four" to 4, "five" to 5, "six" to 6, "seven" to 7,
        "eight" to 8, "nine" to 9,
    )
    private val teens = mapOf(
        "ten" to 10, "eleven" to 11, "twelve" to 12, "thirteen" to 13, "fourteen" to 14, "fifteen" to 15,
        "sixteen" to 16, "seventeen" to 17, "eighteen" to 18, "nineteen" to 19,
    )
    private val tens = mapOf(
        "twenty" to 20, "thirty" to 30, "forty" to 40, "fourty" to 40, "fifty" to 50, "sixty" to 60, "seventy" to 70,
        "eighty" to 80, "ninety" to 90,
    )
    private val ordinals = mapOf(
        "first" to "one", "second" to "two", "third" to "three", "fourth" to "four", "fifth" to "five",
        "sixth" to "six", "seventh" to "seven", "eighth" to "eight", "ninth" to "nine",
    )

    /** Value of a single small number word or digit string ("seven", "7", "sixth"), null otherwise. */
    fun smallValue(word: String): Int? {
        word.toIntOrNull()?.let { if (it in 0..999) return it }
        ones[word]?.let { return it }
        ordinals[word]?.let { o -> ones[o]?.let { return it } }
        return null
    }

    fun isNumberWord(word: String): Boolean {
        if (word.toIntOrNull() != null) return word.length <= 4
        return word in ones || word in teens || word in tens || word == "hundred"
    }

    /** Replaces ordinals ("sixth") with their cardinal ("six") so "sixth iron" reads like "six iron". */
    fun cardinalForOrdinal(word: String): String? = ordinals[word]

    /** Converts a run of number words and digit strings (no commas inside) into one or more numbers. */
    fun valuesIn(run: List<String>): List<Int> {
        val result = mutableListOf<Int>()
        var index = 0
        while (index < run.size) {
            val (value, used) = parse(run, index)
            result += value
            index += maxOf(used, 1)
        }
        return result
    }

    private fun under100(run: List<String>, i: Int): Pair<Int, Int>? {
        if (i >= run.size) return null
        val word = run[i]
        word.toIntOrNull()?.let { if (it < 100) return it to 1 }
        teens[word]?.let { return it to 1 }
        tens[word]?.let { t ->
            if (i + 1 < run.size) {
                val o = ones[run[i + 1]]
                if (o != null && o > 0) return (t + o) to 2
                val d = run[i + 1].toIntOrNull()
                if (d != null && d in 1..9) return (t + d) to 2
            }
            return t to 1
        }
        ones[word]?.let { return it to 1 }
        return null
    }

    private fun parse(run: List<String>, i: Int): Pair<Int, Int> {
        var start = i
        if (run[start] == "a" && start + 1 < run.size && run[start + 1] == "hundred") start += 1
        val word = run[start]
        word.toIntOrNull()?.let { return it to (start - i + 1) }
        if (word == "hundred") {
            val rest = under100(run, start + 1)
            return (100 + (rest?.first ?: 0)) to (start - i + 1 + (rest?.second ?: 0))
        }
        val digit = ones[word]
        if (digit != null && digit > 0) {
            if (start + 1 < run.size && run[start + 1] == "hundred") {
                val rest = under100(run, start + 2)
                return (digit * 100 + (rest?.first ?: 0)) to (start - i + 2 + (rest?.second ?: 0))
            }
            // "one sixty five", "two forty": a digit followed by a teen or tens word.
            if (start + 1 < run.size && (run[start + 1] in teens || run[start + 1] in tens)) {
                val rest = under100(run, start + 1)
                if (rest != null) return (digit * 100 + rest.first) to (start - i + 1 + rest.second)
            }
            // "one six five": up to three single digits spoken one by one.
            val digits = mutableListOf(digit)
            var j = start + 1
            while (j < run.size && digits.size < 3) {
                val next = ones[run[j]] ?: break
                digits += next
                j += 1
            }
            if (digits.size >= 2) return digits.fold(0) { acc, d -> acc * 10 + d } to (j - i)
            return digit to (start - i + 1)
        }
        val rest = under100(run, start)
        if (rest != null) return rest.first to (start - i + rest.second)
        return 0 to 1
    }
}
