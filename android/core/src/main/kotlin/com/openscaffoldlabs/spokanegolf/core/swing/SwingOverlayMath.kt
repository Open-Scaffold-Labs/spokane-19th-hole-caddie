package com.openscaffoldlabs.spokanegolf.core.swing

import kotlinx.serialization.Serializable
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** One cubic Bezier segment in normalized image coordinates (0..1, origin top-left, y down). */
data class SwingCubicSegment(
    val start: NormalizedPoint,
    val control1: NormalizedPoint,
    val control2: NormalizedPoint,
    val end: NormalizedPoint,
) {
    /** Evaluates the cubic Bezier curve at parameter t in 0..1. */
    fun point(t: Double): NormalizedPoint {
        val u = 1.0 - t
        val u2 = u * u
        val u3 = u2 * u
        val t2 = t * t
        val t3 = t2 * t
        val x = u3 * start.x + 3 * u2 * t * control1.x + 3 * u * t2 * control2.x + t3 * end.x
        val y = u3 * start.y + 3 * u2 * t * control1.y + 3 * u * t2 * control2.y + t3 * end.y
        return NormalizedPoint(x, y)
    }
}

/** A straight line the label layout should keep clear of (a skeleton bone, a hand-path chord, the swing plane). */
data class SwingLineSegment(val start: NormalizedPoint, val end: NormalizedPoint)

/** One key-position marker on the hand path curve. */
data class SwingPathMarker(
    val phase: SwingKeyframePhase,
    val point: NormalizedPoint,
)

/** Hand path split at Top of backswing into backswing (Address -> Top) and downswing (Top -> Finish). */
data class SwingSplitHandPath(
    val backswing: List<NormalizedPoint>,
    val downswing: List<NormalizedPoint>,
    val markers: List<SwingPathMarker>,
)

/**
 * Down-the-line swing plane line built from detected address joints only. Because body pose tracking does not detect
 * the golf ball, the lower end is the hands at address and the line passes through the shoulder center at address.
 */
@Serializable
data class SwingPlaneLine(
    val start: NormalizedPoint,
    val through: NormalizedPoint,
    val end: NormalizedPoint,
    val label: String,
)

/** A normalized axis-aligned rectangle (0..1 on both axes). */
data class SwingNormalizedRect(
    val x: Double,
    val y: Double,
    val width: Double,
    val height: Double,
) {
    val minX: Double get() = x
    val minY: Double get() = y
    val maxX: Double get() = x + width
    val maxY: Double get() = y + height

    fun intersects(other: SwingNormalizedRect, padding: Double = 0.0): Boolean =
        minX - padding < other.maxX && maxX + padding > other.minX &&
            minY - padding < other.maxY && maxY + padding > other.minY

    fun overlapArea(other: SwingNormalizedRect, padding: Double = 0.0): Double {
        val ox = max(0.0, min(maxX + padding, other.maxX) - max(minX - padding, other.minX))
        val oy = max(0.0, min(maxY + padding, other.maxY) - max(minY - padding, other.minY))
        return ox * oy
    }

    fun contains(p: NormalizedPoint, padding: Double = 0.0): Boolean =
        p.x >= minX - padding && p.x <= maxX + padding && p.y >= minY - padding && p.y <= maxY + padding
}

/** A key-position label placed inside the canvas frame without overlapping sibling labels. */
data class SwingPlacedLabel(
    val phase: SwingKeyframePhase,
    val text: String,
    val anchor: NormalizedPoint,
    val rect: SwingNormalizedRect,
)

/** An earlier saved swing's hand path aligned to the current swing at Address for comparison. */
data class SwingComparisonPath(
    val label: String,
    val backswing: List<NormalizedPoint>,
    val downswing: List<NormalizedPoint>,
    val markers: List<SwingPathMarker>,
    val alignmentOffset: NormalizedPoint,
)

/**
 * Pure geometry helpers for Swing Coach overlays: backswing/downswing splitting, bounded Catmull-Rom smoothing,
 * key-position label layout, down-the-line swing plane, synchronized playback interpolation, and comparison alignment.
 */
object SwingOverlayMath {
    const val HANDS_SHOULDERS_PLANE_LABEL = "HANDS-SHOULDERS PLANE"

