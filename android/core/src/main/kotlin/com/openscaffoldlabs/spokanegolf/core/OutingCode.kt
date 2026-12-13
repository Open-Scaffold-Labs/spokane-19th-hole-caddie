package com.openscaffoldlabs.spokanegolf.core

import java.security.SecureRandom

/**
 * A short code that names an outing. Same rules as the Swift OutingCode and the server: an alphabet with no
 * look-alike characters (no 0, O, 1, I or L), length 6.
 */
class OutingCode private constructor(val value: String) {
    /** "ABC-234": a dash after the first three characters. */
    val display: String
        get() = if (value.length > 3) value.take(3) + "-" + value.drop(3) else value

    /** True for exactly 6 characters from [ALPHABET], the only codes the server will look up. */
    val isServerCode: Boolean
        get() = value.length == LENGTH && value.all { it in ALPHABET }

    override fun equals(other: Any?): Boolean = other is OutingCode && other.value == value
    override fun hashCode(): Int = value.hashCode()
    override fun toString(): String = value

    companion object {
        const val ALPHABET = "23456789ABCDEFGHJKMNPQRSTUVWXYZ"
        const val LENGTH = 6

        private fun isLetterOrNumber(cp: Int): Boolean {
            if (Character.isLetter(cp)) return true
            return when (Character.getType(cp)) {
                Character.DECIMAL_DIGIT_NUMBER.toInt(), Character.LETTER_NUMBER.toInt(), Character.OTHER_NUMBER.toInt() -> true
                else -> false
            }
        }

        /** Upper-cases, keeps letters and digits only, and accepts 4 to 8 ASCII characters. Null when unusable. */
        fun parse(raw: String): OutingCode? {
            val cleaned = StringBuilder()
            raw.uppercase().codePoints().forEach { cp -> if (isLetterOrNumber(cp)) cleaned.appendCodePoint(cp) }
            val text = cleaned.toString()
            if (text.codePointCount(0, text.length) !in 4..8) return null
            if (!text.all { it.code < 128 }) return null
            return OutingCode(text)
        }

        /** A code the server can look up: cleaned like [parse], then exactly 6 characters from [ALPHABET]. */
        fun normalizeForServer(raw: String): String? = parse(raw)?.takeIf { it.isServerCode }?.value

        fun generate(random: java.util.Random = SecureRandom()): OutingCode {
            val chars = CharArray(LENGTH) { ALPHABET[random.nextInt(ALPHABET.length)] }
            return OutingCode(String(chars))
        }
    }
}
