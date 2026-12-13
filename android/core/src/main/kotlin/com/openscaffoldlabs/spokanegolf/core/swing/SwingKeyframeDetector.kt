package com.openscaffoldlabs.spokanegolf.core.swing

import kotlin.math.max
import kotlin.math.sqrt

/**
 * Finds Address, Top, Impact and Finish from the hand track. Deterministic: the same frames always give the same
 * indices.
 *
 * Method (image y grows downward, so "higher hands" means smaller y):
 * 1. Hands are the wrist midpoint (or the single tracked wrist). Frames with no wrist are filled by linear
 *    interpolation between tracked neighbors. Address, top and finish use a 3-frame moving average of that track;
 *    impact uses the unsmoothed track.
 * 2. The movement threshold is 6% of the in-plane torso length at the start of the clip (or 0.013 of frame height
 *    when the torso is not tracked), so it scales with how big the golfer is in the frame.
 * 3. Address is the last frame before the hands first move more than the threshold from where they started, walked
 *    back to the last frame still within a quarter of that threshold (so a slow takeaway counts as backswing).
 * 4. Top is the highest hand point reached before the hands drop back at least 60% of the way to address height.
 * 5. Impact is the downswing frame where the hands come closest to their address position, searched until the
 *    hands climb back above halfway on the follow-through.
 * 6. Finish is the first frame after impact where the hands reach their highest follow-through point.
 */
object SwingKeyframeDetector {
    const val minimumFrames = 8
    internal const val movementFractionOfTorso = 0.06
    internal const val fallbackMovementThreshold = 0.013

    /** Hands within this share of the movement threshold of their start are still at address. */
    internal const val stillFraction = 0.25

    @Throws(SwingAnalysisError::class)
    fun detect(frames: List<SwingPoseFrame>, aspectRatio: Double = 1.0): SwingKeyframes {
        val track = handTrack(frames, aspectRatio)
        return detect(track, frames, aspectRatio)
    }

    /** Interpolated (unsmoothed) hand positions in height units (x multiplied by the aspect ratio), one per frame. */
    internal fun handTrack(frames: List<SwingPoseFrame>, aspectRatio: Double): List<NormalizedPoint> {
        if (frames.size < minimumFrames) throw SwingAnalysisError.NotEnoughFrames(frames.size)
        val raw: List<NormalizedPoint?> = frames.map { frame ->
            frame.hands?.let { NormalizedPoint(it.x * aspectRatio, it.y) }
        }
        if (raw.count { it != null } < minimumFrames) throw SwingAnalysisError.HandsNotTracked
        return interpolate(raw)
    }

    /**
     * [rawTrack] is the interpolated, unsmoothed hand track. Smoothing steadies the address and top searches; impact
     * is picked on the raw track because the hands move fastest there and a moving average drags it a frame late.
     */
    internal fun detect(rawTrack: List<NormalizedPoint>, frames: List<SwingPoseFrame>, aspectRatio: Double): SwingKeyframes {
        val track = smooth(rawTrack)
        val n = track.size
        val threshold = movementThreshold(frames, aspectRatio)
        val start = track[0]

        val takeaway = track.indices.firstOrNull { distance(track[it], start) > threshold }
            ?: throw SwingAnalysisError.KeyframesNotFound
        // Walk back from the takeaway to the last frame that was still within a quarter of the threshold of the start,
        // so slow first inches of the takeaway count as backswing time.
        var address = max(0, takeaway - 1)
        while (address > 0 && distance(track[address], start) > threshold * stillFraction) address -= 1
        val addressHands = track[address]

        // Top: running highest point, confirmed once the hands fall back 60% of the way to address height.
        var candidate = takeaway
        var topOrNull: Int? = null
        for (i in takeaway until n) {
            if (track[i].y < track[candidate].y) candidate = i
            val rise = addressHands.y - track[candidate].y
            if (rise > threshold && track[i].y >= track[candidate].y + 0.6 * rise) {
                topOrNull = candidate
                break
            }
        }
        val top = topOrNull
        if (top == null || top <= address) throw SwingAnalysisError.KeyframesNotFound
        val topY = track[top].y
        val rise = addressHands.y - topY

        // Impact: closest return to the address hand position on the way down.
        var reachedLow = false
        var searchEnd = n
        for (k in (top + 1) until n) {
            if (track[k].y >= topY + 0.6 * rise) reachedLow = true
            if (reachedLow && track[k].y < addressHands.y - 0.5 * rise) {
                searchEnd = k
                break
            }
        }
        if (!reachedLow || top + 1 >= searchEnd) throw SwingAnalysisError.KeyframesNotFound
        val rawAddressHands = rawTrack[address]
        var impact = top + 1
        for (k in (top + 1) until searchEnd) {
            if (distance(rawTrack[k], rawAddressHands) < distance(rawTrack[impact], rawAddressHands)) impact = k
        }
        if (impact + 1 >= n) throw SwingAnalysisError.KeyframesNotFound

        // Finish: first frame at the highest follow-through point.
        val after = (impact + 1) until n
        val highestY = after.minOfOrNull { track[it].y } ?: throw SwingAnalysisError.KeyframesNotFound
        val tolerance = threshold * 0.15
        val finish = after.firstOrNull { track[it].y <= highestY + tolerance }
            ?: throw SwingAnalysisError.KeyframesNotFound
        // The hands must actually come back up after impact.
        if (addressHands.y - highestY <= threshold) throw SwingAnalysisError.KeyframesNotFound

        val keyframes = SwingKeyframes(address, top, impact, finish)
        if (!keyframes.isStrictlyOrdered) throw SwingAnalysisError.KeyframesNotFound
        return keyframes
    }

    internal fun movementThreshold(frames: List<SwingPoseFrame>, aspectRatio: Double): Double {
        for (frame in frames.take(5)) {
            val torso = torsoLength(frame, aspectRatio)
            if (torso != null && torso > 0) return torso * movementFractionOfTorso
        }
        return fallbackMovementThreshold
    }

    internal fun torsoLength(frame: SwingPoseFrame, aspectRatio: Double): Double? {
        val s = frame.shoulderCenter ?: return null
        val h = frame.hipCenter ?: return null
        val dx = (s.x - h.x) * aspectRatio
        val dy = s.y - h.y
        return sqrt(dx * dx + dy * dy)
    }

    internal fun distance(a: NormalizedPoint, b: NormalizedPoint): Double {
        val dx = a.x - b.x
        val dy = a.y - b.y
        return sqrt(dx * dx + dy * dy)
    }

    internal fun interpolate(raw: List<NormalizedPoint?>): List<NormalizedPoint> {
        val known = raw.indices.filter { raw[it] != null }
        val first = known.firstOrNull() ?: return emptyList()
        val last = known.last()
        return raw.indices.map { i ->
            raw[i]?.let { return@map it }
            if (i < first) return@map raw[first]!!
            if (i > last) return@map raw[last]!!
            val lo = known.last { it < i }
            val hi = known.first { it > i }
            val t = (i - lo).toDouble() / (hi - lo).toDouble()
            val a = raw[lo]!!
            val b = raw[hi]!!
            NormalizedPoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
        }
    }

    internal fun smooth(points: List<NormalizedPoint>): List<NormalizedPoint> {
        if (points.size <= 2) return points
        return points.indices.map { i ->
            val lo = max(0, i - 1)
            val hi = minOf(points.size - 1, i + 1)
            val slice = points.subList(lo, hi + 1)
            val count = slice.size.toDouble()
            NormalizedPoint(slice.sumOf { it.x } / count, slice.sumOf { it.y } / count)
        }
    }
}
