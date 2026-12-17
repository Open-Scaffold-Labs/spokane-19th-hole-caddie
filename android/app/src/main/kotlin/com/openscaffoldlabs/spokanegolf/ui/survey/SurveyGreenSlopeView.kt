package com.openscaffoldlabs.spokanegolf.ui.survey

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import com.openscaffoldlabs.spokanegolf.core.api.SurveyGreen
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyGreenAnalytics
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

/**
 * The surveyed green, top down with grid north up: every cell shaded by how hard it breaks, fall arrows where the slope
 * moves a putt, and 5/10 cm contours. The same reading as the iPhone's green page.
 */
@Composable
fun SurveyGreenSlopeView(green: SurveyGreen, modifier: Modifier = Modifier) {
    val grid = green.grid
    val slopes = remember(green) { SurveyGreenAnalytics.slopes(grid) }
    val contours = remember(green) {
        SurveyGreenAnalytics.contourLevels(grid).map { it.major to SurveyGreenAnalytics.contourSegments(grid, it.levelCm) }
    }
    val aspect = ((grid.columns * grid.cellSizeM.east) / (grid.rows * grid.cellSizeM.north).coerceAtLeast(0.01)).toFloat().coerceIn(0.4f, 2.5f)
    Column(modifier) {
        Canvas(
            Modifier.fillMaxWidth().aspectRatio(aspect).testTag("survey.green")
                .semantics { contentDescription = "Surveyed green shaded by slope, with fall arrows and contour lines every five centimetres" },
        ) {
            if (grid.rows == 0 || grid.columns == 0) return@Canvas
            val cw = size.width / grid.columns
            val ch = size.height / grid.rows
            for (row in 0 until grid.rows) for (column in 0 until grid.columns) {
                if (!grid.isGreen(row, column)) continue
                val topLeft = Offset(column * cw, row * ch)
                val cell = Size(cw + 0.5f, ch + 0.5f)
                drawRect(YardageColors.Arrived.copy(alpha = 0.16f), topLeft, cell)
                val slope = slopes.getOrNull(row)?.getOrNull(column) ?: continue
                val t = SurveyGreenAnalytics.severity(slope.magnitudePercent)
                if (t > 0.02) drawRect(YardageColors.Now.copy(alpha = (0.08 + 0.5 * t).toFloat()), topLeft, cell)
            }
            for ((major, segments) in contours) for (s in segments) {
                drawLine(
                    YardageColors.Ink.copy(alpha = if (major) 0.45f else 0.22f),
                    Offset((s.fromColumn * cw).toFloat(), (s.fromRow * ch).toFloat()),
                    Offset((s.toColumn * cw).toFloat(), (s.toRow * ch).toFloat()),
                    strokeWidth = if (major) 1f * density else 0.5f * density,
                )
            }
            val stride = 4
            for (row in 0 until grid.rows) for (column in 0 until grid.columns) {
                if (row % stride != stride / 2 || column % stride != stride / 2) continue
                val slope = slopes.getOrNull(row)?.getOrNull(column) ?: continue
                if (slope.magnitudePercent < 0.8) continue
                val length = min(cw, ch) * 0.42f * stride / 2
                val c = Offset((column + 0.5f) * cw, (row + 0.5f) * ch)
                // Grid axes: +east is +x, +north is -y on screen.
                val tip = Offset(c.x + slope.downEast.toFloat() * length, c.y - slope.downNorth.toFloat() * length)
                val ink = YardageColors.Ink.copy(alpha = 0.55f)
                drawLine(ink, c, tip, strokeWidth = density)
                val angle = atan2(tip.y - c.y, tip.x - c.x)
                for (side in listOf(2.6f, -2.6f)) {
                    drawLine(ink, tip, Offset(tip.x + 4.5f * density * cos(angle + side), tip.y + 4.5f * density * sin(angle + side)), strokeWidth = density)
                }
            }
        }
        Quiet("Slope severity. Arrows show the fall, contours every 5 cm, grid north up.")
    }
}
