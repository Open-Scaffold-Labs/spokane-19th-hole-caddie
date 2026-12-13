package com.openscaffoldlabs.spokanegolf.location

import com.openscaffoldlabs.spokanegolf.core.LatLon

/** One position reading, already converted from the framework type. */
data class Fix(val point: LatLon, val accuracyMeters: Float, val timeMillis: Long)

/** Decides whether a reading is good enough to measure from. Pure, so it is unit tested. */
object LocationPolicy {
    const val MAX_AGE_MILLIS = 15_000L
    const val WEAK_ACCURACY_METERS = 30f

    sealed interface Reading {
        data class Good(val point: LatLon, val accuracyMeters: Float) : Reading
        data object Weak : Reading
        data object None : Reading
    }

    fun evaluate(fix: Fix?, nowMillis: Long): Reading {
        if (fix == null) return Reading.None
        if (fix.accuracyMeters < 0f || fix.accuracyMeters > WEAK_ACCURACY_METERS) return Reading.Weak
        if (nowMillis - fix.timeMillis > MAX_AGE_MILLIS) return Reading.Weak
        return Reading.Good(fix.point, fix.accuracyMeters)
    }
}
