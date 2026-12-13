package com.openscaffoldlabs.spokanegolf.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class QrEncoderTest {
    private class Fixture(val text: String, val version: Int, val mask: Int, val rows: List<String>, val penalties: List<Int>?, val auto: Boolean)

    private val fixtures: List<Fixture> = Json.parseToJsonElement(
        javaClass.getResourceAsStream("/qr-fixtures.json")!!.readBytes().toString(Charsets.UTF_8),
    ).jsonObject.getValue("fixtures").jsonArray.map {
        val o = it.jsonObject
        Fixture(
            o.getValue("text").jsonPrimitive.content, o.getValue("version").jsonPrimitive.int, o.getValue("mask").jsonPrimitive.int,
            o.getValue("rows").jsonArray.map { r -> r.jsonPrimitive.content },
            o["penalties"]?.jsonArray?.map { p -> p.jsonPrimitive.int }, o["auto"]?.jsonPrimitive?.boolean ?: false,
        )
    }

    private fun QrCode.asRows(): List<String> = modules.map { row -> row.joinToString("") { if (it) "1" else "0" } }

    @Test fun fixturesCoverEveryVersion() {
        assertEquals((1..10).toSet(), fixtures.map { it.version }.toSet())
        assertTrue(fixtures.size > 60)
    }

    @Test fun forcedVersionAndMaskReproduceTheReferenceMatrixExactly() {
        for (f in fixtures) {
            val code = QrEncoder.encode(f.text, forceVersion = f.version, forceMask = f.mask)
            assertEquals(17 + 4 * f.version, code.size)
            assertEquals("version ${f.version} mask ${f.mask} text ${f.text.length}", f.rows, code.asRows())
        }
    }

    @Test fun automaticVersionIsTheSmallestThatFits() {
        for (f in fixtures.filter { it.auto }) {
            assertEquals("text length ${f.text.toByteArray().size}", f.version, QrEncoder.encode(f.text).version)
        }
    }

    @Test fun automaticMaskHasTheLowestStandardPenalty() {
        for (f in fixtures.filter { it.auto && it.penalties != null }) {
            val best = f.penalties!!.indexOf(f.penalties.min())
            val code = QrEncoder.encode(f.text)
            assertEquals("version ${f.version}", best, code.mask)
            assertEquals(f.rows, code.asRows())
            for (mask in 0..7) {
                assertEquals(f.penalties[mask], QrEncoder.penalty(QrEncoder.encode(f.text, forceVersion = f.version, forceMask = mask).modules))
            }
        }
    }

    @Test fun capacitiesAtLevelM() {
        assertEquals(listOf(14, 26, 42, 62, 84, 106, 122, 152, 180, 213), (1..10).map { QrEncoder.capacityBytes(it) })
        assertEquals(213, QrEncoder.MAX_BYTES)
    }

    @Test fun overlongTextIsRejectedWithAPlainMessage() {
        try {
            QrEncoder.encode("x".repeat(214))
            fail("expected too long")
        } catch (e: QrTooLongException) {
            assertTrue(e.message!!.contains("too long"))
        }
        assertEquals(10, QrEncoder.encode("x".repeat(213)).version)
        assertEquals(1, QrEncoder.encode("x".repeat(14)).version)
        assertEquals(2, QrEncoder.encode("x".repeat(15)).version)
    }

    @Test fun finderPatternsAreInTheThreeCorners() {
        val code = QrEncoder.encode("http://10.0.2.2:8080/join/K7M2PQ")
        val n = code.size
        for ((r0, c0) in listOf(0 to 0, 0 to n - 7, n - 7 to 0)) {
            assertTrue(code[r0, c0] && code[r0 + 6, c0 + 6] && code[r0 + 3, c0 + 3])
            assertFalse(code[r0 + 1, c0 + 1])
        }
        assertTrue(code[n - 8, 8]) // the always-dark module
    }

    @Test fun sameTextAlwaysGivesTheSameCode() {
        assertEquals(QrEncoder.encode("hello").asRows(), QrEncoder.encode("hello").asRows())
    }
}
