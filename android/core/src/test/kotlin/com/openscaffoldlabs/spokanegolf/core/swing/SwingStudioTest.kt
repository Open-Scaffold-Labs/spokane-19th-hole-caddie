package com.openscaffoldlabs.spokanegolf.core.swing

import kotlin.math.*
import org.junit.Assert.*
import org.junit.Test

class SwingStudioTest {
    @Test fun levelingNeedsTwoEdgesAndSeveralFrames() {
        val w = 120
        val h = 160
        for (degrees in listOf(-10, -7, 0, 7, 10)) {
            val slope = tan(degrees * PI / 180)
            val pixels = IntArray(w*h) { i ->
                val col = i%w + ((i/w - 80) * slope).roundToInt()
                if (col in 20 until 100) 220 else 10
            }
            val reading = requireNotNull(StudioScene.vote(pixels, w, h))
            assertEquals(degrees.toDouble(), reading, 2.0)
            assertEquals(reading, requireNotNull(StudioScene.from(List(3) { reading }).roll), 0.01)
            for (y in 0 until h) for (x in 60 until w) pixels[y*w+x] = 220
            assertNull(StudioScene.vote(pixels, w, h))
        }
        assertNull(StudioScene.from(listOf(7.0, 7.0)).roll)
        assertNull(StudioScene.from(listOf(7.0, 7.0, -5.0, 7.0)).roll)
    }

    @Test fun rotationRespectsAspectAndRetainsMotion() {
        for (aspect in listOf(9.0/16, 16.0/9)) {
            val a = 7 * PI / 180
            val p = NormalizedPoint(0.5 - sin(a) * 0.2 / aspect, 0.5 + cos(a) * 0.2)
            val flat = SwingStudy.level(p, aspect, 7.0)
            assertEquals(0.0, flat.x, 1e-8)
            assertEquals(0.2, flat.y, 1e-8)
        }
    }

    @Test fun movingCameraKeepsVideoTimesAndSuppressesSpatialClaims() {
        val base = SampleSwingSequence.capture(SampleSwingSequence.Style.CLEAN)
        val report = SwingAnalysis.analyze(base)
        val info = SwingStudy(base, report)
        assertTrue(info.complete)
        assertNotNull(info.backswing)
        val capture = SwingCapture(base.frames, base.aspectRatio, false, StudioScene.from(listOf(-6.0, 0.0, 8.0)))
        val moving = SwingStudy(capture, report)
        assertFalse(moving.stable)
        assertEquals(info.downswing, moving.downswing)
        assertNull(moving.trunkDegrees)
        assertNull(moving.projectedReference)
        assertFalse(info.allowsOverlay(moving))
    }

    @Test fun manualChoiceCannotCreateAngles() {
        val clip = SampleSwingSequence.capture(SampleSwingSequence.Style.CLEAN)
        val report = SwingAnalysis.analyze(clip)
        val info = SwingStudy(clip, report)
        val opposite = SwingStudy(clip, report, SwingCameraView.FACE_ON)
        assertEquals(SwingCameraView.DOWN_THE_LINE, info.view)
        assertNull(opposite.elbowDegrees)
        assertFalse(info.allowsOverlay(opposite))
    }
}
