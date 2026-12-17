package com.openscaffoldlabs.spokanegolf.core.survey

import com.openscaffoldlabs.spokanegolf.core.api.SurveyGreenGrid
import kotlin.math.pow
import kotlin.math.sqrt

/** Slopes and contour lines read from a green elevation grid, the same as the iPhone's SurveyGreenAnalytics. */
object SurveyGreenAnalytics {
    /** Per-cell gradient: magnitude as a percent rise, and the unit direction water runs (in grid axes). */
    data class CellSlope(val magnitudePercent: Double, val downEast: Double, val downNorth: Double)

    /** A straight contour segment between two points in grid coordinates (column, row as doubles). */
    data class ContourSegment(val fromColumn: Double, val fromRow: Double, val toColumn: Double, val toRow: Double)

    data class ContourLevel(val levelCm: Int, val major: Boolean)

    /** Central-difference gradient for every on-green cell; off-green and edge cells are null. */
    fun slopes(grid: SurveyGreenGrid): List<List<CellSlope?>> = (0 until grid.rows).map { row ->
        (0 until grid.columns).map { column ->
            if (!grid.isGreen(row, column)) return@map null
            val west = grid.height(row, column - 1) ?: return@map null
            val east = grid.height(row, column + 1) ?: return@map null
            val north = grid.height(row - 1, column) ?: return@map null
            val south = grid.height(row + 1, column) ?: return@map null
            // Grid rows run north to south, so north is the row above.
            val slopeEast = ((east - west) / 2.0) / (grid.cellSizeM.east * 100)
            val slopeNorth = ((north - south) / 2.0) / (grid.cellSizeM.north * 100)
            val magnitude = sqrt(slopeEast * slopeEast + slopeNorth * slopeNorth) * 100
            if (magnitude <= 0.0001) CellSlope(0.0, 0.0, 0.0)
            else CellSlope(magnitude, -slopeEast / (magnitude / 100), -slopeNorth / (magnitude / 100))
        }
    }

    /** 0 to 1 with a soft knee, so everyday 1 to 2 percent slopes stay quiet and the rare 4 percent slope stands out. */
    fun severity(magnitudePercent: Double): Double = minOf((magnitudePercent / 4.0).pow(1.3), 1.0)

    /** Every 5 cm, every second one (10 cm) major; the level equal to the grid floor is skipped. */
    fun contourLevels(grid: SurveyGreenGrid): List<ContourLevel> {
        var low = Int.MAX_VALUE
        var high = Int.MIN_VALUE
        for (row in 0 until grid.rows) for (column in 0 until grid.columns) {
            if (!grid.isGreen(row, column)) continue
            val h = grid.height(row, column) ?: continue
            low = minOf(low, h)
            high = maxOf(high, h)
        }
        if (low > high) return emptyList()
        val first = Math.floorDiv(low, 5) * 5 + 5
        if (first > high) return emptyList()
        return (first..high step 5).map { ContourLevel(it, it % 10 == 0) }
    }

    /** Marching squares over the grid nodes for one level, in grid coordinates. */
    fun contourSegments(grid: SurveyGreenGrid, levelCm: Int): List<ContourSegment> {
        val level = levelCm.toDouble()
        val segments = mutableListOf<ContourSegment>()
        if (grid.rows < 2 || grid.columns < 2) return segments
        fun cross(a: Double, b: Double, fa: Double, fb: Double) = a + (b - a) * ((level - fa) / (fb - fa))
        for (row in 0 until grid.rows - 1) for (column in 0 until grid.columns - 1) {
            val nw = grid.height(row, column)?.toDouble() ?: continue
            val ne = grid.height(row, column + 1)?.toDouble() ?: continue
            val sw = grid.height(row + 1, column)?.toDouble() ?: continue
            val se = grid.height(row + 1, column + 1)?.toDouble() ?: continue
            var index = 0
            if (nw >= level) index = index or 8
            if (ne >= level) index = index or 4
            if (se >= level) index = index or 2
            if (sw >= level) index = index or 1
            if (index == 0 || index == 15) continue
            val top = Pair(cross(column.toDouble(), column + 1.0, nw, ne), row.toDouble())
            val bottom = Pair(cross(column.toDouble(), column + 1.0, sw, se), row + 1.0)
            val left = Pair(column.toDouble(), cross(row.toDouble(), row + 1.0, nw, sw))
            val right = Pair(column + 1.0, cross(row.toDouble(), row + 1.0, ne, se))
            fun emit(p: Pair<Double, Double>, q: Pair<Double, Double>) { segments += ContourSegment(p.first, p.second, q.first, q.second) }
            when (index) {
                1, 14 -> emit(left, bottom)
                2, 13 -> emit(bottom, right)
                3, 12 -> emit(left, right)
                4, 11 -> emit(top, right)
                5 -> { emit(top, left); emit(bottom, right) }
                6, 9 -> emit(top, bottom)
                7, 8 -> emit(left, top)
                10 -> { emit(top, right); emit(left, bottom) }
            }
        }
        return segments
    }
}