    fun splitHandPath(handPath: List<NormalizedPoint>, keyframes: SwingKeyframes): SwingSplitHandPath {
        if (handPath.isEmpty()) return SwingSplitHandPath(emptyList(), emptyList(), emptyList())
        val last = handPath.lastIndex
        val topIdx = (keyframes.top - keyframes.address).coerceIn(0, last)
        val impactIdx = (keyframes.impact - keyframes.address).coerceIn(topIdx, last)

        val backswing = handPath.subList(0, topIdx + 1).toList()
        val downswing = handPath.subList(topIdx, last + 1).toList()
        val markers = listOf(
            SwingPathMarker(SwingKeyframePhase.ADDRESS, handPath[0]),
            SwingPathMarker(SwingKeyframePhase.TOP, handPath[topIdx]),
            SwingPathMarker(SwingKeyframePhase.IMPACT, handPath[impactIdx]),
            SwingPathMarker(SwingKeyframePhase.FINISH, handPath[last]),
        )
        return SwingSplitHandPath(backswing, downswing, markers)
    }

    fun smoothCurve(points: List<NormalizedPoint>): List<SwingCubicSegment> {
        val clean = ArrayList<NormalizedPoint>(points.size)
        for (p in points) {
            if (!p.isFinite) continue
            if (clean.isNotEmpty() && distance(clean.last(), p) < 1e-6) continue
            clean.add(p)
        }
        if (clean.size < 2) return emptyList()
        if (clean.size == 2) {
            val a = clean[0]
            val b = clean[1]
            return listOf(SwingCubicSegment(a, lerp(a, b, 1.0 / 3.0), lerp(a, b, 2.0 / 3.0), b))
        }

        val n = clean.size
        val segments = ArrayList<SwingCubicSegment>(n - 1)
        for (i in 0 until n - 1) {
            val p1 = clean[i]
            val p2 = clean[i + 1]
            val p0 = if (i > 0) clean[i - 1] else p1
            val p3 = if (i + 2 < n) clean[i + 2] else p2

            val d1 = distance(p1, p2)
            if (d1 <= 1e-6) continue

            val t1 = if (i == 0) NormalizedPoint(p2.x - p1.x, p2.y - p1.y) else centripetalTangent(p0, p1, p2)
            val t2 = if (i + 2 >= n) NormalizedPoint(p2.x - p1.x, p2.y - p1.y) else centripetalTangent(p1, p2, p3)

            val rawC1 = NormalizedPoint(p1.x + t1.x / 3.0, p1.y + t1.y / 3.0)
            val rawC2 = NormalizedPoint(p2.x - t2.x / 3.0, p2.y - t2.y / 3.0)

            val minX = min(p1.x, p2.x) - 0.12 * d1
            val maxX = max(p1.x, p2.x) + 0.12 * d1
            val minY = min(p1.y, p2.y) - 0.12 * d1
            val maxY = max(p1.y, p2.y) + 0.12 * d1
            val maxHandle = 0.45 * d1

            val c1 = clampHandle(rawC1, p1, maxHandle, minX, maxX, minY, maxY)
            val c2 = clampHandle(rawC2, p2, maxHandle, minX, maxX, minY, maxY)
            segments.add(SwingCubicSegment(p1, c1, c2, p2))
        }
        return segments
    }

    private fun centripetalTangent(prev: NormalizedPoint, curr: NormalizedPoint, next: NormalizedPoint): NormalizedPoint {
        val dt0 = max(1e-4, sqrt(distance(prev, curr)))
        val dt1 = max(1e-4, sqrt(distance(curr, next)))
        val tx = ((curr.x - prev.x) / dt0 - (next.x - prev.x) / (dt0 + dt1) + (next.x - curr.x) / dt1) * dt1
        val ty = ((curr.y - prev.y) / dt0 - (next.y - prev.y) / (dt0 + dt1) + (next.y - curr.y) / dt1) * dt1
        return NormalizedPoint(tx, ty)
    }

    private fun clampHandle(
        handle: NormalizedPoint,
        origin: NormalizedPoint,
        maxRadius: Double,
        minX: Double,
        maxX: Double,
        minY: Double,
        maxY: Double,
    ): NormalizedPoint {
        var hx = handle.x.coerceIn(minX, maxX)
        var hy = handle.y.coerceIn(minY, maxY)
        val dx = hx - origin.x
        val dy = hy - origin.y
        val len = hypot(dx, dy)
        if (len > maxRadius && len > 1e-9) {
            val scale = maxRadius / len
            hx = origin.x + dx * scale
            hy = origin.y + dy * scale
        }
        return NormalizedPoint(hx, hy)
    }

