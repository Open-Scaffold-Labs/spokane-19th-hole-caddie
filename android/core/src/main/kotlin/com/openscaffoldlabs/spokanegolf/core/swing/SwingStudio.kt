package com.openscaffoldlabs.spokanegolf.core.swing

import kotlinx.serialization.Serializable
import kotlin.math.*

/** Positive angles are clockwise in upright pixels. Missing evidence stays null. No images are persisted. */
@Serializable
data class StudioScene(val roll: Double?, val unstable: Boolean, val samples: Int) {
    companion object {
        fun from(votes: List<Double>): StudioScene {
            val valid = votes.filter { it.isFinite() && abs(it) <= 14 }.sorted()
            val middle = valid.getOrNull(valid.size / 2) ?: 0.0
            val agreeing = valid.filter { abs(it - middle) <= 2 }
            val unstable = valid.size >= 2 && valid.last() - valid.first() > 4
            val roll = if (!unstable && agreeing.size >= 3 && agreeing.size * 4 >= valid.size * 3) agreeing.average() else null
            return StudioScene(roll, unstable, valid.size)
        }

        /** Long parallel edges on opposite sides. A single slope or the player's stance cannot level the frame. */
        fun vote(luma: IntArray, w: Int, h: Int): Double? {
            if (w !in 48..256 || h !in 48..256 || luma.size != w * h) return null
            fun best(range: IntRange): Int? {
                val peaks = (-14..14).map { degree ->
                    val slope = tan(degree * PI / 180)
                    var peak = 0
                    for (x in range) {
                        var sum = 0
                        for (y in h/8 until h - h/8) {
                            val u = x - ((y - h/2) * slope).roundToInt()
                            if (u > 0 && u + 1 < w) {
                                val d = luma[y*w + u + 1] - luma[y*w + u - 1]
                                sum += d.coerceIn(-70, 70)
                            }
                        }
                        peak = max(peak, abs(sum))
                    }
                    peak
                }
                val high = peaks.maxOrNull() ?: return null
                val index = peaks.indexOf(high)
                if (high < 19*h || peaks.indices.any { abs(it - index) >= 4 && peaks[it] * 5 >= high * 4 }) return null
                return index - 14
            }
            val left = best(2 until w/3) ?: return null
            val right = best((w - w/3) until (w - 2)) ?: return null
            return if (abs(left - right) <= 2) (left + right) / 2.0 else null
        }
    }
}

enum class StudioPanel(val title: String) { COACH("Coach"), DETAILS("Details"), COMPARE("Compare") }

