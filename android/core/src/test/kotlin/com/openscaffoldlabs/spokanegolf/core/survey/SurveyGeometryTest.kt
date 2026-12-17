package com.openscaffoldlabs.spokanegolf.core.survey

import com.openscaffoldlabs.spokanegolf.core.api.SurveyPoint
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyFixtures.origin
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyFixtures.toward
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.PI
import kotlin.math.pow

class SurveyGeometryTest {
    private fun angleClose(expected: Double, actual: Double, tolerance: Double = 0.2) {
        val diff = abs(((expected - actual) % 360 + 540) % 360 - 180)
        assertTrue("expected $expected got $actual", diff <= tolerance)
    }

    @Test fun teeToGreenPutsTheGreenStraightUp() {
        for (bearing in listOf(0.0, 35.0, 90.0, 135.0, 180.0, 225.0, 270.0, 315.0, 359.0)) {
            val green = toward(origin, bearing, 380.0)
            val p = SurveyProjection.teeToGreen(origin, green)
            val g = p.project(green)
            assertEquals("x for $bearing", 0.0, g.x, 0.05)
            assertEquals("y for $bearing", 380.0, g.y, 1.0)
            assertEquals(0.0, p.project(origin).x, 1e-9)
        }
    }

    @Test fun unprojectUndoesProject() {
        val p = SurveyProjection.teeToGreen(origin, toward(origin, 222.0, 300.0))
        val point = toward(origin, 100.0, 250.0)
        val back = p.unproject(p.project(point))
        assertEquals(point.latitude, back.latitude, 1e-9)
        assertEquals(point.longitude, back.longitude, 1e-9)
    }

    @Test fun frameHeadingIsTheTeeToGreenCompassBearing() {
        for (bearing in listOf(0.0, 35.0, 90.0, 180.0, 225.0, 300.0)) {
            val frame = SurveyHoleFrame.make(origin, toward(origin, bearing, 400.0), emptyList())
            angleClose(bearing, frame.headingDegrees)
            assertTrue(frame.headingDegrees >= 0 && frame.headingDegrees < 360)
        }
    }

    @Test fun teeSitsAtTheBottomAndGreenAtTheTopOfTheFrame() {
        val green = toward(origin, 250.0, 400.0)
        val frame = SurveyHoleFrame.make(origin, green, emptyList(), paddingMeters = 20.0)
        val c = frame.projection.project(frame.center)
        val tee = frame.projection.project(origin)
        val g = frame.projection.project(green)
        assertTrue("tee below centre", tee.y < c.y)
        assertTrue("green above centre", g.y > c.y)
        assertEquals("length is tee to green plus padding both ends", 440.0, frame.lengthMeters, 1.5)
        assertEquals("width is just padding for a straight line", 40.0, frame.widthMeters, 0.5)
    }

    @Test fun frameWidensForShapesOffTheLine() {
        val green = toward(origin, 0.0, 400.0)
        val pond = SurveyFixtures.ring(toward(origin, 90.0, 80.0), 10.0)
        val frame = SurveyHoleFrame.make(origin, green, listOf(pond), paddingMeters = 10.0)
        assertTrue("pond 90 m off the line widens the frame", frame.widthMeters >= 100.0)
    }

    @Test fun greenOnlyFrameKeepsTheHoleHeading() {
        val green = toward(origin, 60.0, 350.0)
        val full = SurveyHoleFrame.make(origin, green, emptyList())
        val close = SurveyHoleFrame.make(origin, green, listOf(SurveyFixtures.ring(green, 15.0)), includeTee = false, paddingMeters = 12.0)
        angleClose(full.headingDegrees, close.headingDegrees, 1e-6)
        assertTrue(close.lengthMeters < 60.0)
    }