    fun swingPlane(cameraView: SwingCameraView?, addressFrame: SwingPoseFrame?): SwingPlaneLine? {
        if (cameraView != SwingCameraView.DOWN_THE_LINE) return null
        val hands = addressFrame?.hands ?: return null
        val shoulders = addressFrame.shoulderCenter ?: return null
        val dx = shoulders.x - hands.x
        val dy = shoulders.y - hands.y
        if (hypot(dx, dy) < 0.02) return null

        val margin = 0.04
        var maxFactor = 1.75
        if (dx > 1e-6) maxFactor = min(maxFactor, ((1.0 - margin) - hands.x) / dx)
        else if (dx < -1e-6) maxFactor = min(maxFactor, (margin - hands.x) / dx)
        if (dy > 1e-6) maxFactor = min(maxFactor, ((1.0 - margin) - hands.y) / dy)
        else if (dy < -1e-6) maxFactor = min(maxFactor, (margin - hands.y) / dy)
        maxFactor = max(1.0, maxFactor)

        val end = NormalizedPoint(
            x = (hands.x + dx * maxFactor).coerceIn(margin, 1.0 - margin),
            y = (hands.y + dy * maxFactor).coerceIn(margin, 1.0 - margin),
        )
        return SwingPlaneLine(start = hands, through = shoulders, end = end, label = HANDS_SHOULDERS_PLANE_LABEL)
    }

    /** Places small labels for Address, Top, Impact and Finish inside the frame, clear of each other and of the
     * drawn lines in [obstacles] (pose bones, hand-path chords, swing plane). */
    fun layoutMarkerLabels(
        markers: List<SwingPathMarker>,
        labelSizes: Map<SwingKeyframePhase, NormalizedPoint>,
        margin: Double = 0.02,
        obstacles: List<SwingLineSegment> = emptyList(),
    ): List<SwingPlacedLabel> {
        val placed = ArrayList<SwingPlacedLabel>(markers.size)
        val pad = 0.010

        for (marker in markers) {
            val size = labelSizes[marker.phase] ?: NormalizedPoint(0.16, 0.05)
            val w = min(size.x, max(0.04, 1.0 - 2 * margin))
            val h = min(size.y, max(0.02, 1.0 - 2 * margin))
            val p = marker.point

            val candidates = ArrayList<Pair<Double, Double>>()
            for (ring in listOf(0.012, 0.030, 0.052, 0.078, 0.108, 0.140)) {
                val cx = p.x - w / 2
                val cy = p.y - h / 2
                candidates.add(cx to p.y - h - ring)
                candidates.add(cx to p.y + ring)
                candidates.add(p.x + ring to cy)
                candidates.add(p.x - w - ring to cy)
                candidates.add(p.x + ring * 0.8 to p.y - h - ring * 0.8)
                candidates.add(p.x - w - ring * 0.8 to p.y - h - ring * 0.8)
                candidates.add(p.x + ring * 0.8 to p.y + ring * 0.8)
                candidates.add(p.x - w - ring * 0.8 to p.y + ring * 0.8)
            }

            var bestRect = clampedRect(p.x + 0.012, p.y - h - 0.012, w, h, margin)
            var bestScore = Double.POSITIVE_INFINITY

            for ((cx, cy) in candidates) {
                val rect = clampedRect(cx, cy, w, h, margin)
                var score = 0.0
                for (other in placed) {
                    if (rect.intersects(other.rect, pad)) score += 2000.0 + rect.overlapArea(other.rect, pad) * 1000.0
                }
                score += obstacleHits(rect, obstacles, 0.008) * 60.0
                for (m in markers) {
                    if (rect.contains(m.point, 0.016)) score += if (m.phase == marker.phase) 40.0 else 30.0
                }
                val center = NormalizedPoint(rect.x + rect.width / 2, rect.y + rect.height / 2)
                score += distance(center, p) * 3.0
                score += (kotlin.math.abs(rect.x - cx) + kotlin.math.abs(rect.y - cy)) * 4.0
                if (score < bestScore) {
                    bestScore = score
                    bestRect = rect
                }
            }
            placed.add(SwingPlacedLabel(marker.phase, marker.phase.title, p, bestRect))
        }

        repeat(12) {
            var moved = false
            for (i in placed.indices) {
                for (j in i + 1 until placed.size) {
                    val a = placed[i].rect
                    val b = placed[j].rect
                    if (!a.intersects(b, pad)) continue
                    val overlapY = min(a.maxY + pad, b.maxY) - max(a.minY - pad, b.minY)
                    val overlapX = min(a.maxX + pad, b.maxX) - max(a.minX - pad, b.minX)
                    val ra: SwingNormalizedRect
                    val rb: SwingNormalizedRect
                    if (overlapY <= overlapX) {
                        val shift = (overlapY / 2.0) + 0.003
                        if (a.minY <= b.minY) {
                            ra = clampedRect(a.x, a.y - shift, a.width, a.height, margin)
                            rb = clampedRect(b.x, b.y + shift, b.width, b.height, margin)
                        } else {
                            ra = clampedRect(a.x, a.y + shift, a.width, a.height, margin)
                            rb = clampedRect(b.x, b.y - shift, b.width, b.height, margin)
                        }
                    } else {
                        val shift = (overlapX / 2.0) + 0.003
                        if (a.minX <= b.minX) {
                            ra = clampedRect(a.x - shift, a.y, a.width, a.height, margin)
                            rb = clampedRect(b.x + shift, b.y, b.width, b.height, margin)
                        } else {
                            ra = clampedRect(a.x + shift, a.y, a.width, a.height, margin)
                            rb = clampedRect(b.x - shift, b.y, b.width, b.height, margin)
                        }
                    }
                    placed[i] = placed[i].copy(rect = ra)
                    placed[j] = placed[j].copy(rect = rb)
                    moved = true
                }
            }
            if (!moved) return@repeat
        }
        return placed
    }

