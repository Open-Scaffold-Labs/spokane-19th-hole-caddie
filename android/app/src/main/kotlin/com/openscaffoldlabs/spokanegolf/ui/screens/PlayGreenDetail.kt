package com.openscaffoldlabs.spokanegolf.ui.screens

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openscaffoldlabs.spokanegolf.core.api.SurveyGreen
import com.openscaffoldlabs.spokanegolf.core.api.SurveyGreenGrid
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyGreenAnalytics
import com.openscaffoldlabs.spokanegolf.ui.components.Body
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Green Maps detail for the Play hole: the surveyed green elevation grid shown as a 3D Green or a flat Green
 * Heatmap, with fall arrows, an editable pin and a Low / Medium / High magnification control. Every slope, arrow
 * and colour comes from the surveyed centimetre grid; when the grid is missing the view says so instead of
 * drawing an invented green. Matches the iPhone's Play green detail.
 */
@Composable
fun PlayGreenDetail(
    holeNumber: Int,
    green: SurveyGreen?,
    competitionMode: Boolean,
    pin: Offset?,
    onPinChange: (Offset?) -> Unit,
    modifier: Modifier = Modifier,
    startInHeatmap: Boolean = false,
) {
    var heatmap by remember { mutableStateOf(startInHeatmap) }
    var magnification by remember { mutableIntStateOf(1) }
    var editingPin by remember { mutableStateOf(false) }

    Column(modifier.fillMaxWidth().testTag("play.green.detail"), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text("# $holeNumber", fontSize = 20.sp, fontWeight = FontWeight.Bold, color = YardageColors.Ink,
                modifier = Modifier.testTag("play.green.hole"))
            Spacer(Modifier.weight(1f))
            Row(
                Modifier.border(1.dp, YardageColors.Rule, RoundedCornerShape(50)).padding(3.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                ModeChip("3D Green", !heatmap, "play.green.mode.3d") { heatmap = false }
                ModeChip("Green Heatmap", heatmap, "play.green.mode.heatmap") { heatmap = true }
            }
        }

        if (green != null && !competitionMode) {
            val model = remember(green) { GreenGridModel(green.grid) }
            val scale = listOf(0.8f, 1.0f, 1.35f)[magnification.coerceIn(0, 2)]
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                HeightLegend()
                Spacer(Modifier.weight(1f))
                YbOutlineButton(if (editingPin) "Done Editing Pin" else "Edit Pin Location", { editingPin = !editingPin },
                    Modifier.testTag("play.green.editPin"))
            }
            if (editingPin) Quiet("Drag the pin to today's hole location.")
            GreenCanvas(model, heatmap, scale, pin, editingPin, onPinChange)
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text("Adjust Magnification", fontWeight = FontWeight.SemiBold, color = YardageColors.Ink)
                Slider(
                    value = magnification.toFloat(),
                    onValueChange = { magnification = it.roundToInt().coerceIn(0, 2) },
                    valueRange = 0f..2f,
                    steps = 1,
                    colors = SliderDefaults.colors(thumbColor = YardageColors.Booked, activeTrackColor = YardageColors.Booked),
                    modifier = Modifier.fillMaxWidth().testTag("play.green.magnification")
                        .semantics { contentDescription = "Adjust magnification, " + listOf("Low", "Medium", "High")[magnification] },
                )
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Quiet("Low"); Quiet("Medium"); Quiet("High")
                }
            }
            Quiet(
                if (!heatmap) "Surveyed green heights · arrows show the fall · height exaggerated"
                else "Surveyed green heights · arrows show the fall · contours every 5 cm · grid north up",
            )
            if (green.attribution.isNotEmpty()) Quiet(green.attribution.joinToString(" · "))
        } else {
            Column(
                Modifier.fillMaxWidth().padding(vertical = 24.dp).testTag("play.green.unavailable"),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    if (competitionMode) "Green maps are hidden in Competition Mode." else "Surveyed green contours unavailable",
                    fontWeight = FontWeight.SemiBold, fontSize = 17.sp, color = YardageColors.Ink,
                )
                Body(
                    if (competitionMode) "Flat distances only while Competition Mode is on."
                    else "No surveyed elevation grid is loaded for this green, so no slopes are shown.",
                    color = YardageColors.QuietInk,
                )
            }
        }
    }
}