    @Test fun pointAlongWalksTheLineAndClampsAtTheEnds() {
        val mid = toward(origin, 0.0, 200.0)
        val end = toward(mid, 90.0, 100.0)
        val line = listOf(origin, mid, end)
        val p = SurveyHoleFrame.pointAlong(line, 250.0)!!
        val local = SurveyProjection(origin, 0.0).project(p)
        assertEquals(50.0, local.x, 0.5)
        assertEquals(200.0, local.y, 0.5)
        assertEquals(end, SurveyHoleFrame.pointAlong(line, 10_000.0))
        assertEquals(origin, SurveyHoleFrame.pointAlong(listOf(origin), 50.0))
        assertNull(SurveyHoleFrame.pointAlong(emptyList(), 5.0))
    }

    @Test fun yardageArcsSitTheirDistanceFromTheGreenAndFaceTheTee() {
        val green = toward(origin, 35.0, 400 * 0.9144)
        val frame = SurveyHoleFrame.make(origin, green, emptyList())
        val arc = frame.arc(150, green, origin, halfAngleDegrees = 20.0)
        assertEquals(25, arc.size)
        val c = frame.projection.project(green)
        for (point in arc) assertEquals(150 * 0.9144, frame.projection.project(point).distanceTo(c), 0.3)
        // The middle of the arc is on the line back to the tee, so below the green.
        val middle = frame.projection.project(arc[12])
        assertEquals(0.0, middle.x, 0.3)
        assertTrue(middle.y < c.y)
        assertTrue("no arc beyond the tee", frame.arc(450, green, origin).isEmpty())
    }

    @Test fun cameraZoomFitsTheWholeFrameInTheView() {
        val green = toward(origin, 35.0, 420 * 0.9144)
        val frame = SurveyHoleFrame.make(origin, green, emptyList(), paddingMeters = 22.0)
        for ((w, h) in listOf(360.0 to 580.0, 420.0 to 260.0, 900.0 to 600.0)) {
            val fit = SurveyCamera.fit(frame, w, h)
            val mpd = SurveyCamera.metersPerDp(fit.zoom, fit.center.latitude)
            assertTrue("height fits at $w x $h", mpd * h >= frame.lengthMeters - 0.01)
            assertTrue("width fits at $w x $h", mpd * w >= frame.widthMeters - 0.01)
            // And it is tight: one of the two dimensions is filled exactly.
            val filled = maxOf(frame.lengthMeters / (mpd * h), frame.widthMeters / (mpd * w))
            assertEquals(1.0, filled, 1e-6)
            angleClose(35.0, fit.bearingDegrees)
        }
    }

    @Test fun cameraZoomMatchesTheMercatorFormula() {
        val frame = SurveyHoleFrame(0.0, SurveyPoint(47.69, -117.46), 400.0, 50.0, SurveyProjection(origin, 0.0))
        val fit = SurveyCamera.fit(frame, 400.0, 400.0)
        val expected = Math.log(156_543.03392 * cos(47.69 * PI / 180) / (400.0 / 400.0)) / Math.log(2.0)
        assertEquals(expected, fit.zoom, 1e-9)
        assertEquals(400.0 / 400.0, 156_543.03392 * cos(47.69 * PI / 180) / 2.0.pow(fit.zoom), 1e-9)
    }

    @Test fun cameraZoomIsClampedAndToleratesAZeroSizedView() {
        val tiny = SurveyHoleFrame(0.0, origin, 0.01, 0.01, SurveyProjection(origin, 0.0))
        assertEquals(SurveyCamera.MAX_ZOOM, SurveyCamera.fit(tiny, 2000.0, 2000.0).zoom, 0.0)
        assertTrue("a zero-sized view still gives a finite zoom", SurveyCamera.fit(tiny, 0.0, 0.0).zoom.isFinite())
        val huge = SurveyHoleFrame(0.0, origin, 5_000_000.0, 1.0, SurveyProjection(origin, 0.0))
        assertEquals(SurveyCamera.MIN_ZOOM, SurveyCamera.fit(huge, 300.0, 300.0).zoom, 0.0)
        assertEquals(10.0, SurveyCamera.fit(tiny, 1.0, 1.0, bearingDegrees = -350.0).bearingDegrees, 1e-9)
    }
}