    internal fun obstacleHits(rect: SwingNormalizedRect, obstacles: List<SwingLineSegment>, padding: Double): Double {
        if (obstacles.isEmpty()) return 0.0
        var hits = 0.0
        for (seg in obstacles) {
            val len = distance(seg.start, seg.end)
            val steps = max(1, kotlin.math.ceil(len / 0.006).toInt())
            for (s in 0..steps) {
                val t = s.toDouble() / steps
                val q = NormalizedPoint(
                    seg.start.x + (seg.end.x - seg.start.x) * t,
                    seg.start.y + (seg.end.y - seg.start.y) * t,
                )
                if (rect.contains(q, padding)) hits += 1
            }
        }
        return hits
    }

    /** Lines the key-position labels should avoid: pose bones of [frame], hand-path chords, comparison chords and the plane. */
    fun labelObstacles(
        frame: SwingPoseFrame?,
        split: SwingSplitHandPath?,
        comparison: SwingComparisonPath? = null,
        plane: SwingPlaneLine? = null,
    ): List<SwingLineSegment> {
        val out = ArrayList<SwingLineSegment>()
        if (frame != null) {
            for ((a, b) in SwingJoint.skeletonBones) {
                val pa = frame[a] ?: continue
                val pb = frame[b] ?: continue
                out.add(SwingLineSegment(pa, pb))
            }
            val nose = frame.head
            val shoulders = frame.shoulderCenter
            if (nose != null && shoulders != null) out.add(SwingLineSegment(shoulders, nose))
        }
        fun chords(pts: List<NormalizedPoint>) {
            for (i in 0 until pts.size - 1) out.add(SwingLineSegment(pts[i], pts[i + 1]))
        }
        if (split != null) {
            chords(split.backswing)
            chords(split.downswing)
        }
        if (comparison != null) {
            chords(comparison.backswing)
            chords(comparison.downswing)
        }
        if (plane != null) out.add(SwingLineSegment(plane.start, plane.end))
        return out
    }

    private fun clampedRect(x: Double, y: Double, w: Double, h: Double, margin: Double): SwingNormalizedRect {
        val cx = x.coerceIn(margin, max(margin, 1.0 - margin - w))
        val cy = y.coerceIn(margin, max(margin, 1.0 - margin - h))
        return SwingNormalizedRect(cx, cy, w, h)
    }

