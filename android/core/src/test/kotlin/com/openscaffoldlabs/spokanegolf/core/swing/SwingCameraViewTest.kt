package com.openscaffoldlabs.spokanegolf.core.swing

import com.openscaffoldlabs.spokanegolf.core.swing.SwingTestSupport.faceOn
import com.openscaffoldlabs.spokanegolf.core.swing.SwingTestSupport.offAxis
import com.openscaffoldlabs.spokanegolf.core.swing.SwingTestSupport.rerender
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * Face-on and off-axis clips: shoulder and hip turn must read realistic, non-zero values (a face-on phone video
 * used to report 0 degrees shoulder turn because the down-the-line formula clamped a narrowing shoulder line to zero).
 */
class SwingCameraViewTest {
    private fun SwingAnalysisReport.value(kind: SwingMetricKind): Double = metric(kind)!!.value

    @Test
    fun downTheLineSampleIsDetectedAsDownTheLine() {
        val report = SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.capture(SampleSwingSequence.Style.CLEAN))
        assertEquals(SwingCameraView.DOWN_THE_LINE, report.cameraView)
        assertEquals(90.0, report.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), 3.0)
        assertEquals(47.0, report.value(SwingMetricKind.HIP_TURN_AT_TOP), 3.0)
    }

    @Test
    fun faceOnCleanSwingReportsRealisticNonZeroTurns() {
        val report = SwingBiomechanicsAnalyzer.analyze(faceOn(SampleSwingSequence.Settings.clean))
        assertEquals(SwingCameraView.FACE_ON, report.cameraView)
        val shoulder = report.value(SwingMetricKind.SHOULDER_TURN_AT_TOP)
        val hip = report.value(SwingMetricKind.HIP_TURN_AT_TOP)
        assertTrue(shoulder > 0)
        assertTrue(hip > 0)
        assertEquals(90.0, shoulder, 4.0)
        assertEquals(47.0, hip, 4.0)
        assertTrue(shoulder in 60.0..100.0)
        assertTrue(hip in 30.0..55.0)
        assertNull(report.finding(SwingFaultKind.SHORT_SHOULDER_TURN))
        assertEquals(shoulder, report.overlay.shoulderTurnDegrees ?: 0.0, 0.001)
    }

    @Test
    fun faceOnShortTurnIsMeasuredAndFlagged() {
        val report = SwingBiomechanicsAnalyzer.analyze(faceOn(SampleSwingSequence.Settings.earlyExtension))
        assertEquals(SwingCameraView.FACE_ON, report.cameraView)
        assertEquals(72.0, report.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), 4.0)
        assertEquals(36.0, report.value(SwingMetricKind.HIP_TURN_AT_TOP), 4.0)
        assertNotNull(report.finding(SwingFaultKind.SHORT_SHOULDER_TURN))
    }

    @Test
    fun faceOnWhenGolferIsWiderThanTheTorsoEstimateUsesTheWidestSeenWidth() {
        // 25% wider than the torso estimate: W comes from the clip, not the estimate, so the turn stays accurate.
        val report = SwingBiomechanicsAnalyzer.analyze(faceOn(SampleSwingSequence.Settings.clean, widthScale = 1.25))
        assertEquals(90.0, report.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), 4.0)
        assertEquals(47.0, report.value(SwingMetricKind.HIP_TURN_AT_TOP), 4.0)
    }

    @Test
    fun faceOnShouldersCrossingPastNinetyDegrees() {
        // Keep the down-the-line model in asin range; render past 90 face on below.
        val settings = SampleSwingSequence.Settings.clean.copy(shoulderTurnAtTop = 89.0)
        val capture = rerender(settings, widthScale = 1.1) { turn, width -> width * cos((turn * 105.0 / 89.0) * PI / 180) }
        val report = SwingBiomechanicsAnalyzer.analyze(capture)
        assertEquals(SwingCameraView.FACE_ON, report.cameraView)
        assertTrue(report.value(SwingMetricKind.SHOULDER_TURN_AT_TOP) > 95)
    }

    @Test
    fun offAxisDownTheLineNeverClampsToZero() {
        // Camera 30 degrees off the target line: hips start "wider" than they are at the top on screen.
        val report = SwingBiomechanicsAnalyzer.analyze(offAxis(SampleSwingSequence.Settings.clean, -30.0))
        assertEquals(SwingCameraView.DOWN_THE_LINE, report.cameraView)
        assertEquals(90.0, report.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), 4.0)
        assertEquals(47.0, report.value(SwingMetricKind.HIP_TURN_AT_TOP), 4.0)
    }

    @Test
    fun slightOffAxisDownTheLine() {
        val report = SwingBiomechanicsAnalyzer.analyze(offAxis(SampleSwingSequence.Settings.earlyExtension, -15.0))
        assertEquals(SwingCameraView.DOWN_THE_LINE, report.cameraView)
        assertEquals(72.0, report.value(SwingMetricKind.SHOULDER_TURN_AT_TOP), 4.0)
        assertEquals(36.0, report.value(SwingMetricKind.HIP_TURN_AT_TOP), 4.0)
    }

    @Test
    fun cameraViewThreshold() {
        val w = 0.2
        fun frame(seen: Double) = SwingPoseFrame(0.0, mapOf(
            SwingJoint.LEFT_SHOULDER to NormalizedPoint(0.5 + seen / 2, 0.4),
            SwingJoint.RIGHT_SHOULDER to NormalizedPoint(0.5 - seen / 2, 0.4),
        ))
        assertEquals(SwingCameraView.FACE_ON, SwingBiomechanicsAnalyzer.detectCameraView(frame(0.81 * w), w, 1.0))
        assertEquals(SwingCameraView.DOWN_THE_LINE, SwingBiomechanicsAnalyzer.detectCameraView(frame(0.79 * w), w, 1.0))
        assertEquals(SwingCameraView.DOWN_THE_LINE, SwingBiomechanicsAnalyzer.detectCameraView(SwingPoseFrame(0.0, emptyMap()), w, 1.0))
    }

    @Test
    fun turnDegreesDirectFormulas() {
        val w = 0.2
        fun p(x: Double) = NormalizedPoint(x, 0.5)
        // Face on: full width at address, zero width at top => 90.
        val faceOn = SwingBiomechanicsAnalyzer.turnDegrees(
            p(0.5), p(0.5), baseline = p(0.6) to p(0.4), trueWidth = w, maxSeenWidth = w,
            view = SwingCameraView.FACE_ON, aspect = 1.0)!!
        assertEquals(90.0, faceOn, 0.001)
        // Down the line: signed -30 at address to +60 at top => 90.
        val s30 = w * sin(30 * PI / 180)
        val s60 = w * sin(60 * PI / 180)
        val dtl = SwingBiomechanicsAnalyzer.turnDegrees(
            p(0.5 + s60 / 2), p(0.5 - s60 / 2), baseline = p(0.5 - s30 / 2) to p(0.5 + s30 / 2),
            trueWidth = w, view = SwingCameraView.DOWN_THE_LINE, aspect = 1.0)!!
        assertEquals(90.0, dtl, 0.001)
    }

    @Test
    fun reportDecodesWithoutCameraView() {
        val report = SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.capture(SampleSwingSequence.Style.CLEAN))
        val json = Json.encodeToString(report)
        val stripped = JsonObject(Json.parseToJsonElement(json).jsonObject.filterKeys { it != "cameraView" })
        val decoded = Json.decodeFromString<SwingAnalysisReport>(stripped.toString())
        assertNull(decoded.cameraView)
        assertEquals(report.copy(cameraView = null), decoded)
    }

    @Test
    fun cameraViewOverrideForcesTheView() {
        val capture = SampleSwingSequence.capture(SampleSwingSequence.Style.CLEAN)
        val forced = SwingAnalysis.analyze(capture, cameraView = SwingCameraView.FACE_ON)
        assertEquals(SwingCameraView.FACE_ON, forced.cameraView)
        assertEquals(SwingCameraView.DOWN_THE_LINE, SwingAnalysis.analyze(capture).cameraView)
    }
}
