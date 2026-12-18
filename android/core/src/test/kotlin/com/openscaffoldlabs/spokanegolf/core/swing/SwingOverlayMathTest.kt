package com.openscaffoldlabs.spokanegolf.core.swing

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

class SwingOverlayMathTest {
    @Test fun splitHandPathSplitsAtTopAndSharesTopPoint() {
        val capture = SampleSwingSequence.capture(SampleSwingSequence.Style.EARLY_EXTENSION)
        val report = SwingAnalysis.analyze(capture, SwingCameraView.DOWN_THE_LINE)
        val split = SwingOverlayMath.splitHandPath(report.overlay.handPath, report.keyframes)

        val expectedTopOffset = report.keyframes.top - report.keyframes.address
        assertEquals(expectedTopOffset + 1, split.backswing.size)
        assertEquals(report.overlay.handPath.size - expectedTopOffset, split.downswing.size)
        assertEquals(report.overlay.handPath.first(), split.backswing.first())
        assertEquals(split.backswing.last(), split.downswing.first())
        assertEquals(report.overlay.handPath.last(), split.downswing.last())
        assertEquals(
            listOf(SwingKeyframePhase.ADDRESS, SwingKeyframePhase.TOP, SwingKeyframePhase.IMPACT, SwingKeyframePhase.FINISH),
            split.markers.map { it.phase },
        )
    }

    @Test fun smoothCurvePassesThroughTrackedPointsAndStaysBounded() {
        val pts = listOf(
            NormalizedPoint(0.50, 0.70),
            NormalizedPoint(0.42, 0.62),
            NormalizedPoint(0.35, 0.46),
            NormalizedPoint(0.38, 0.30),
            NormalizedPoint(0.46, 0.24),
        )
        val segments = SwingOverlayMath.smoothCurve(pts)
        assertEquals(pts.size - 1, segments.size)
        segments.forEachIndexed { i, seg ->
            assertEquals(pts[i], seg.start)
            assertEquals(pts[i + 1], seg.end)
            val chord = hypot(seg.end.x - seg.start.x, seg.end.y - seg.start.y)
            val minX = min(seg.start.x, seg.end.x) - 0.13 * chord
            val maxX = max(seg.start.x, seg.end.x) + 0.13 * chord
            val minY = min(seg.start.y, seg.end.y) - 0.13 * chord
            val maxY = max(seg.start.y, seg.end.y) + 0.13 * chord
            for (step in 0..10) {
                val p = seg.point(step / 10.0)
                assertTrue(p.x in minX..maxX)
                assertTrue(p.y in minY..maxY)
            }
        }
    }

    @Test fun markerLabelLayoutKeepsCloseLabelsInsideFrameAndSeparate() {
        val markers = listOf(
            SwingPathMarker(SwingKeyframePhase.ADDRESS, NormalizedPoint(0.52, 0.68)),
            SwingPathMarker(SwingKeyframePhase.TOP, NormalizedPoint(0.10, 0.12)),
            SwingPathMarker(SwingKeyframePhase.IMPACT, NormalizedPoint(0.53, 0.67)),
            SwingPathMarker(SwingKeyframePhase.FINISH, NormalizedPoint(0.92, 0.14)),
        )
        val sizes = mapOf(
            SwingKeyframePhase.ADDRESS to NormalizedPoint(0.18, 0.055),
            SwingKeyframePhase.TOP to NormalizedPoint(0.10, 0.055),
            SwingKeyframePhase.IMPACT to NormalizedPoint(0.16, 0.055),
            SwingKeyframePhase.FINISH to NormalizedPoint(0.14, 0.055),
        )
        val margin = 0.02
        val placed = SwingOverlayMath.layoutMarkerLabels(markers, sizes, margin)
        assertEquals(4, placed.size)
        for (item in placed) {
            assertTrue(item.rect.minX >= margin - 1e-6)
            assertTrue(item.rect.minY >= margin - 1e-6)
            assertTrue(item.rect.maxX <= 1.0 - margin + 1e-6)
            assertTrue(item.rect.maxY <= 1.0 - margin + 1e-6)
        }
        for (i in placed.indices) {
            for (j in i + 1 until placed.size) {
                assertFalse("Labels ${placed[i].text} and ${placed[j].text} overlap", placed[i].rect.intersects(placed[j].rect))
            }
        }
    }

