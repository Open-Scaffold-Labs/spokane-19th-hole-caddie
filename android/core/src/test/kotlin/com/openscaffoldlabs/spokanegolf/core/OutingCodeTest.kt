package com.openscaffoldlabs.spokanegolf.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Random

class OutingCodeTest {
    @Test fun alphabetHasNoLookAlikes() {
        assertEquals("23456789ABCDEFGHJKMNPQRSTUVWXYZ", OutingCode.ALPHABET)
        for (c in "01OIL") assertFalse(c in OutingCode.ALPHABET)
        assertEquals(31, OutingCode.ALPHABET.length)
    }

    @Test fun cleaningUppercasesAndDropsPunctuation() {
        assertEquals("ABC234", OutingCode.parse("abc-234")?.value)
        assertEquals("ABC234", OutingCode.parse("  abc 234 ")?.value)
        assertEquals("K7M2PQ", OutingCode.parse("k7m2pq")?.value)
    }

    @Test fun acceptsFourToEightAsciiCharactersOnly() {
        assertNull(OutingCode.parse("ABC"))
        assertNotNull(OutingCode.parse("ABCD"))
        assertNotNull(OutingCode.parse("ABCDEFGH"))
        assertNull(OutingCode.parse("ABCDEFGHI"))
        assertNull(OutingCode.parse("ABCÉDE"))
        assertNull(OutingCode.parse(""))
        assertNull(OutingCode.parse("----"))
    }

    @Test fun serverNormalizationNeedsSixFromTheAlphabet() {
        assertEquals("K7M2PQ", OutingCode.normalizeForServer("k7m-2pq"))
        assertNull(OutingCode.normalizeForServer("ABCD"))
        assertNull(OutingCode.normalizeForServer("ABCDEFG"))
        assertNull(OutingCode.normalizeForServer("ABC10O")) // look-alike characters
        assertNull(OutingCode.normalizeForServer("SPOKANE"))
    }

    @Test fun displayPutsADashAfterThree() {
        assertEquals("ABC-234", OutingCode.parse("ABC234")?.display)
        assertEquals("ABCD", OutingCode.parse("ABCD")?.display.let { it?.replace("-", "") })
        assertEquals("ABC-D", OutingCode.parse("ABCD")?.display)
    }

    @Test fun generatedCodesAreAlwaysServerCodes() {
        val random = Random(42)
        val seen = HashSet<String>()
        repeat(500) {
            val code = OutingCode.generate(random)
            assertEquals(6, code.value.length)
            assertTrue(code.isServerCode)
            assertEquals(code.value, OutingCode.normalizeForServer(code.display))
            seen += code.value
        }
        assertTrue(seen.size > 490)
        assertTrue(OutingCode.generate().isServerCode)
    }
}
