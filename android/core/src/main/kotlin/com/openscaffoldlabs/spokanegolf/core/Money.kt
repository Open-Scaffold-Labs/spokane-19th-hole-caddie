package com.openscaffoldlabs.spokanegolf.core

/** Money is whole cents in an Int. Never a floating-point type. */
typealias Cents = Int

object StakeRules {
    /** $1,000.00 in cents, the same cap as the server and the database. */
    const val MAX_CENTS: Cents = 100_000
    const val MAX_PLAYERS = 8
    const val TOO_LARGE_MESSAGE = "A stake can be at most \$1,000.00 (100000 cents). Lower it and try again."
    const val NOT_AN_AMOUNT_MESSAGE = "Enter a dollar amount like 5 or 5.50."

    /** Null when the stake is fine, otherwise the plain message to show. */
    fun rejection(cents: Cents): String? = when {
        cents < 0 -> NOT_AN_AMOUNT_MESSAGE
        cents > MAX_CENTS -> TOO_LARGE_MESSAGE
        else -> null
    }
}

sealed interface StakeParse {
    data class Ok(val cents: Cents) : StakeParse
    data class Rejected(val message: String) : StakeParse
}

object Money {
    /**
     * Turns typed dollars ("5", "5.5", "$12.50", ".75") into cents using string handling only. More than two decimal
     * places, signs, letters and thousands separators are rejected. A blank entry is zero. The cap is enforced here too.
     */
    fun parseStake(typed: String): StakeParse {
        val text = typed.trim().removePrefix("$").trim()
        if (text.isEmpty()) return StakeParse.Ok(0)
        val parts = text.split('.')
        if (parts.size > 2) return StakeParse.Rejected(StakeRules.NOT_AN_AMOUNT_MESSAGE)
        val whole = parts[0]
        val fraction = parts.getOrElse(1) { "" }
        if (whole.isEmpty() && fraction.isEmpty()) return StakeParse.Rejected(StakeRules.NOT_AN_AMOUNT_MESSAGE)
        if (!whole.all { it in '0'..'9' } || !fraction.all { it in '0'..'9' } || fraction.length > 2) {
            return StakeParse.Rejected(StakeRules.NOT_AN_AMOUNT_MESSAGE)
        }
        // More than 7 whole digits cannot be under the cap; reject before any arithmetic can overflow.
        if (whole.length > 7) return StakeParse.Rejected(StakeRules.TOO_LARGE_MESSAGE)
        val dollars = if (whole.isEmpty()) 0 else whole.toInt()
        val cents = dollars * 100 + fraction.padEnd(2, '0').toInt()
        return StakeRules.rejection(cents)?.let { StakeParse.Rejected(it) } ?: StakeParse.Ok(cents)
    }

    /** "$1,000.00" for cents 100000. Negative amounts keep the minus in front: "-$5.00". */
    fun format(cents: Cents): String {
        val negative = cents < 0
        val abs = Math.abs(cents.toLong())
        val dollars = abs / 100
        val rest = (abs % 100).toString().padStart(2, '0')
        val grouped = dollars.toString().reversed().chunked(3).joinToString(",").reversed()
        return (if (negative) "-" else "") + "$" + grouped + "." + rest
    }

    /** Typed-dollar text for stored cents, for an editable field: 500 -> "5", 550 -> "5.50". */
    fun toTyped(cents: Cents): String {
        val whole = cents / 100
        val rest = cents % 100
        return if (rest == 0) whole.toString() else "$whole.${rest.toString().padStart(2, '0')}"
    }
}
