package com.openscaffoldlabs.spokanegolf.ui.screens

import android.content.Context

/**
 * Putts recorded for the golfer's own holes, kept on this phone for the current round. Keyed by the round
 * generation, so a new round starts with no putts. Putts are 0 to 10, as on the iPhone.
 */
object PlayPuttsStore {
    private const val PREFS = "play.putts"

    private fun key(generation: Long, courseSlug: String, hole: Int) = "$generation.$courseSlug.$hole"

    fun load(context: Context, generation: Long, courseSlug: String, hole: Int): Int? {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val k = key(generation, courseSlug, hole)
        return if (prefs.contains(k)) prefs.getInt(k, 0) else null
    }

    fun save(context: Context, generation: Long, courseSlug: String, hole: Int, putts: Int) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putInt(key(generation, courseSlug, hole), putts.coerceIn(0, 10)).apply()
    }

    /** Plus and minus on the putts control. The first plus starts at 2 putts. */
    fun adjusted(current: Int?, delta: Int): Int? {
        if (current == null && delta <= 0) return null
        val next = current?.plus(delta) ?: 2
        return next.coerceIn(0, 10)
    }
}
