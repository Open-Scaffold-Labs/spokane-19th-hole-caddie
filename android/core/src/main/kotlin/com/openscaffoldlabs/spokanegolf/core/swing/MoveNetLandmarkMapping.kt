package com.openscaffoldlabs.spokanegolf.core.swing

/** One pose keypoint as a pose model reports it: normalized image x and y (0..1, origin top-left, y down) and a confidence. */
data class PoseKeypoint(val x: Double, val y: Double, val confidence: Double)

/**
 * Pure mapping from the 17 COCO keypoints a MoveNet-style pose model returns to the Swing Coach joint set, and the
 * builder that turns raw keypoints into [SwingPoseFrame]s for the analyzer.
 *
 * MoveNet order: 0 nose, 1 left eye, 2 right eye, 3 left ear, 4 right ear, 5 left shoulder, 6 right shoulder,
 * 7 left elbow, 8 right elbow, 9 left wrist, 10 right wrist, 11 left hip, 12 right hip, 13 left knee, 14 right knee,
 * 15 left ankle, 16 right ankle. Eyes and ears are not used. The Swing Coach joint set has no neck or root joint: the
 * analyzer derives the shoulder center and hip center itself from the shoulder and hip pairs, so no derived joints
 * are added here.
 *
 * MoveNet's raw output is ordered (y, x, score) per keypoint, y first. [fromYxScore] takes that layout directly;
 * [fromKeypoints] and [fromXyConfidence] take (x, y, confidence). Coordinates are already top-left origin with y down,
 * the same as the analyzer, so there is no flip. If the image fed to the model was letterboxed or cropped, convert
 * the keypoints back to full-frame normalized coordinates before calling.
 *
 * Left and right are the golfer's own, which is what the model reports for a clip that is not mirrored. If the source
 * was a mirrored (selfie) preview, pass `mirrored = true`: x is flipped and every left/right pair is exchanged.
 * Occasional per-frame left/right swaps inside a clip are corrected later by [SwingJointSwapGuard].
 */
object MoveNetLandmarkMapping {
    const val keypointCount = 17

    /** Keypoints below this confidence are treated as untracked (the same cut the iOS extractor uses). */
    const val minimumConfidence = 0.3

    /** MoveNet keypoint index to Swing Coach joint. Indices 1 to 4 (eyes, ears) are intentionally absent. */
    val jointForIndex: Map<Int, SwingJoint> = mapOf(
        0 to SwingJoint.NOSE,
        5 to SwingJoint.LEFT_SHOULDER, 6 to SwingJoint.RIGHT_SHOULDER,
        7 to SwingJoint.LEFT_ELBOW, 8 to SwingJoint.RIGHT_ELBOW,
        9 to SwingJoint.LEFT_WRIST, 10 to SwingJoint.RIGHT_WRIST,
        11 to SwingJoint.LEFT_HIP, 12 to SwingJoint.RIGHT_HIP,
        13 to SwingJoint.LEFT_KNEE, 14 to SwingJoint.RIGHT_KNEE,
        15 to SwingJoint.LEFT_ANKLE, 16 to SwingJoint.RIGHT_ANKLE,
    )

    private val mirrorOf: Map<SwingJoint, SwingJoint> = mapOf(
        SwingJoint.LEFT_SHOULDER to SwingJoint.RIGHT_SHOULDER, SwingJoint.RIGHT_SHOULDER to SwingJoint.LEFT_SHOULDER,
        SwingJoint.LEFT_ELBOW to SwingJoint.RIGHT_ELBOW, SwingJoint.RIGHT_ELBOW to SwingJoint.LEFT_ELBOW,
        SwingJoint.LEFT_WRIST to SwingJoint.RIGHT_WRIST, SwingJoint.RIGHT_WRIST to SwingJoint.LEFT_WRIST,
        SwingJoint.LEFT_HIP to SwingJoint.RIGHT_HIP, SwingJoint.RIGHT_HIP to SwingJoint.LEFT_HIP,
        SwingJoint.LEFT_KNEE to SwingJoint.RIGHT_KNEE, SwingJoint.RIGHT_KNEE to SwingJoint.LEFT_KNEE,
        SwingJoint.LEFT_ANKLE to SwingJoint.RIGHT_ANKLE, SwingJoint.RIGHT_ANKLE to SwingJoint.LEFT_ANKLE,
    )

    /**
     * Builds one frame from up to 17 keypoints in MoveNet order. Returns null when no joint is confident enough
     * (the caller skips that frame). Keypoints beyond index 16 are ignored; a shorter list simply leaves joints absent.
     */
    fun fromKeypoints(
        timestampSeconds: Double,
        keypoints: List<PoseKeypoint>,
        mirrored: Boolean = false,
        minimumConfidence: Double = MoveNetLandmarkMapping.minimumConfidence,
    ): SwingPoseFrame? {
        val joints = mutableMapOf<SwingJoint, NormalizedPoint>()
        for ((index, joint) in jointForIndex) {
            val k = keypoints.getOrNull(index) ?: continue
            if (!k.confidence.isFinite() || k.confidence < minimumConfidence) continue
            val point = NormalizedPoint(if (mirrored) 1 - k.x else k.x, k.y)
            joints[if (mirrored) mirrorOf[joint] ?: joint else joint] = point
        }
        return if (joints.isEmpty()) null else SwingPoseFrame(timestampSeconds, joints)
    }

    /** Flat (x, y, confidence) triples, 3 values per keypoint, 17 keypoints in MoveNet order. */
    fun fromXyConfidence(
        timestampSeconds: Double,
        values: FloatArray,
        mirrored: Boolean = false,
        minimumConfidence: Double = MoveNetLandmarkMapping.minimumConfidence,
    ): SwingPoseFrame? = fromKeypoints(
        timestampSeconds,
        List(values.size / 3) { PoseKeypoint(values[it * 3].toDouble(), values[it * 3 + 1].toDouble(), values[it * 3 + 2].toDouble()) },
        mirrored, minimumConfidence,
    )

    /** The model's native flat output: (y, x, score) triples, 17 keypoints, as in a [1, 1, 17, 3] tensor. */
    fun fromYxScore(
        timestampSeconds: Double,
        values: FloatArray,
        mirrored: Boolean = false,
        minimumConfidence: Double = MoveNetLandmarkMapping.minimumConfidence,
    ): SwingPoseFrame? = fromKeypoints(
        timestampSeconds,
        List(values.size / 3) { PoseKeypoint(values[it * 3 + 1].toDouble(), values[it * 3].toDouble(), values[it * 3 + 2].toDouble()) },
        mirrored, minimumConfidence,
    )
}