    fun poseFrame(capture: SwingCapture, timestamp: Double): SwingPoseFrame? {
        val frames = capture.frames
        if (frames.isEmpty()) return null
        if (timestamp <= frames.first().timestamp) return frames.first()
        if (timestamp >= frames.last().timestamp) return frames.last()

        var lo = 0
        var hi = frames.lastIndex
        while (lo + 1 < hi) {
            val mid = (lo + hi) / 2
            if (frames[mid].timestamp <= timestamp) lo = mid else hi = mid
        }
        val a = frames[lo]
        val b = frames[hi]
        val span = b.timestamp - a.timestamp
        if (span <= 1e-6) return a
        val t = ((timestamp - a.timestamp) / span).coerceIn(0.0, 1.0)

        val joints = LinkedHashMap<SwingJoint, NormalizedPoint>()
        for (joint in SwingJoint.entries) {
            val pa = a[joint]
            val pb = b[joint]
            when {
                pa != null && pb != null -> joints[joint] = lerp(pa, pb, t)
                pa != null && t < 0.5 -> joints[joint] = pa
                pb != null && t >= 0.5 -> joints[joint] = pb
            }
        }
        return SwingPoseFrame(timestamp, joints)
    }

    fun handPathUpTo(
        handPath: List<NormalizedPoint>,
        keyframes: SwingKeyframes,
        frames: List<SwingPoseFrame>,
        timestamp: Double,
    ): SwingSplitHandPath {
        val full = splitHandPath(handPath, keyframes)
        if (handPath.isEmpty() || keyframes.address !in frames.indices || keyframes.finish !in frames.indices) return full
        val addressTime = frames[keyframes.address].timestamp
        val finishTime = frames[keyframes.finish].timestamp
        if (timestamp < addressTime) return SwingSplitHandPath(emptyList(), emptyList(), emptyList())
        if (timestamp >= finishTime) return full

        val count = min(handPath.size, keyframes.finish - keyframes.address + 1)
        var relIndex = 0
        var frac = 0.0
        for (offset in 0 until count - 1) {
            val t0 = frames[keyframes.address + offset].timestamp
            val t1 = frames[keyframes.address + offset + 1].timestamp
            if (timestamp <= t1) {
                relIndex = offset
                val span = t1 - t0
                frac = if (span > 1e-6) ((timestamp - t0) / span).coerceIn(0.0, 1.0) else 0.0
                break
            }
            relIndex = offset + 1
            frac = 0.0
        }

        val currentPoint = if (relIndex + 1 < count && frac > 1e-6) {
            lerp(handPath[relIndex], handPath[relIndex + 1], frac)
        } else {
            handPath[min(relIndex, count - 1)]
        }

        val topIdx = (keyframes.top - keyframes.address).coerceIn(0, count - 1)
        val backswing: List<NormalizedPoint>
        val downswing: List<NormalizedPoint>
        if (relIndex < topIdx) {
            val pts = ArrayList(handPath.subList(0, relIndex + 1))
            if (frac > 1e-6) pts.add(currentPoint)
            backswing = pts
            downswing = emptyList()
        } else {
            backswing = handPath.subList(0, topIdx + 1).toList()
            val pts = ArrayList(handPath.subList(topIdx, min(relIndex, count - 1) + 1))
            if (frac > 1e-6 && relIndex < count - 1) pts.add(currentPoint)
            downswing = pts
        }

        val visibleMarkers = full.markers.filter { marker ->
            val idx = keyframes.index(marker.phase)
            idx in frames.indices && frames[idx].timestamp <= timestamp + 1e-6
        }
        return SwingSplitHandPath(backswing, downswing, visibleMarkers)
    }

    fun alignedComparison(
        current: SwingSplitHandPath,
        reference: SwingSplitHandPath,
        label: String,
    ): SwingComparisonPath? {
        val currentAddress = current.backswing.firstOrNull() ?: return null
        val refAddress = reference.backswing.firstOrNull() ?: return null
        if (reference.backswing.size + reference.downswing.size < 2) return null
        val offset = NormalizedPoint(currentAddress.x - refAddress.x, currentAddress.y - refAddress.y)
        val translate: (NormalizedPoint) -> NormalizedPoint = { p -> NormalizedPoint(p.x + offset.x, p.y + offset.y) }
        return SwingComparisonPath(
            label = label,
            backswing = reference.backswing.map(translate),
            downswing = reference.downswing.map(translate),
            markers = reference.markers.map { SwingPathMarker(it.phase, translate(it.point)) },
            alignmentOffset = offset,
        )
    }

    private fun distance(a: NormalizedPoint, b: NormalizedPoint): Double = hypot(b.x - a.x, b.y - a.y)
    private fun lerp(a: NormalizedPoint, b: NormalizedPoint, t: Double): NormalizedPoint =
        NormalizedPoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
}
