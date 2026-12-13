package com.openscaffoldlabs.spokanegolf.core

import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.atan
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tan

/** Distances between plain latitude and longitude points. Ported from GolfGeo.swift. */
object GolfGeo {
    const val METERS_PER_YARD = 0.9144

    private const val EARTH_RADIUS_M = 6371008.8

    private fun radians(degrees: Double) = degrees * Math.PI / 180.0

    /**
     * Geodesic distance in meters on the WGS84 ellipsoid (Vincenty inverse). Falls back to the haversine distance for
     * the rare nearly antipodal pair where the iteration does not converge.
     */
    fun distanceMeters(a: LatLon, b: LatLon): Double {
        val aAxis = 6378137.0
        val f = 1 / 298.257223563
        val bAxis = (1 - f) * aAxis
        if (a == b) return 0.0
        val u1 = atan((1 - f) * tan(radians(a.lat)))
        val u2 = atan((1 - f) * tan(radians(b.lat)))
        val l = radians(b.lon - a.lon)
        var lambda = l
        val sinU1 = sin(u1)
        val cosU1 = cos(u1)
        val sinU2 = sin(u2)
        val cosU2 = cos(u2)
        var sinSigma = 0.0
        var cosSigma = 0.0
        var sigma = 0.0
        var cosSqAlpha = 0.0
        var cos2SigmaM = 0.0
        var converged = false
        for (i in 0 until 100) {
            val sinLambda = sin(lambda)
            val cosLambda = cos(lambda)
            val t1 = cosU2 * sinLambda
            val t2 = cosU1 * sinU2 - sinU1 * cosU2 * cosLambda
            sinSigma = sqrt(t1 * t1 + t2 * t2)
            if (sinSigma == 0.0) return 0.0
            cosSigma = sinU1 * sinU2 + cosU1 * cosU2 * cosLambda
            sigma = atan2(sinSigma, cosSigma)
            val sinAlpha = cosU1 * cosU2 * sinLambda / sinSigma
            cosSqAlpha = 1 - sinAlpha * sinAlpha
            cos2SigmaM = if (cosSqAlpha == 0.0) 0.0 else cosSigma - 2 * sinU1 * sinU2 / cosSqAlpha
            val c = f / 16 * cosSqAlpha * (4 + f * (4 - 3 * cosSqAlpha))
            val previous = lambda
            lambda = l + (1 - c) * f * sinAlpha *
                (sigma + c * sinSigma * (cos2SigmaM + c * cosSigma * (-1 + 2 * cos2SigmaM * cos2SigmaM)))
            if (abs(lambda - previous) < 1e-12) {
                converged = true
                break
            }
        }
        if (!converged) return haversineMeters(a, b)
        val uSq = cosSqAlpha * (aAxis * aAxis - bAxis * bAxis) / (bAxis * bAxis)
        val bigA = 1 + uSq / 16384 * (4096 + uSq * (-768 + uSq * (320 - 175 * uSq)))
        val bigB = uSq / 1024 * (256 + uSq * (-128 + uSq * (74 - 47 * uSq)))
        val deltaSigma = bigB * sinSigma * (
            cos2SigmaM + bigB / 4 * (
                cosSigma * (-1 + 2 * cos2SigmaM * cos2SigmaM) -
                    bigB / 6 * cos2SigmaM * (-3 + 4 * sinSigma * sinSigma) * (-3 + 4 * cos2SigmaM * cos2SigmaM)
                )
            )
        return bAxis * bigA * (sigma - deltaSigma)
    }

    fun distanceYards(a: LatLon, b: LatLon): Int = (distanceMeters(a, b) / METERS_PER_YARD).roundToInt()

    fun haversineMeters(a: LatLon, b: LatLon): Double {
        val dLat = radians(b.lat - a.lat)
        val dLon = radians(b.lon - a.lon)
        val h = sin(dLat / 2) * sin(dLat / 2) + cos(radians(a.lat)) * cos(radians(b.lat)) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * EARTH_RADIUS_M * asin(min(1.0, sqrt(h)))
    }

    fun haversineYards(a: LatLon, b: LatLon): Int = (haversineMeters(a, b) / METERS_PER_YARD).roundToInt()

    fun metersToYards(meters: Double): Int = (meters / METERS_PER_YARD).roundToInt()
}

/** Front, center and back yardages for one hole. Front and back are estimates around the mapped green center. */
data class GreenDistances(val front: Int, val center: Int, val back: Int, val source: Source) {
    enum class Source {
        /** Measured from the golfer's GPS fix to the mapped green point. */
        GPS,

        /** Measured along the mapped hole line from the tee. No GPS involved. */
        TEE_MAP_LINE,
    }

    companion object {
        /** The mapped point is the green center; front and back are estimated half a green depth either side. */
        const val HALF_DEPTH_YARDS = 8
        const val ESTIMATE_LABEL = "Front and back are estimated from the mapped green center."
        const val TEE_LINE_LABEL = "From the tee along the mapped hole line. Turn on location for distance from your ball."
    }
}

object GreenDistanceCalculator {
    private fun around(center: Int, source: GreenDistances.Source) = GreenDistances(
        front = max(0, center - GreenDistances.HALF_DEPTH_YARDS),
        center = center,
        back = center + GreenDistances.HALF_DEPTH_YARDS,
        source = source,
    )

    /** Yardages from a GPS point to the mapped green. Null when the hole has no mapped green (most of Esmeralda). */
    fun fromPoint(point: LatLon, course: SpokaneCourse, hole: Int): GreenDistances? {
        val green = course.hole(hole)?.green ?: return null
        return around(GolfGeo.distanceYards(point, green), GreenDistances.Source.GPS)
    }

    /** Yardages from the tee along the map line, for when there is no GPS fix. Null without a mapped line length. */
    fun fromTee(course: SpokaneCourse, hole: Int): GreenDistances? {
        val line = course.hole(hole)?.osmLineYards ?: return null
        return around(line, GreenDistances.Source.TEE_MAP_LINE)
    }

    /** GPS when there is a fix and a mapped green, otherwise the map line. */
    fun best(point: LatLon?, course: SpokaneCourse, hole: Int): GreenDistances? =
        (point?.let { fromPoint(it, course, hole) }) ?: fromTee(course, hole)

    /** True when the point is within [radiusYards] of any mapped green on the course. */
    fun isOnCourse(point: LatLon, course: SpokaneCourse, radiusYards: Int = 1200): Boolean =
        course.holes.any { h -> h.green?.let { GolfGeo.distanceYards(point, it) <= radiusYards } == true }
}

/**
 * Competition Mode (USGA Rule 4.3a): when on, only flat distances. No elevation, plays-like or club advice. Shots and
 * scores are still saved.
 */
object CompetitionMode {
    fun clubAdviceAllowed(on: Boolean): Boolean = !on
    fun elevationAllowed(on: Boolean): Boolean = !on
    fun playsLikeAllowed(on: Boolean): Boolean = !on

    /** Turning it off while a round is under way needs an explicit confirmation tap. */
    fun needsConfirmToTurnOff(currentlyOn: Boolean, roundInProgress: Boolean): Boolean = currentlyOn && roundInProgress

    const val TURN_OFF_TITLE = "Turn off Competition Mode?"
    const val TURN_OFF_MESSAGE =
        "Competition Mode keeps the app to flat distances only, as the rules of golf require in a competition. " +
            "Turning it off mid-round allows club advice. Only do this if you are not in a competition."
}
