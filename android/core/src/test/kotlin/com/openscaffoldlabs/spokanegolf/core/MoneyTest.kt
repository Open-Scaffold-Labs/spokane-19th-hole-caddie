package com.openscaffoldlabs.spokanegolf.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class MoneyTest {
    private fun ok(typed: String): Int = (Money.parseStake(typed) as StakeParse.Ok).cents
    private fun rejected(typed: String): String = (Money.parseStake(typed) as StakeParse.Rejected).message

    @Test fun parsesTypedDollarsWithoutFloats() {
        assertEquals(500, ok("5"))
        assertEquals(550, ok("5.5"))
        assertEquals(550, ok("5.50"))
        assertEquals(1250, ok("$12.50"))
        assertEquals(75, ok(".75"))
        assertEquals(500, ok("5."))
        assertEquals(0, ok(""))
        assertEquals(0, ok("   "))
        assertEquals(1, ok("0.01"))
        assertEquals(29, ok("0.29")) // a classic float trap
        assertEquals(100000, ok("1000"))
        assertEquals(100000, ok("1000.00"))
    }

    @Test fun rejectsAboveTheCapWithTheExactMessage() {
        assertEquals("A stake can be at most \$1,000.00 (100000 cents). Lower it and try again.", rejected("1000.01"))
        assertEquals(StakeRules.TOO_LARGE_MESSAGE, rejected("1001"))
        assertEquals(StakeRules.TOO_LARGE_MESSAGE, rejected("99999999999999999999"))
    }

    @Test fun rejectsNonAmounts() {
        for (bad in listOf("-5", "5.123", "abc", "1,000", "5.5.5", ".", "1e3", "5 0", "+5")) {
            assertEquals(bad, StakeRules.NOT_AN_AMOUNT_MESSAGE, rejected(bad))
        }
    }

    @Test fun capIsOneThousandDollars() {
        assertEquals(100_000, StakeRules.MAX_CENTS)
        assertEquals(null, StakeRules.rejection(100_000))
        assertEquals(StakeRules.TOO_LARGE_MESSAGE, StakeRules.rejection(100_001))
        assertTrue(StakeRules.rejection(-1) != null)
    }

    @Test fun formatsCents() {
        assertEquals("$0.00", Money.format(0))
        assertEquals("$0.05", Money.format(5))
        assertEquals("$12.50", Money.format(1250))
        assertEquals("$1,000.00", Money.format(100000))
        assertEquals("-$5.00", Money.format(-500))
        assertEquals("-$1,234.56", Money.format(-123456))
    }

    @Test fun typedTextRoundTrips() {
        for (cents in listOf(0, 1, 5, 99, 100, 550, 1250, 100000)) assertEquals(cents, ok(Money.toTyped(cents)))
        assertEquals("5", Money.toTyped(500))
        assertEquals("5.05", Money.toTyped(505))
    }
}
