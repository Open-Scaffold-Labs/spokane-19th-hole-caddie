package com.openscaffoldlabs.spokanegolf.core.swing

import com.openscaffoldlabs.spokanegolf.core.swing.SwingTestSupport.aspect
import com.openscaffoldlabs.spokanegolf.core.swing.SwingTestSupport.faceOn
import com.openscaffoldlabs.spokanegolf.core.swing.SwingTestSupport.offAxis
import com.openscaffoldlabs.spokanegolf.core.swing.SwingTestSupport.rerender
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.cos

/**
 * A left/right joint swap in a frame or two must not flip a 40 degree face-on turn to 140, and a camera about 45
 * degrees off the target line must still read the true turn.
 */
class SwingJointSwapGuardTest {
    private val clean = SampleSwingSequence.Settings.clean
    private val earlyExtension = SampleSwingSequence.Settings.earlyExtension

    /** Swaps left and right shoulders and hips in the given frames. */
    private fun swapped(capture: SwingCapture, indices: Set<Int>): SwingCapture {
        val frames = capture.frames.mapIndexed { index, frame ->
            if (index !in indices) return@mapIndexed frame
            val joints = frame.joints.toMutableMap()
            for ((l, r) in listOf(SwingJoint.LEFT_SHOULDER to SwingJoint.RIGHT_SHOULDER, SwingJoint.LEFT_HIP to SwingJoint.RIGHT_HIP)) {
                val a = joints[l]
                val b = joints[r]
                if (b != null) joints[l] = b else joints.remove(l)
                if (a != null) joints[r] = a else joints.remove(r)
            }
            SwingPoseFrame(frame.timestamp, joints)
        }
        return SwingCapture(frames, capture.aspectRatio, capture.isSampleData)
    }

    private fun topIndex(capture: SwingCapture): Int =
        SwingKeyframeDetector.detect(capture.frames, capture.aspectRatio).top

    private fun SwingAnalysisReport.value(kind: SwingMetricKind): Double = metric(kind)!!.value

    // Swap guard

    @Test
    fun anUnswappedClipIsLeftAlone() {
        val capture = faceOn(clean)
        val result = SwingJointSwapGuard.corrected(capture.frames, aspect)
        assertEquals(0, result.correctedPairFrames)
        assertNull(result.note)
        assertEquals(capture.frames, result.frames)
        val report = SwingBiomechanicsAnalyzer.analyze(capture)
        assertFalse(report.notes.any { it.contains("swapped") })
    }

    @Test
    fun sampleClipsAreNeverTouchedByTheGuard() {
        for (style in listOf(SampleSwingSequence.Style.CLEAN, SampleSwingSequence.Style.EARLY_EXTENSION)) {
            val capture = SampleSwingSequence.capture(style)
            assertEquals(0, SwingJointSwapGuard.corrected(capture.frames, aspect).correctedPairFrames)
        }
    }

    @Test
    fun swappedFaceOnTopFrameDoesNotFlipTheHipTurnTo140() {
        val capture = faceOn(clean)
        val top = topIndex(capture)
        val cleanReport = SwingBiomechanicsAnalyzer.analyze(capture)
        val cleanHip = cleanReport.value(SwingMetricKind.HIP_TURN_AT_TOP)
        assertEquals(47.0, cleanHip, 4.0)

        val report = SwingBiomechanicsAnalyzer.analyze(swapped(capture, setOf(top)))
        val hip = report.value(SwingMetricKind.HIP_TURN_AT_TOP)
        assertEquals("a swapped top frame must not read ${180 - cleanHip}", cleanHip, hip, 1.0)
        assertTrue(hip < 90)
        assertEquals(cleanReport.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), report.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), 1.0)
        assertTrue("the report says it corrected a swap", report.notes.any { it.contains("swapped") })
    }

    @Test
    fun swapThatStaysSwappedFromTheTopOnwardIsAlsoCorrected() {
        val capture = faceOn(earlyExtension)
        val top = topIndex(capture)
        val cleanReport = SwingBiomechanicsAnalyzer.analyze(capture)
        val tail = (top until capture.frames.size).toSet()
        val report = SwingBiomechanicsAnalyzer.analyze(swapped(capture, tail))
        assertEquals(cleanReport.value(SwingMetricKind.HIP_TURN_AT_TOP), report.value(SwingMetricKind.HIP_TURN_AT_TOP), 1.0)
        assertTrue(report.value(SwingMetricKind.HIP_TURN_AT_TOP) < 90)
    }

    @Test
    fun swappedDownTheLineTopFrameKeepsTheTurn() {
        val capture = offAxis(clean, 0.0)
        val top = topIndex(capture)
        val cleanReport = SwingBiomechanicsAnalyzer.analyze(capture)
        val report = SwingBiomechanicsAnalyzer.analyze(swapped(capture, setOf(top)))
        assertEquals(cleanReport.value(SwingMetricKind.HIP_TURN_AT_TOP), report.value(SwingMetricKind.HIP_TURN_AT_TOP), 1.0)
        assertEquals(cleanReport.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), report.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), 1.0)
    }

    @Test
    fun realCrossingPastNinetyDegreesIsNotMistakenForASwap() {
        val settings = clean.copy(shoulderTurnAtTop = 89.0)
        val capture = rerender(settings, widthScale = 1.1) { turn, width -> width * cos((turn * 105.0 / 89.0) * PI / 180) }
        assertEquals(0, SwingJointSwapGuard.corrected(capture.frames, aspect).correctedPairFrames)
        assertTrue(SwingBiomechanicsAnalyzer.analyze(capture).value(SwingMetricKind.SHOULDER_TURN_AT_TOP) > 95)
    }

    // Camera about 45 degrees off the target line

    @Test
    fun fortyFiveDegreeCameraStillReadsTheRealTurn() {
        for (offset in listOf(-40.0, -45.0, -50.0)) {
            val c = SwingBiomechanicsAnalyzer.analyze(offAxis(clean, offset))
            assertEquals("shoulders at $offset", 90.0, c.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), 5.0)
            assertEquals("hips at $offset", 47.0, c.value(SwingMetricKind.HIP_TURN_AT_TOP), 5.0)
            val short = SwingBiomechanicsAnalyzer.analyze(offAxis(earlyExtension, offset))
            assertEquals("short shoulders at $offset", 72.0, short.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), 5.0)
            assertEquals("short hips at $offset", 36.0, short.value(SwingMetricKind.HIP_TURN_AT_TOP), 5.0)
        }
    }

    @Test
    fun fortyFiveDegreeCameraWithSwappedFrameKeepsTheTurn() {
        val capture = offAxis(clean, -45.0)
        val top = topIndex(capture)
        val cleanReport = SwingBiomechanicsAnalyzer.analyze(capture)
        val report = SwingBiomechanicsAnalyzer.analyze(swapped(capture, setOf(top)))
        assertEquals(cleanReport.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), report.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), 3.0)
        // At 45 degrees the hip line is almost end-on at the top (about 2 degrees of seen width), so a swap there
        // cannot be told from noise and costs a few degrees at most. It must never become a 90+ error.
        assertEquals(cleanReport.value(SwingMetricKind.HIP_TURN_AT_TOP), report.value(SwingMetricKind.HIP_TURN_AT_TOP), 6.0)
    }
}
