package com.openscaffoldlabs.spokanegolf.ui.survey

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.openscaffoldlabs.spokanegolf.core.api.SurveyPoint
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyHoleFrame
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyOverlayPlan
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors

/**
 * The paper sketch of the surveyed hole: the same shapes, line, arcs and labels as the satellite view, drawn in the
 * Yardage Book palette on paper, tee at the bottom and green at the top. Used when this build has no map key or the
 * phone has no map services, so the hole card always shows the real survey shapes rather than a blank map.
 */
@Composable
fun SurveySketchView(plan: SurveyOverlayPlan, greenCloseUp: Boolean, modifier: Modifier = Modifier) {
    val density = LocalDensity.current
    BoxWithConstraints(
        modifier
            .background(YardageColors.Paper)
            .testTag(if (greenCloseUp) "survey.sketchGreen" else "survey.sketch")
            .semantics { contentDescription = SurveyText.mapDescription(plan, greenCloseUp, satellite = false) },
    ) {
        val frame = if (greenCloseUp) plan.greenFrame else plan.frame
        val w = with(density) { maxWidth.toPx() }
        val h = with(density) { maxHeight.toPx() }
        val toScreen = SketchMapping(plan.frame, frame, w, h)
        val px = { dp: Float -> with(density) { dp.dp.toPx() } }
        Canvas(Modifier.fillMaxSize()) {
            for (ring in plan.fairways) shape(ring, toScreen, YardageColors.Arrived.copy(alpha = 0.12f), YardageColors.Arrived.copy(alpha = 0.7f), px(1.2f))
            for (ring in plan.water) shape(ring, toScreen, YardageColors.Booked.copy(alpha = 0.18f), YardageColors.Booked, px(1.4f))
            for (ring in plan.bunkers) shape(ring, toScreen, YardageColors.Sheet, YardageColors.QuietInk, px(1.2f))
            for (ring in plan.greens) shape(ring, toScreen, YardageColors.Arrived.copy(alpha = 0.28f), YardageColors.Arrived, px(2f))
            if (!greenCloseUp) {
                line(plan.line, toScreen, YardageColors.Ink.copy(alpha = 0.55f), px(1.2f), floatArrayOf(px(4f), px(5f)))
                for (arc in plan.arcs) line(arc.points, toScreen, YardageColors.Ink.copy(alpha = 0.35f), px(1f), floatArrayOf(px(2f), px(3f)))
                val tee = toScreen(plan.tee)
                drawCircle(YardageColors.Ink, radius = px(3f), center = tee)
            }
            val center = toScreen(plan.greenCenter)
            drawCircle(YardageColors.Ink, radius = px(2f), center = center)
        }
        val labels = plan.labelsFor(greenCloseUp).map { label ->
            val p = toScreen(label.anchor)
            ScreenLabel(label, p.x, p.y)
        }
        SurveyLabelsOverlay(labels, keepOut = emptyList(), leaderColor = YardageColors.Ink.copy(alpha = 0.6f), modifier = Modifier.matchParentSize())
    }
}

/** Projects survey points into the sketch's pixels: rotated so the hole plays up, scaled so [shown] fills the view. */
class SketchMapping(hole: SurveyHoleFrame, private val shown: SurveyHoleFrame, private val width: Float, private val height: Float) {
    private val projection = hole.projection
    private val middle = projection.project(shown.center)
    private val scale = minOf(width / shown.widthMeters.coerceAtLeast(1.0), height / shown.lengthMeters.coerceAtLeast(1.0)).toFloat()

    operator fun invoke(point: SurveyPoint): Offset {
        val xy = projection.project(point)
        return Offset(width / 2 + ((xy.x - middle.x) * scale).toFloat(), height / 2 - ((xy.y - middle.y) * scale).toFloat())
    }
}

private fun DrawScope.shape(ring: List<SurveyPoint>, map: SketchMapping, fill: Color, outline: Color, width: Float) {
    if (ring.size < 3) return
    val path = Path().apply {
        val first = map(ring.first())
        moveTo(first.x, first.y)
        for (p in ring.drop(1)) map(p).let { lineTo(it.x, it.y) }
        close()
    }
    drawPath(path, fill)
    drawPath(path, outline, style = Stroke(width))
}

private fun DrawScope.line(points: List<SurveyPoint>, map: SketchMapping, color: Color, width: Float, dash: FloatArray) {
    if (points.size < 2) return
    val path = Path().apply {
        val first = map(points.first())
        moveTo(first.x, first.y)
        for (p in points.drop(1)) map(p).let { lineTo(it.x, it.y) }
    }
    drawPath(path, color, style = Stroke(width, pathEffect = PathEffect.dashPathEffect(dash)))
}