/** The impact marker follows the hands near their low point. No ball contact is assumed. */
class SwingStudy(
    capture: SwingCapture, report: SwingAnalysisReport,
    manual: SwingCameraView? = null, leftHanded: Boolean = false,
) {
    val roll = capture.studioScene?.roll?.takeIf { it.isFinite() && abs(it) <= 14 }
    val frames = capture.frames.size
    val viewRatio: Double?
    val view: SwingCameraView?
    val stable: Boolean
    val complete: Boolean
    val trunkDegrees: Double?
    val elbowDegrees: Double?
    val handRise: Double?
    val backswing: Double?
    val downswing: Double?
    private val aspect = capture.aspectRatio
    private val torso: Double?
    val projectedReference: Double?
    val canCompare: Boolean
    val rhythm: Double? get() {
        val up = backswing ?: return null
        val down = downswing ?: return null
        return if (up > 0 && down > 0) up / down else null
    }
    val viewLabel get() = view?.title ?: "Angled or uncertain"

    companion object {
        fun level(p: NormalizedPoint, aspect: Double, roll: Double): NormalizedPoint {
            val x = (p.x - 0.5) * aspect
            val y = p.y - 0.5
            val a = roll * PI / 180
            return NormalizedPoint(x * cos(a) + y * sin(a), y * cos(a) - x * sin(a))
        }
    }

    init {
        val f = capture.frames
        val k = report.keyframes
        fun point(p: NormalizedPoint?) = p?.let { level(it, capture.aspectRatio, roll ?: 0.0) }
        val ratios = (-2..2).mapNotNull { offset ->
            val i = k.address + offset
            val item = f.getOrNull(i)?.takeIf { i < k.top } ?: return@mapNotNull null
            val l = point(item.leftShoulder) ?: return@mapNotNull null
            val r = point(item.rightShoulder) ?: return@mapNotNull null
            val c = point(item.shoulderCenter) ?: return@mapNotNull null
            val h = point(item.hipCenter) ?: return@mapNotNull null
            val span = hypot(c.x-h.x, c.y-h.y)
            if (span > 0.04) abs(l.x-r.x) / (0.8 * span) else null
        }.sorted()
        val ratio = if (ratios.size >= 2 && ratios.last() - ratios.first() < 0.23) ratios[ratios.size/2] else null
        viewRatio = ratio
        val inferred = when {
            ratio == null -> null
            ratio <= 0.38 -> SwingCameraView.DOWN_THE_LINE
            ratio in 0.8..1.8 -> SwingCameraView.FACE_ON
            else -> null
        }
        view = manual ?: inferred
        val start = f.getOrNull(k.address)
        val top = f.getOrNull(k.top)
        val low = f.getOrNull(k.impact)
        val relevant = f.indices.filter { it in k.address..k.impact }
        val times = relevant.map { f[it].timestamp }
        val steps = times.zipWithNext { a, b -> b - a }.sorted()
        val contiguous = steps.isNotEmpty() && steps.first() > 0 &&
            steps.last() <= min(0.24, 3.5 * steps[steps.size/2])
        complete = k.address < k.top && k.top < k.impact && k.impact < k.finish && k.finish in f.indices &&
            k.impact - k.top >= 3 && relevant.size >= 8 && contiguous &&
            relevant.count { f[it].hands != null } * 5 >= relevant.size * 4 &&
            start?.hands != null && top?.hands != null && low?.hands != null
        fun shift(a: NormalizedPoint?, b: NormalizedPoint?): Double? {
            val p = point(a) ?: return null
            val q = point(b) ?: return null
            return hypot(p.x-q.x, p.y-q.y)
        }
        val shifts = listOfNotNull(shift(start?.leftAnkle, low?.leftAnkle), shift(start?.rightAnkle, low?.rightAnkle))
        stable = (shifts.minOrNull() ?: 1.0) <= 0.045 && capture.studioScene?.unstable != true
        backswing = if (complete) times[k.top - k.address] - times.first() else null
        downswing = if (complete) times.last() - times[k.top - k.address] else null
        val c = point(start?.shoulderCenter)
        val h = point(start?.hipCenter)
        torso = if (c != null && h != null) hypot(c.x-h.x, c.y-h.y) else null
        val a = point(start?.hands)
        val t = point(top?.hands)
        handRise = if (complete && stable && c != null && h != null && a != null && t != null &&
            hypot(c.x-h.x, c.y-h.y) > 0.04) (a.y-t.y) / hypot(c.x-h.x, c.y-h.y) else null

        val usable = complete && stable && view != null && inferred == view
        canCompare = usable
        fun elbow(stretch: Double): Double? {
            val p = point(if (leftHanded) top?.rightShoulder else top?.leftShoulder) ?: return null
            val q = point(if (leftHanded) top?.rightElbow else top?.leftElbow) ?: return null
            val r = point(if (leftHanded) top?.rightWrist else top?.leftWrist) ?: return null
            val ax = (p.x-q.x)*stretch
            val ay = p.y-q.y
            val bx = (r.x-q.x)*stretch
            val by = r.y-q.y
            val size = hypot(ax,ay) * hypot(bx,by)
            if (size <= 0.001) return null
            return acos(((ax*bx + ay*by)/size).coerceIn(-1.0, 1.0)) * 180 / PI
        }
        fun trunk(stretch: Double): Double? {
            if (c == null || h == null || h.y-c.y <= 0.04) return null
            return atan2(abs(c.x-h.x)*stretch, h.y-c.y) * 180 / PI
        }
        elbowDegrees = if (usable && view == SwingCameraView.FACE_ON) elbow(1.0) else null
        trunkDegrees = if (usable && view == SwingCameraView.DOWN_THE_LINE) trunk(1.0) else null
        // Tests only. The athlete's body is not a rigid plane. Do not ship this candidate as a measured angle.
        val scale = ratio?.let { if (view == SwingCameraView.FACE_ON) it else sqrt(max(0.0, 1 - it*it)) } ?: 0.0
        projectedReference = if (usable && scale in 0.94..1.0) {
            if (view == SwingCameraView.FACE_ON) elbow(1/scale) else trunk(1/scale)
        } else null
    }

    data class Focus(val title: String, val evidence: String, val drill: String)

    val focus: Focus get() = when {
        !complete -> Focus("Check the transition", "A gap in the tracking makes the motion hard to measure.",
            "Step through the clip. Select a tighter range around one swing and check that the hands stay visible.")
        !canCompare -> Focus("Rehearse the change of direction",
            "The angle or movement of the camera makes sideways motion difficult to judge.",
            "Play the top and return slowly. Make three easy swings with the same change of direction. Compare the timing of the two parts on video.")
        elbowDegrees != null && elbowDegrees < 145 -> Focus("Check your lead arm at the top",
            "The lead elbow appears bent in this view. A bend can be intentional.",
            "Pause at the top of three easy rehearsals. Keep the grip comfortable. Compare the shape on your best contact with this frame.")
        handRise != null && handRise < 0.6 -> Focus("Keep a repeatable backswing",
            "The hands travel through a short vertical range on screen.",
            "Pick a landing spot. Hit three shots with the same club and compare the height of your hands at the top on the closest two.")
        else -> Focus("Repeat the transition", "The hands are visible from setup through the top and back near the ball.",
            "Rehearse once in slow motion. Hit three shots with the same club. Compare your hand path at the top on the two best strikes.")
    }

    /** Adjust a visual comparison for framing, roll and small changes of projected address width.
     *  The trace is anchored at the hands. No fault or physical estimate uses this approximation. */
    fun register(path: SwingComparisonPath, other: SwingStudy): SwingComparisonPath? {
        if (!allowsOverlay(other)) return null
        val origin = path.backswing.firstOrNull() ?: return null
        val size = torso ?: return null
        val priorSize = other.torso ?: return null
        if (min(size, priorSize) <= 0.04) return null
        val a = viewRatio ?: return null
        val b = other.viewRatio ?: return null
        val zoom = size / priorSize
        val factor = if (view == SwingCameraView.FACE_ON) a/b else sqrt((1 - a*a)/(1 - b*b))
        if (zoom !in 0.5..2.0 || factor !in 0.92..1.08) return null
        val tilt = (other.roll ?: 0.0) * PI/180
        val current = (roll ?: 0.0) * PI/180
        fun map(p: NormalizedPoint): NormalizedPoint {
            val x = (p.x-origin.x) * other.aspect
            val y = p.y-origin.y
            val u = (x*cos(tilt) + y*sin(tilt)) * factor * zoom
            val v = (y*cos(tilt) - x*sin(tilt)) * zoom
            return NormalizedPoint(origin.x + (u*cos(current) - v*sin(current))/aspect,
                origin.y + u*sin(current) + v*cos(current))
        }
        return path.copy(backswing = path.backswing.map(::map), downswing = path.downswing.map(::map),
            markers = path.markers.map { SwingPathMarker(it.phase, map(it.point)) })
    }

    fun allowsOverlay(other: SwingStudy): Boolean {
        val a = viewRatio ?: return false
        val b = other.viewRatio ?: return false
        if (!canCompare || !other.canCompare || view != other.view || abs(a-b) > 0.10 ||
            (roll == null) != (other.roll == null)) return false
        return (a <= 0.38 && b <= 0.38 && view == SwingCameraView.DOWN_THE_LINE) ||
            (a >= 0.8 && b >= 0.8 && view == SwingCameraView.FACE_ON)
    }
}
