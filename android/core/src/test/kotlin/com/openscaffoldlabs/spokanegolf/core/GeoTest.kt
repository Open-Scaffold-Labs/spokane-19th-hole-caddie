package com.openscaffoldlabs.spokanegolf.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class GeoTest {
    // Reference distances in meters from an independent geodesic library (WGS84 inverse).
    private val refs = listOf(
        Triple(LatLon(47.6869721, -117.4658582), LatLon(47.6837365, -117.4661148), 360.26305958130064),
        Triple(LatLon(47.6, -117.4), LatLon(47.7, -117.5), 13418.676668310227),
        Triple(LatLon(0.0, 0.0), LatLon(0.0, 1.0), 111319.49079327357),
        Triple(LatLon(47.65, -117.42), LatLon(47.6505, -117.4205), 67.09329878640956),
    )

    @Test fun vincentyMatchesTheReferenceWithinAMillimeterScale() {
        for ((a, b, expected) in refs) assertEquals(expected, GolfGeo.distanceMeters(a, b), 0.001)
    }

    @Test fun yardsMatchTheReferenceWithinOneYard() {
        for ((a, b, expected) in refs) {
            val yards = expected / 0.9144
            assertTrue(Math.abs(GolfGeo.distanceYards(a, b) - yards) <= 1.0)
        }
    }

    @Test fun haversineIsCloseButNotTheSame() {
        for ((a, b, expected) in refs) {
            val h = GolfGeo.haversineMeters(a, b)
            assertTrue(Math.abs(h - expected) / expected < 0.006)
        }
    }

    @Test fun samePointIsZeroAndDistanceIsSymmetric() {
        val p = LatLon(47.65, -117.42)
        assertEquals(0.0, GolfGeo.distanceMeters(p, p), 0.0)
        val (a, b, _) = refs[1]
        assertEquals(GolfGeo.distanceMeters(a, b), GolfGeo.distanceMeters(b, a), 0.0001)
    }

    @Test fun yardsConversion() {
        assertEquals(100, GolfGeo.metersToYards(91.44))
        assertEquals(0, GolfGeo.metersToYards(0.0))
    }

    @Test fun frontCenterBackAreEightYardsEitherSideOfTheMappedCenter() {
        val course = SpokaneCourses.require("downriver")
        val tee = course.hole(1)!!.tee!!
        val d = GreenDistanceCalculator.fromPoint(tee, course, 1)!!
        assertEquals(GreenDistances.Source.GPS, d.source)
        assertEquals(d.center - 8, d.front)
        assertEquals(d.center + 8, d.back)
        assertTrue(d.center in 390..410) // 360 m is about 394 yards
    }

    @Test fun frontNeverGoesBelowZero() {
        val course = SpokaneCourses.require("downriver")
        val green = course.hole(1)!!.green!!
        val d = GreenDistanceCalculator.fromPoint(green, course, 1)!!
        assertEquals(0, d.center)
        assertEquals(0, d.front)
        assertEquals(8, d.back)
    }

    @Test fun teeMapLineFallbackUsesTheMappedLineLength() {
        val course = SpokaneCourses.require("downriver")
        val d = GreenDistanceCalculator.fromTee(course, 1)!!
        assertEquals(436, d.center)
        assertEquals(428, d.front)
        assertEquals(444, d.back)
        assertEquals(GreenDistances.Source.TEE_MAP_LINE, d.source)
    }

    @Test fun unmappedHolesGiveNoNumbers() {
        val esmeralda = SpokaneCourses.require("esmeralda")
        val unmapped = esmeralda.holes.first { it.green == null }.number
        assertNull(GreenDistanceCalculator.fromPoint(LatLon(47.6, -117.4), esmeralda, unmapped))
        assertNull(GreenDistanceCalculator.fromTee(esmeralda, unmapped))
        assertNull(GreenDistanceCalculator.best(null, esmeralda, unmapped))
    }

    @Test fun bestPrefersGpsThenTheMapLine() {
        val course = SpokaneCourses.require("indian-canyon")
        val here = course.hole(3)!!.tee!!
        assertEquals(GreenDistances.Source.GPS, GreenDistanceCalculator.best(here, course, 3)!!.source)
        assertEquals(GreenDistances.Source.TEE_MAP_LINE, GreenDistanceCalculator.best(null, course, 3)!!.source)
    }

    @Test fun onCourseCheck() {
        val course = SpokaneCourses.require("downriver")
        assertTrue(GreenDistanceCalculator.isOnCourse(course.hole(5)!!.tee!!, course))
        assertFalse(GreenDistanceCalculator.isOnCourse(LatLon(40.0, -100.0), course))
        assertNotNull(course)
    }

    @Test fun competitionModeAllowsOnlyFlatDistances() {
        assertFalse(CompetitionMode.clubAdviceAllowed(true))
        assertFalse(CompetitionMode.elevationAllowed(true))
        assertFalse(CompetitionMode.playsLikeAllowed(true))
        assertTrue(CompetitionMode.clubAdviceAllowed(false))
        assertTrue(CompetitionMode.needsConfirmToTurnOff(currentlyOn = true, roundInProgress = true))
        assertFalse(CompetitionMode.needsConfirmToTurnOff(currentlyOn = false, roundInProgress = true))
        assertFalse(CompetitionMode.needsConfirmToTurnOff(currentlyOn = true, roundInProgress = false))
    }
}
