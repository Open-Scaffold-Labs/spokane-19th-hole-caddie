package com.openscaffoldlabs.spokanegolf.ui.survey

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyLabelLayout
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyOverlayPlan
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyOverlayPlan.LabelKind
import com.openscaffoldlabs.spokanegolf.ui.theme.InterFamily
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors

/** A label and where its anchor landed on screen, in pixels (NaN when it is off the map). */
data class ScreenLabel(val label: SurveyOverlayPlan.Label, val x: Float, val y: Float)

/**
 * Draws the plan's labels as small paper chips with carbon ink (the yardage-book voice, readable on any photograph),
 * placed by [SurveyLabelLayout] so none overlap and none cover a [keepOut] area such as the map's attribution. Height
 * tags carry a tinted border and a small up or down triangle. Not touchable: it is drawing only.
 */
@Composable
fun SurveyLabelsOverlay(labels: List<ScreenLabel>, keepOut: List<SurveyLabelLayout.Box>, leaderColor: Color, modifier: Modifier = Modifier) {
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    val style = TextStyle(fontFamily = InterFamily, fontWeight = FontWeight.SemiBold, fontSize = 11.sp, color = YardageColors.Ink)
    val padH = with(density) { 4.dp.toPx() }
    val padV = with(density) { 1.5.dp.toPx() }
    val arrow = with(density) { 9.dp.toPx() }
    val leader = with(density) { 14.dp.toPx() }
    val stroke = with(density) { 1.dp.toPx() }
    val corner = with(density) { 2.dp.toPx() }
    Canvas(modifier.fillMaxSize()) {
        val measured = labels.associate { it.label.id to measurer.measure(it.label.text, style) }
        val requests = labels.map {
            val text = measured.getValue(it.label.id)
            val extra = if (it.label.kind.isHeight) arrow else 0f
            SurveyLabelLayout.Request(it.label.id, it.x, it.y, text.size.width + 2 * padH + extra, text.size.height + 2 * padV, it.label.priority)
        }
        val byId = labels.associateBy { it.label.id }
        for (p in SurveyLabelLayout.place(requests, size.width, size.height, keepOut, leaderLength = leader)) {
            val label = byId.getValue(p.id).label
            if (p.leader) {
                val toX = p.anchorX.coerceIn(p.box.left, p.box.right)
                val toY = p.anchorY.coerceIn(p.box.top, p.box.bottom)
                drawLine(leaderColor, Offset(p.anchorX, p.anchorY), Offset(toX, toY), strokeWidth = stroke)
            }
            drawRoundRect(YardageColors.Paper.copy(alpha = 0.92f), Offset(p.box.left, p.box.top), Size(p.box.width, p.box.height), CornerRadius(corner))
            val tint = label.kind.tint
            if (tint != null) drawRoundRect(tint, Offset(p.box.left, p.box.top), Size(p.box.width, p.box.height), CornerRadius(corner), style = Stroke(stroke))
            var textLeft = p.box.left + padH
            if (label.kind.isHeight && tint != null) {
                val cx = p.box.left + padH + arrow * 0.35f
                val cy = p.box.top + p.box.height / 2
                val r = arrow * 0.3f
                val up = label.kind == LabelKind.HEIGHT_UP
                val path = Path().apply {
                    if (up) { moveTo(cx, cy - r); lineTo(cx + r, cy + r * 0.8f); lineTo(cx - r, cy + r * 0.8f) }
                    else { moveTo(cx, cy + r); lineTo(cx + r, cy - r * 0.8f); lineTo(cx - r, cy - r * 0.8f) }
                    close()
                }
                drawPath(path, tint)
                textLeft += arrow
            }
            drawText(measured.getValue(p.id), topLeft = Offset(textLeft, p.box.top + padV))
        }
    }
}

val LabelKind.isHeight: Boolean get() = this == LabelKind.HEIGHT_UP || this == LabelKind.HEIGHT_DOWN

/** Height tags are tinted: green-ink up, red-ink down. Other labels are plain paper. */
val LabelKind.tint: Color? get() = when (this) {
    LabelKind.HEIGHT_UP -> YardageColors.Arrived
    LabelKind.HEIGHT_DOWN -> YardageColors.Now
    else -> null
}
