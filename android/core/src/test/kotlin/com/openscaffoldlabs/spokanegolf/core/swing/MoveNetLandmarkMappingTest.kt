package com.openscaffoldlabs.spokanegolf.core.swing

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MoveNetLandmarkMappingTest {
    @Test
    fun mapsTheSeventeenCocoKeypointsToTheSwingJointSet() {
        val m = MoveNetLandmarkMapping.jointForIndex
        assertEquals(SwingJoint.NOSE, m[0])
        assertEquals(SwingJoint.LEFT_SHOULDER, m[5])
        assertEquals(SwingJoint.RIGHT_SHOULDER, m[6])
        assertEquals(SwingJoint.LEFT_ELBOW, m[7])
        assertEquals(SwingJoint.RIGHT_ELBOW, m[8])
        assertEquals(SwingJoint.LEFT_WRIST, m[9])
        assertEquals(SwingJoint.RIGHT_WRIST, m[10])
        assertEquals(SwingJoint.LEFT_HIP, m[11])
        assertEquals(SwingJoint.RIGHT_HIP, m[12])
        assertEquals(SwingJoint.LEFT_KNEE, m[13])
        assertEquals(SwingJoint.RIGHT_KNEE, m[14])
        assertEquals(SwingJoint.LEFT_ANKLE, m[15])
        assertEquals(SwingJoint.RIGHT_ANKLE, m[16])
        // Eyes and ears are unused; every Swing joint is covered exactly once.
        for (i in 1..4) assertNull(m[i])
        assertEquals(SwingJoint.entries.toSet(), m.values.toSet())
        assertEquals(SwingJoint.entries.size, m.size)
        assertTrue(m.keys.all { it in 0 until MoveNetLandmarkMapping.keypointCount })
    }

    /** Keypoints with x = index / 100 and y = 0.5, all confident. */
    private fun keypoints(confidence: Double = 0.9) = List(17) { PoseKeypoint(it / 100.0, 0.5, confidence) }

    @Test
    fun buildsAFrameAndDropsLowConfidenceJoints() {
        val kps = keypoints().toMutableList()
        kps[9] = PoseKeypoint(0.09, 0.5, 0.1)
        val frame = MoveNetLandmarkMapping.fromKeypoints(1.5, kps)!!
        assertEquals(1.5, frame.timestamp, 0.0)
        assertEquals(NormalizedPoint(0.05, 0.5), frame.leftShoulder)
        assertEquals(NormalizedPoint(0.12, 0.5), frame.rightHip)
        assertNull(frame.leftWrist)
        assertNotNull(frame.rightWrist)
        assertEquals(12, frame.joints.size)
    }

    @Test
    fun noConfidentJointMeansNoFrame() {
        assertNull(MoveNetLandmarkMapping.fromKeypoints(0.0, keypoints(confidence = 0.1)))
        assertNull(MoveNetLandmarkMapping.fromKeypoints(0.0, emptyList()))
    }

    @Test
    fun rawTriplesAreReadInTheirDeclaredOrder() {
        val xyc = FloatArray(51)
        val yxs = FloatArray(51)
        for (i in 0 until 17) {
            xyc[i * 3] = 0.25f; xyc[i * 3 + 1] = 0.75f; xyc[i * 3 + 2] = 0.9f
            yxs[i * 3] = 0.75f; yxs[i * 3 + 1] = 0.25f; yxs[i * 3 + 2] = 0.9f
        }
        val a = MoveNetLandmarkMapping.fromXyConfidence(0.0, xyc)!!
        val b = MoveNetLandmarkMapping.fromYxScore(0.0, yxs)!!
        assertEquals(a, b)
        assertEquals(NormalizedPoint(0.25, 0.75), a.head)
    }

    @Test
    fun mirroredInputSwapsLeftAndRightAndFlipsX() {
        val kps = keypoints()
        val plain = MoveNetLandmarkMapping.fromKeypoints(0.0, kps)!!
        val mirrored = MoveNetLandmarkMapping.fromKeypoints(0.0, kps, mirrored = true)!!
        assertEquals(1 - plain.leftShoulder!!.x, mirrored.rightShoulder!!.x, 1e-9)
        assertEquals(1 - plain.rightAnkle!!.x, mirrored.leftAnkle!!.x, 1e-9)
        assertEquals(1 - plain.head!!.x, mirrored.head!!.x, 1e-9)
        assertFalse(plain == mirrored)
    }

    @Test
    fun aMirroredFeedOfTheSampleSwingStillAnalyzesAsTheSameSwing() {
        val sample = SampleSwingSequence.capture(SampleSwingSequence.Style.EARLY_EXTENSION)
        val order = listOf(
            SwingJoint.NOSE, null, null, null, null,
            SwingJoint.LEFT_SHOULDER, SwingJoint.RIGHT_SHOULDER, SwingJoint.LEFT_ELBOW, SwingJoint.RIGHT_ELBOW,
            SwingJoint.LEFT_WRIST, SwingJoint.RIGHT_WRIST, SwingJoint.LEFT_HIP, SwingJoint.RIGHT_HIP,
            SwingJoint.LEFT_KNEE, SwingJoint.RIGHT_KNEE, SwingJoint.LEFT_ANKLE, SwingJoint.RIGHT_ANKLE,
        )
        // Simulate a mirrored preview: x flipped and the model's left/right exchanged.
        val frames = sample.frames.map { f ->
            val kps = order.map { joint ->
                val p = joint?.let { f[it] }
                if (p == null) PoseKeypoint(0.0, 0.0, 0.0) else PoseKeypoint(1 - p.x, p.y, 0.9)
            }.toMutableList()
            for ((a, b) in listOf(5 to 6, 7 to 8, 9 to 10, 11 to 12, 13 to 14, 15 to 16)) {
                val t = kps[a]; kps[a] = kps[b]; kps[b] = t
            }
            MoveNetLandmarkMapping.fromKeypoints(f.timestamp, kps, mirrored = true)!!
        }
        val report = SwingAnalysis.analyze(frames, sample.aspectRatio)
        val original = SwingAnalysis.analyze(sample.frames, sample.aspectRatio)
        assertEquals(original.keyframes, report.keyframes)
        assertEquals(original.swingScore, report.swingScore)
        assertEquals(original.metrics.map { it.kind }, report.metrics.map { it.kind })
    }
}
