package com.openscaffoldlabs.spokanegolf.core.survey

import com.openscaffoldlabs.spokanegolf.core.api.SurveyPoint
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.sin
import kotlin.math.sqrt

// Map math for course surveys, the same as the iPhone's SurveyProjection.swift and SurveyHoleFrame.swift: a local
// equirectangular projection (good for a few hundred yards) rotated so the tee-to-green line points straight up (+y),
// the framing of the whole hole, yardage arcs, and the map camera that shows that frame. Pure Kotlin, no Android types.

/** A point in the projected plane, metres from the reference point. +x is rotated east, +y is up the hole. */
data class SurveyXY(val x: Double, val y: Double) {
    fun distanceTo(other: SurveyXY): Double {
        val dx = x - other.x
        val dy = y - other.y
        return sqrt(dx * dx + dy * dy)
    }
}

/** Equirectangular projection about [reference], then a rotation about that same point. */
data class SurveyProjection(val reference: SurveyPoint, val rotationRadians: Double) {
    fun project(point: SurveyPoint): SurveyXY {
        val latitudeScale = cos(reference.latitude * PI / 180)
        val rawX = (point.longitude - reference.longitude) * PI / 180 * EARTH_RADIUS_METERS * latitudeScale
        val rawY = (point.latitude - reference.latitude) * PI / 180 * EARTH_RADIUS_METERS
        val c = cos(rotationRadians)
        val s = sin(rotationRadians)
        return SurveyXY(rawX * c - rawY * s, rawX * s + rawY * c)
    }

    /** The inverse of [project], exact to the same flat-earth approximation (far below a pixel over a golf hole). */
    fun unproject(xy: SurveyXY): SurveyPoint {
        val c = cos(rotationRadians)
        val s = sin(rotationRadians)
        val rawX = xy.x * c + xy.y * s
        val rawY = -xy.x * s + xy.y * c
        val latitudeScale = cos(reference.latitude * PI / 180)
        return SurveyPoint(
            latitude = reference.latitude + rawY / EARTH_RADIUS_METERS * 180 / PI,
            longitude = reference.longitude + rawX / (EARTH_RADIUS_METERS * latitudeScale) * 180 / PI,
        )
    }

    companion object {
        const val EARTH_RADIUS_METERS = 6_371_000.0
        const val METERS_PER_YARD = 0.9144

        /** Rotation that puts the green straight ahead of the tee: theta = pi/2 - atan2(dy, dx) maps tee to green onto +y. */
        fun teeToGreen(tee: SurveyPoint, green: SurveyPoint): SurveyProjection {
            val delta = SurveyProjection(tee, 0.0).project(green)
            return SurveyProjection(tee, PI / 2 - atan2(delta.y, delta.x))
        }
    }
}

/**
 * How the hole plays and what ground to show: [headingDegrees] is the tee-to-green compass bearing (clockwise from
 * north), which is the map bearing that makes the hole play up the screen; [center], [lengthMeters] (along the line) and
 * [widthMeters] (across it) are the framed ground, padding included.
 */