    @Test fun swingPlaneAvailableOnlyOnDownTheLineWithDetectedJoints() {
        val capture = SampleSwingSequence.capture(SampleSwingSequence.Style.EARLY_EXTENSION)
        val dtl = SwingAnalysis.analyze(capture, SwingCameraView.DOWN_THE_LINE)
        val plane = dtl.overlay.swingPlane
        assertNotNull(plane)
        assertEquals(SwingOverlayMath.HANDS_SHOULDERS_PLANE_LABEL, plane!!.label)
        val address = capture.frames[dtl.keyframes.address]
        assertEquals(address.hands, plane.start)
        assertEquals(address.shoulderCenter, plane.through)

        val faceOn = SwingAnalysis.analyze(capture, SwingCameraView.FACE_ON)
        assertNull(faceOn.overlay.swingPlane)
        assertNull(SwingOverlayMath.swingPlane(null, address))

        val noHands = SwingPoseFrame(0.0, mapOf(
            SwingJoint.LEFT_SHOULDER to NormalizedPoint(0.4, 0.3),
            SwingJoint.RIGHT_SHOULDER to NormalizedPoint(0.5, 0.3),
        ))
        assertNull(SwingOverlayMath.swingPlane(SwingCameraView.DOWN_THE_LINE, noHands))
    }

    @Test fun playbackInterpolationProgressesFromBackswingToDownswing() {
        val capture = SampleSwingSequence.capture(SampleSwingSequence.Style.EARLY_EXTENSION)
        val report = SwingAnalysis.analyze(capture, SwingCameraView.DOWN_THE_LINE)
        val kf = report.keyframes
        val addressT = capture.frames[kf.address].timestamp
        val topT = capture.frames[kf.top].timestamp
        val finishT = capture.frames[kf.finish].timestamp

        val before = SwingOverlayMath.handPathUpTo(report.overlay.handPath, kf, capture.frames, addressT - 0.1)
        assertTrue(before.backswing.isEmpty())
        assertTrue(before.downswing.isEmpty())

        val midBack = SwingOverlayMath.handPathUpTo(report.overlay.handPath, kf, capture.frames, (addressT + topT) / 2.0)
        assertTrue(midBack.backswing.size > 1)
        assertTrue(midBack.downswing.isEmpty())

        val midDown = SwingOverlayMath.handPathUpTo(report.overlay.handPath, kf, capture.frames, (topT + finishT) / 2.0)
        assertEquals(kf.top - kf.address + 1, midDown.backswing.size)
        assertTrue(midDown.downswing.size > 1)

        val after = SwingOverlayMath.handPathUpTo(report.overlay.handPath, kf, capture.frames, finishT + 1.0)
        assertEquals(4, after.markers.size)

        val midPose = SwingOverlayMath.poseFrame(capture, (addressT + topT) / 2.0)
        assertNotNull(midPose?.hands)
    }

    @Test fun comparisonAlignmentAlignsAtAddressAndPreservesShape() {
        val currentCap = SampleSwingSequence.capture(SampleSwingSequence.Style.EARLY_EXTENSION)
        val currentRep = SwingAnalysis.analyze(currentCap, SwingCameraView.DOWN_THE_LINE)
        val currentSplit = SwingOverlayMath.splitHandPath(currentRep.overlay.handPath, currentRep.keyframes)

        val refCap = SampleSwingSequence.capture(SampleSwingSequence.Style.CLEAN)
        val refRep = SwingAnalysis.analyze(refCap, SwingCameraView.DOWN_THE_LINE)
        val shifted = refRep.overlay.handPath.map { NormalizedPoint(it.x + 0.07, it.y - 0.04) }
        val refSplit = SwingOverlayMath.splitHandPath(shifted, refRep.keyframes)

        val comp = SwingOverlayMath.alignedComparison(currentSplit, refSplit, "Earlier swing")
        assertNotNull(comp)
        assertEquals(currentSplit.backswing.first().x, comp!!.backswing.first().x, 1e-9)
        assertEquals(currentSplit.backswing.first().y, comp.backswing.first().y, 1e-9)
        assertEquals(
            refSplit.backswing.last().x - refSplit.backswing.first().x,
            comp.backswing.last().x - comp.backswing.first().x,
            1e-9,
        )
    }
}