@Composable
private fun ModeChip(text: String, selected: Boolean, tag: String, onClick: () -> Unit) {
    Box(
        Modifier.height(44.dp).background(if (selected) YardageColors.Ink else Color.Transparent, RoundedCornerShape(50))
            .clickable(onClick = onClick).padding(horizontal = 12.dp).testTag(tag)
            .semantics { this.selected = selected },
        contentAlignment = Alignment.Center,
    ) {
        Text(text, color = if (selected) YardageColors.Sheet else YardageColors.Ink, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun HeightLegend() {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
        modifier = Modifier.semantics { contentDescription = "Height legend, high to low" }) {
        Column(Modifier.height(56.dp), verticalArrangement = Arrangement.SpaceBetween) {
            Quiet("High"); Quiet("Low")
        }
        Box(
            Modifier.width(10.dp).height(56.dp).background(
                androidx.compose.ui.graphics.Brush.verticalGradient(GreenHeightPalette.ramp.reversed()),
                RoundedCornerShape(3.dp),
            ),
        )
    }
}

/** Height colours for the surveyed green: blue low, through green and yellow, to red high. */
object GreenHeightPalette {
    val ramp = listOf(
        Color(0xFF295CCC),
        Color(0xFF33A8C7),
        Color(0xFF4DB85C),
        Color(0xFFEDCC38),
        Color(0xFFDB4D33),
    )

    fun color(t: Double): Color {
        val clamped = min(max(t, 0.0), 1.0)
        val scaled = clamped * (ramp.size - 1)
        val index = min(scaled.toInt(), ramp.size - 2)
        val f = (scaled - index).toFloat()
        val a = ramp[index]
        val b = ramp[index + 1]
        return Color(a.red + (b.red - a.red) * f, a.green + (b.green - a.green) * f, a.blue + (b.blue - a.blue) * f)
    }
}

/** Pre-computed drawing data for one surveyed green grid. Grid coordinates are in cells. */
class GreenGridModel(val grid: SurveyGreenGrid) {
    val slopes = SurveyGreenAnalytics.slopes(grid)
    private val levels = SurveyGreenAnalytics.contourLevels(grid)
    val contoursMinor = levels.filter { !it.major }.flatMap { SurveyGreenAnalytics.contourSegments(grid, it.levelCm) }
    val contoursMajor = levels.filter { it.major }.flatMap { SurveyGreenAnalytics.contourSegments(grid, it.levelCm) }
    val minHeight: Double
    val maxHeight: Double
    val defaultPin: Offset

    init {
        var lo = Double.MAX_VALUE
        var hi = -Double.MAX_VALUE
        var sx = 0.0
        var sy = 0.0
        var n = 0.0
        for (r in 0 until grid.rows) for (c in 0 until grid.columns) {
            if (!grid.isGreen(r, c)) continue
            grid.height(r, c)?.let { lo = min(lo, it.toDouble()); hi = max(hi, it.toDouble()) }
            sx += c + 0.5; sy += r + 0.5; n += 1
        }
        minHeight = if (lo == Double.MAX_VALUE) 0.0 else lo
        maxHeight = if (hi == -Double.MAX_VALUE) 1.0 else hi
        defaultPin = if (n > 0) Offset(((sx / n) / grid.columns).toFloat(), ((sy / n) / grid.rows).toFloat()) else Offset(0.5f, 0.5f)
    }

    fun heightT(row: Int, column: Int): Double {
        val h = grid.height(row, column) ?: return 0.5
        if (maxHeight <= minHeight) return 0.5
        return (h - minHeight) / (maxHeight - minHeight)
    }

    // Heatmap (flat, grid north up)

    class HeatLayout(val cell: Float, val origin: Offset)

    fun heatmapLayout(size: Size, zoom: Float): HeatLayout {
        val base = min(size.width / max(grid.columns, 1), size.height / max(grid.rows, 1)) * 0.92f
        val cell = base * zoom
        val w = cell * grid.columns
        val h = cell * grid.rows
        return HeatLayout(cell, Offset((size.width - w) / 2, (size.height - h) / 2))
    }

    fun heatmapPoint(column: Float, row: Float, size: Size, zoom: Float): Offset {
        val l = heatmapLayout(size, zoom)
        return Offset(l.origin.x + column * grid.columns * l.cell, l.origin.y + row * grid.rows * l.cell)
    }

    fun heatmapGrid(at: Offset, size: Size, zoom: Float): Offset {
        val l = heatmapLayout(size, zoom)
        return Offset((at.x - l.origin.x) / (grid.columns * l.cell), (at.y - l.origin.y) / (grid.rows * l.cell))
    }

    // 3D (oblique view, surveyed heights exaggerated)

    class ThreeDLayout(val unit: Float, val originX: Float, val originY: Float, val heightScale: Float)

    fun threeDLayout(size: Size, zoom: Float): ThreeDLayout {
        val cols = grid.columns.toFloat()
        val rows = grid.rows.toFloat()
        val spanX = (cols + rows) * 0.866f
        val spanY = (cols + rows) * 0.5f
        val unit = min(size.width * 0.9f / spanX, size.height * 0.6f / spanY) * zoom
        val reliefCm = max(maxHeight - minHeight, 1.0).toFloat()
        // Exaggerate: the full relief is drawn about as tall as 6 cells.
        val heightScale = unit * 6f / (reliefCm / 10f)
        val originX = size.width / 2 - (cols - rows) * 0.866f * unit / 2
        val originY = size.height * 0.30f
        return ThreeDLayout(unit, originX, originY, heightScale)
    }

    private fun project(column: Double, row: Double, rise: Float, l: ThreeDLayout) =
        Offset(l.originX + (column - row).toFloat() * 0.866f * l.unit, l.originY + (column + row).toFloat() * 0.5f * l.unit - rise)

    private fun rise(row: Int, column: Int, l: ThreeDLayout): Float {
        val h = grid.height(row, column) ?: return 0f
        return ((h - minHeight) / 10.0).toFloat() * l.heightScale
    }

    /** Height at a grid corner: average of the neighbouring cells that are on the green. */
    private fun cornerRise(column: Double, row: Double, l: ThreeDLayout): Float {
        var total = 0f
        var n = 0
        for ((dr, dc) in listOf(-1 to -1, -1 to 0, 0 to -1, 0 to 0)) {
            val r = row.toInt() + dr
            val c = column.toInt() + dc
            if (grid.isGreen(r, c)) { total += rise(r, c, l); n++ }
        }
        return if (n > 0) total / n else 0f
    }

    fun threeDPoint(column: Float, row: Float, size: Size, zoom: Float): Offset {
        val l = threeDLayout(size, zoom)
        val c = column.toDouble() * grid.columns
        val r = row.toDouble() * grid.rows
        return project(c, r, cornerRise(c.roundToInt().toDouble(), r.roundToInt().toDouble(), l), l)
    }

    fun threeDGrid(at: Offset, size: Size, zoom: Float): Offset {
        val l = threeDLayout(size, zoom)
        val a = ((at.x - l.originX) / (0.866f * l.unit)).toDouble()
        val b = ((at.y - l.originY) / (0.5f * l.unit)).toDouble()
        val c = (a + b) / 2
        val r = (b - a) / 2
        return Offset((c / grid.columns).toFloat(), (r / grid.rows).toFloat())
    }

    fun DrawScope.drawHeatmap(zoom: Float) {
        val l = heatmapLayout(size, zoom)
        clipRect {
            for (r in 0 until grid.rows) for (c in 0 until grid.columns) {
                if (!grid.isGreen(r, c)) continue
                drawRect(
                    GreenHeightPalette.color(heightT(r, c)),
                    Offset(l.origin.x + c * l.cell, l.origin.y + r * l.cell),
                    Size(l.cell + 0.5f, l.cell + 0.5f),
                )
            }
            fun gp(column: Double, row: Double) = Offset(l.origin.x + column.toFloat() * l.cell, l.origin.y + row.toFloat() * l.cell)
            for (s in contoursMinor) drawLine(Color.White.copy(alpha = 0.45f), gp(s.fromColumn, s.fromRow), gp(s.toColumn, s.toRow), 0.6f * density)
            for (s in contoursMajor) drawLine(Color.White.copy(alpha = 0.75f), gp(s.fromColumn, s.fromRow), gp(s.toColumn, s.toRow), 1.1f * density)
            drawArrows { c, r -> gp(c, r) }
        }
    }

    fun DrawScope.drawThreeD(zoom: Float) {
        val l = threeDLayout(size, zoom)
        clipRect {
            val drop = l.unit * 2.0f + ((maxHeight - minHeight) / 10.0).toFloat() * l.heightScale
            // Skirt under the green: front-facing edges of green cells that border off-green cells.
            for (r in 0 until grid.rows) for (c in 0 until grid.columns) {
                if (!grid.isGreen(r, c)) continue
                val corners = listOf(c.toDouble() to r.toDouble(), (c + 1).toDouble() to r.toDouble(), (c + 1).toDouble() to (r + 1).toDouble(), c.toDouble() to (r + 1).toDouble())
                val neighbours = listOf((r - 1) to c, r to (c + 1), (r + 1) to c, r to (c - 1))
                for (edge in listOf(1, 2)) {
                    val (nr, nc) = neighbours[edge]
                    if (grid.isGreen(nr, nc)) continue
                    val a = corners[edge]
                    val b = corners[(edge + 1) % 4]
                    val pa = project(a.first, a.second, cornerRise(a.first, a.second, l), l)
                    val pb = project(b.first, b.second, cornerRise(b.first, b.second, l), l)
                    val wall = Path().apply {
                        moveTo(pa.x, pa.y); lineTo(pb.x, pb.y); lineTo(pb.x, pb.y + drop); lineTo(pa.x, pa.y + drop); close()
                    }
                    drawPath(wall, Color(if (edge == 1) 0xFFB3B3B3 else 0xFFCCCCCC))
                    drawPath(wall, Color(0xFF8C8C8C), style = Stroke(0.5f * density))
                }
            }
            // Top surface, back to front.
            for (r in 0 until grid.rows) for (c in 0 until grid.columns) {
                if (!grid.isGreen(r, c)) continue
                val pts = listOf(c.toDouble() to r.toDouble(), (c + 1).toDouble() to r.toDouble(), (c + 1).toDouble() to (r + 1).toDouble(), c.toDouble() to (r + 1).toDouble())
                    .map { (cc, rr) -> project(cc, rr, cornerRise(cc, rr, l), l) }
                val quad = Path().apply {
                    moveTo(pts[0].x, pts[0].y)
                    for (p in pts.drop(1)) lineTo(p.x, p.y)
                    close()
                }
                val color = GreenHeightPalette.color(heightT(r, c))
                drawPath(quad, color)
                drawPath(quad, color, style = Stroke(0.6f * density))
            }
            drawArrows { c, r -> project(c, r, cornerRise(c.roundToInt().toDouble(), r.roundToInt().toDouble(), l), l) }
        }
    }

    /** Fall arrows on a stride, only where the surveyed slope moves a putt (at least 0.8 percent). */
    private fun DrawScope.drawArrows(point: (Double, Double) -> Offset) {
        val stride = 4
        for (r in 0 until grid.rows) for (c in 0 until grid.columns) {
            if (r % stride != stride / 2 || c % stride != stride / 2) continue
            if (!grid.isGreen(r, c)) continue
            val slope = slopes.getOrNull(r)?.getOrNull(c) ?: continue
            if (slope.magnitudePercent < 0.8) continue
            val centre = point(c + 0.5, r + 0.5)
            val tip = point(c + 0.5 + slope.downEast * 1.6, r + 0.5 - slope.downNorth * 1.6)
            drawLine(Color.Black.copy(alpha = 0.75f), centre, tip, 1.4f * density)
            val angle = atan2(tip.y - centre.y, tip.x - centre.x)
            val head = Path().apply {
                moveTo(tip.x, tip.y)
                lineTo(tip.x - 6 * density * cos(angle - 0.45f), tip.y - 6 * density * sin(angle - 0.45f))
                lineTo(tip.x - 6 * density * cos(angle + 0.45f), tip.y - 6 * density * sin(angle + 0.45f))
                close()
            }
            drawPath(head, Color.Black.copy(alpha = 0.8f))
        }
    }
}

@Composable
private fun GreenCanvas(
    model: GreenGridModel,
    heatmap: Boolean,
    zoom: Float,
    pin: Offset?,
    editingPin: Boolean,
    onPinChange: (Offset?) -> Unit,
) {
    var canvasSize by remember { mutableStateOf(Size.Zero) }
    Canvas(
        Modifier.fillMaxWidth().aspectRatio(if (heatmap) 1.0f else 1.25f)
            .testTag(if (heatmap) "play.green.heatmap" else "play.green.3d")
            .semantics {
                contentDescription = if (heatmap) "Green Heatmap from the surveyed elevation grid" else "3D Green from the surveyed elevation grid"
            }
            .pointerInput(editingPin, heatmap, zoom) {
                if (!editingPin) return@pointerInput
                detectDragGestures(
                    onDragStart = { p -> movePin(model, heatmap, zoom, canvasSize, p, onPinChange) },
                ) { change, _ -> movePin(model, heatmap, zoom, canvasSize, change.position, onPinChange) }
            },
    ) {
        canvasSize = size
        with(model) { if (heatmap) drawHeatmap(zoom) else drawThreeD(zoom) }
        val pinGrid = pin ?: model.defaultPin
        val p = if (heatmap) model.heatmapPoint(pinGrid.x, pinGrid.y, size, zoom) else model.threeDPoint(pinGrid.x, pinGrid.y, size, zoom)
        drawLine(YardageColors.Ink, p, Offset(p.x, p.y - 26 * density), 2 * density)
        val flag = Path().apply {
            moveTo(p.x, p.y - 26 * density)
            lineTo(p.x + 14 * density, p.y - 21 * density)
            lineTo(p.x, p.y - 16 * density)
            close()
        }
        drawPath(flag, YardageColors.Now)
        drawCircle(Color.White, 5 * density, p)
        drawCircle(YardageColors.Ink, 5 * density, p, style = Stroke(1.5f * density))
    }
}

private fun movePin(model: GreenGridModel, heatmap: Boolean, zoom: Float, size: Size, at: Offset, onPinChange: (Offset?) -> Unit) {
    if (size.width <= 0f || size.height <= 0f) return
    val g = if (heatmap) model.heatmapGrid(at, size, zoom) else model.threeDGrid(at, size, zoom)
    onPinChange(Offset(g.x.coerceIn(0f, 1f), g.y.coerceIn(0f, 1f)))
}
