package com.openscaffoldlabs.spokanegolf.core.swing

import kotlin.math.abs

/**
 * Pose trackers sometimes hand back the left and right joints of a pair the wrong way round for a frame or two
 * (a face-on turn at 40 degrees then reads as 140). A real turn changes the on-screen width of a shoulder or hip line
 * a little each frame and passes through zero width when the line crosses; a swap jumps from a wide positive width to
 * a wide negative one in a single frame. This guard finds those jumps and puts the pair back in order.
 */
object SwingJointSwapGuard {
    /**
     * A jump counts as a swap only when both widths are at least this share of the widest the pair is seen in the
     * clip. A real jump would need more than a 50 degree turn in one frame, which no golf swing does at video frame
     * rates.
     */
    const val minimumShareOfWidest = 0.4

    class Result(
        val frames: List<SwingPoseFrame>,
        /** Pair-frames that were swapped back, counting a shoulder pair and a hip pair separately. */
        val correctedPairFrames: Int,
    ) {
        val note: String?
            get() = if (correctedPairFrames == 0) null
            else "Left and right body points looked swapped in $correctedPairFrames ${if (correctedPairFrames == 1) "frame" else "frames"}, so they were put back in order."
    }

    private val pairs = listOf(
        SwingJoint.LEFT_SHOULDER to SwingJoint.RIGHT_SHOULDER,
        SwingJoint.LEFT_HIP to SwingJoint.RIGHT_HIP,
    )

    fun corrected(frames: List<SwingPoseFrame>, aspectRatio: Double): Result {
        val joints = frames.map { it.joints.toMutableMap() }
        var corrections = 0
        for ((left, right) in pairs) {
            val widths: List<Double?> = frames.map { frame ->
                val l = frame.joints[left]
                val r = frame.joints[right]
                if (l == null || r == null) null else (l.x - r.x) * aspectRatio
            }
            val widest = widths.filterNotNull().maxOfOrNull { abs(it) } ?: 0.0
            if (widest <= 0) continue
            val floor = widest * minimumShareOfWidest
            var flipped = false
            var previous: Double? = null
            for ((index, raw) in widths.withIndex()) {
                if (raw == null) continue
                var value = if (flipped) -raw else raw
                val prev = previous
                if (prev != null && (value > 0) != (prev > 0) && abs(value) >= floor && abs(prev) >= floor) {
                    flipped = !flipped
                    value = -value
                }
                previous = value
                if (flipped) {
                    val l = joints[index][left]
                    val r = joints[index][right]
                    if (l != null && r != null) {
                        joints[index][left] = r
                        joints[index][right] = l
                        corrections += 1
                    }
                }
            }
        }
        val fixed = frames.zip(joints).map { (frame, j) -> SwingPoseFrame(frame.timestamp, j) }
        return Result(fixed, corrections)
    }
}