data class SurveyHoleFrame(
    val headingDegrees: Double,
    val center: SurveyPoint,
    val lengthMeters: Double,
    val widthMeters: Double,
    val projection: SurveyProjection,
) {
    /**
     * A yardage arc [yards] from [center] (the green), spanning [halfAngleDegrees] either side of the line back toward
     * the tee. Empty when the tee is closer than the arc.
     */
    fun arc(yards: Int, center: SurveyPoint, tee: SurveyPoint, halfAngleDegrees: Double = 32.0, steps: Int = 24): List<SurveyPoint> {
        val radius = yards * SurveyProjection.METERS_PER_YARD
        val c = projection.project(center)
        val t = projection.project(tee)
        if (c.distanceTo(t) <= radius + 5) return emptyList()
        val base = atan2(t.y - c.y, t.x - c.x)
        val half = halfAngleDegrees * PI / 180
        return (0..steps).map { step ->
            val angle = base - half + 2 * half * step / steps
            projection.unproject(SurveyXY(c.x + radius * cos(angle), c.y + radius * sin(angle)))
        }
    }

    companion object {
        /**
         * Frames the hole from the tee to the back of the green, widened to take in every shape passed, with
         * [paddingMeters] on every side. includeTee = false frames only the green end (and the shapes) but keeps the
         * hole's heading.
         */
        fun make(
            tee: SurveyPoint,
            green: SurveyPoint,
            shapes: List<List<SurveyPoint>>,
            includeTee: Boolean = true,
            paddingMeters: Double = 25.0,
        ): SurveyHoleFrame {
            val projection = SurveyProjection.teeToGreen(tee, green)
            val points = (if (includeTee) listOf(projection.project(tee), projection.project(green)) else listOf(projection.project(green))) +
                shapes.flatMap { ring -> ring.map(projection::project) }
            val minX = points.minOf { it.x } - paddingMeters
            val maxX = points.maxOf { it.x } + paddingMeters
            val minY = points.minOf { it.y } - paddingMeters
            val maxY = points.maxOf { it.y } + paddingMeters
            val center = projection.unproject(SurveyXY((minX + maxX) / 2, (minY + maxY) / 2))
            return SurveyHoleFrame(normalizedDegrees(projection.rotationRadians * 180 / PI), center, maxY - minY, maxX - minX, projection)
        }

        /** The point [meters] along a polyline from its first point (the tee), clamped to the line's ends. */
        fun pointAlong(line: List<SurveyPoint>, meters: Double): SurveyPoint? {
            val first = line.firstOrNull() ?: return null
            if (line.size == 1) return first
            val local = SurveyProjection(first, 0.0)
            var walked = 0.0
            for (index in 1 until line.size) {
                val a = local.project(line[index - 1])
                val c = local.project(line[index])
                val segment = a.distanceTo(c)
                if (walked + segment >= meters && segment > 0) {
                    val t = maxOf(0.0, (meters - walked) / segment)
                    return local.unproject(SurveyXY(a.x + (c.x - a.x) * t, a.y + (c.y - a.y) * t))
                }
                walked += segment
            }
            return line.last()
        }

        fun normalizedDegrees(degrees: Double): Double {
            val d = degrees % 360
            return if (d < 0) d + 360 else d
        }
    }
}

/** Where a map camera goes to show a frame: centre, zoom level and bearing (degrees clockwise from north). */
data class SurveyCameraFit(val center: SurveyPoint, val zoom: Double, val bearingDegrees: Double)

/**
 * Camera math for a web-mercator map whose zoom level z shows 256 * 2^z density-independent pixels around the equator
 * (the convention the Android map SDK uses). Picks the zoom that fits the frame's ground into the view, keeping the
 * hole's heading as the bearing so the tee sits at the bottom and the green at the top.
 */
object SurveyCamera {
    /** Metres per dp at zoom 0 on the equator: 2 * pi * 6378137 / 256. */
    const val METERS_PER_DP_AT_ZOOM_0 = 156_543.03392
    const val MIN_ZOOM = 3.0
    const val MAX_ZOOM = 21.0

    fun fit(frame: SurveyHoleFrame, widthDp: Double, heightDp: Double, bearingDegrees: Double = frame.headingDegrees): SurveyCameraFit {
        val w = maxOf(widthDp, 1.0)
        val h = maxOf(heightDp, 1.0)
        val aspect = w / h
        // Ground that must fit the view's height: the length of the frame, or its width stretched to the view's shape.
        val groundHeight = maxOf(frame.lengthMeters, frame.widthMeters / aspect, 1.0)
        val metersPerDp = groundHeight / h
        val zoom = log2(METERS_PER_DP_AT_ZOOM_0 * cos(frame.center.latitude * PI / 180) / metersPerDp)
        return SurveyCameraFit(frame.center, zoom.coerceIn(MIN_ZOOM, MAX_ZOOM), SurveyHoleFrame.normalizedDegrees(bearingDegrees))
    }

    /** Metres of ground one dp covers at [zoom] and [latitude]. */
    fun metersPerDp(zoom: Double, latitude: Double): Double = METERS_PER_DP_AT_ZOOM_0 * cos(latitude * PI / 180) / Math.pow(2.0, zoom)

    private fun log2(x: Double) = ln(x) / ln(2.0)
}
