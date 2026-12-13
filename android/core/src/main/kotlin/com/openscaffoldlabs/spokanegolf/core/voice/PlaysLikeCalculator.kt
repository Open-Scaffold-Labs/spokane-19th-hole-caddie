package com.openscaffoldlabs.spokanegolf.core.voice

import kotlin.math.abs
import kotlin.math.floor

/**
 * Elevation-adjusted "plays like" yardage. Every 3 feet of rise adds one yard, every 3 feet of drop takes one away,
 * rounded half away from zero. Competition Mode turns elevation help off entirely (Rule 4.3a), so the yard helpers return
 * the unadjusted number.
 */
data class PlaysLikeCalculator(val competitionMode: Boolean = false) {
    /** Yards to add (uphill, positive delta) or subtract (downhill) for a green-minus-tee elevation change in feet. */
    fun playsLikeYards(elevationDeltaFeet: Double): Int {
        if (competitionMode || !elevationDeltaFeet.isFinite()) return 0
        val scaled = elevationDeltaFeet / FEET_PER_YARD
        val magnitude = floor(abs(scaled) + 0.5).toInt()
        return if (scaled < 0) -magnitude else magnitude
    }

    /** Distance adjusted for elevation. Equals [yards] in Competition Mode. */
    fun playsLikeYards(yards: Int, elevationDeltaFeet: Double): Int = yards + playsLikeYards(elevationDeltaFeet)

    companion object {
        const val FEET_PER_YARD: Double = 3.0
    }
}
