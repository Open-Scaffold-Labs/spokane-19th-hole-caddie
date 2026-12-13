package com.openscaffoldlabs.spokanegolf.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class CourseCatalogTest {
    private val source: JsonObject =
        Json.parseToJsonElement(TestPaths.repoFile("data/spokane-courses-verified.json").readText()).jsonObject

    private fun JsonObject.intOrNullAt(key: String): Int? = this[key]?.takeIf { it !is JsonNull }?.jsonPrimitive?.intOrNull

    private fun JsonObject.point(key: String): LatLon? =
        (this[key] as? JsonObject)?.let { LatLon(it.getValue("lat").jsonPrimitive.double, it.getValue("lon").jsonPrimitive.double) }

    @Test fun generatedCatalogMatchesTheVerifiedJsonExactly() {
        val courses = source.getValue("courses").jsonArray
        assertEquals(courses.size, SpokaneCourses.all.size)
        courses.forEachIndexed { i, element ->
            val json = element.jsonObject
            val city = json.getValue("city").jsonObject
            val c = SpokaneCourses.all[i]
            assertEquals(json.getValue("slug").jsonPrimitive.content, c.slug)
            assertEquals(json.getValue("name").jsonPrimitive.content, c.name)
            assertEquals(json.getValue("displayName").jsonPrimitive.content, c.displayName)
            assertEquals(city.getValue("par").jsonPrimitive.int, c.par)
            assertEquals(city.getValue("yards").jsonPrimitive.int, c.yards)
            assertEquals(city.getValue("address").jsonPrimitive.content, c.address)
            assertEquals(city.getValue("proShopPhone").jsonPrimitive.content, c.proShopPhone)
            val ratings = city.getValue("ratings").jsonArray
            assertEquals(ratings.size, c.ratings.size)
            ratings.forEachIndexed { r, re ->
                val o = re.jsonObject
                val t = c.ratings[r]
                assertEquals(o.getValue("tee").jsonPrimitive.content, t.tee)
                assertEquals(o.getValue("gender").jsonPrimitive.content, t.gender)
                assertEquals(o.getValue("courseRating").jsonPrimitive.double, t.courseRating, 0.0)
                assertEquals(o.getValue("slope").jsonPrimitive.int, t.slope)
            }
            val holes: JsonArray = json.getValue("holes").jsonArray
            assertEquals(18, c.holes.size)
            assertEquals(holes.size, c.holes.size)
            holes.forEachIndexed { h, he ->
                val o = he.jsonObject
                val hole = c.holes[h]
                assertEquals(o.getValue("number").jsonPrimitive.int, hole.number)
                assertEquals(o.intOrNullAt("par"), hole.par)
                assertEquals(o.intOrNullAt("osmLineYards"), hole.osmLineYards)
                assertEquals(o.point("tee"), hole.tee)
                assertEquals(o.point("green"), hole.green)
                assertEquals(o.intOrNullAt("strokeIndex"), hole.strokeIndex)
            }
        }
    }

    @Test fun allowlistMatchesTheSourceAllowlist() {
        val slugs = source.getValue("allowlist").jsonArray.map { it.jsonPrimitive.content }
        assertEquals(slugs, SpokaneCourseAllowlist.slugs)
        assertEquals(slugs, SpokaneCourses.all.map { it.slug })
    }

    @Test fun exactMatchOnly() {
        assertTrue(SpokaneCourseAllowlist.isAllowed("downriver"))
        for (bad in listOf("Downriver", " downriver", "downriver ", "DOWNRIVER", "indian_canyon", "indiancanyon", "", "riverside", "creek-at-qualchan\n")) {
            assertFalse("'$bad'", SpokaneCourseAllowlist.isAllowed(bad))
            assertNull(SpokaneCourses.bySlug(bad))
        }
        assertFalse(SpokaneCourseAllowlist.isAllowed(null))
    }

    @Test fun rejectionUsesThePlainMessage() {
        try {
            SpokaneCourses.require("pebble-beach")
            fail("expected a rejection")
        } catch (e: NotASpokaneCourseException) {
            assertEquals("That is not one of the four City of Spokane municipal courses.", e.message)
        }
        assertEquals("esmeralda", SpokaneCourses.require("esmeralda").slug)
    }

    @Test fun esmeraldaHasUnpublishedHolesAndNoGuessedPars() {
        val esmeralda = SpokaneCourses.require("esmeralda")
        assertTrue(esmeralda.holes.any { it.par == null })
        assertEquals(esmeralda.holes.count { it.par != null }, esmeralda.pars.size)
        assertTrue(SpokaneCourses.all.all { c -> c.holes.all { it.strokeIndex == null } })
    }

    @Test fun downriverHasAFullParCard() {
        val d = SpokaneCourses.require("downriver")
        assertEquals(18, d.pars.size)
        assertEquals(d.par, d.pars.values.sum())
        assertEquals(listOf("blue", "white"), d.teeNames)
    }
}
