package com.openscaffoldlabs.spokanegolf.swing

import android.graphics.Bitmap
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openscaffoldlabs.spokanegolf.core.swing.NormalizedPoint
import com.openscaffoldlabs.spokanegolf.core.swing.SwingJoint
import com.openscaffoldlabs.spokanegolf.core.swing.SwingKeyframePhase
import com.openscaffoldlabs.spokanegolf.core.swing.SwingOverlayGeometry
import com.openscaffoldlabs.spokanegolf.core.swing.SwingOverlayKind
import com.openscaffoldlabs.spokanegolf.core.swing.SwingPoseFrame
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * Ink marks drawn over one keyframe: the golfer's still (or a plain sheet for the sample swing), a pose, hand path,
 * address line, hip-shift arrow, wall cue and turn angles at the top. Everything is drawn inside this view's own frame.
 */
@Composable
fun SwingOverlayCanvas(
    frame: SwingPoseFrame?,
    still: Bitmap?,
    aspectRatio: Double,
    overlay: SwingOverlayGeometry?,
    phase: SwingKeyframePhase,
    visible: Set<SwingOverlayKind>,
    hipShiftLabel: String?,
    modifier: Modifier = Modifier,
) {
    val measurer = rememberTextMeasurer()
    val marks = SwingOverlayKind.entries.filter { it in visible }.joinToString(", ") { it.title }.ifEmpty { "none" }
    Box(modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Canvas(
            Modifier
                .heightIn(max = 460.dp)
                .aspectRatio(aspectRatio.toFloat().coerceIn(0.3f, 3f))
                .clip(RoundedCornerShape(8.dp))
                .border(1.dp, YardageColors.Rule, RoundedCornerShape(8.dp))
                .semantics { contentDescription = "${phase.title} keyframe. Marks shown: $marks." },
        ) {
            drawRect(YardageColors.Sheet)
            if (still != null) {
                drawImage(still.asImageBitmap(), dstSize = IntSize(size.width.roundToInt(), size.height.roundToInt()))
            } else {
                val y = size.height * 0.92f
                drawLine(YardageColors.Rule, Offset(12.dp.toPx(), y), Offset(size.width - 12.dp.toPx(), y), strokeWidth = 1.dp.toPx())
            }
            if (frame == null) return@Canvas
            val halo = still != null
            if (SwingOverlayKind.WALL_LINE in visible) wall(overlay, halo, measurer)
            if (SwingOverlayKind.ADDRESS_LINE in visible) addressLine(overlay, halo, measurer)
            if (SwingOverlayKind.HAND_PATH in visible) handPath(overlay, frame, halo)
            if (SwingOverlayKind.SKELETON in visible) skeleton(frame, halo)
            if (SwingOverlayKind.HIP_SHIFT_ARROW in visible && (phase == SwingKeyframePhase.IMPACT || phase == SwingKeyframePhase.FINISH)) hipShift(overlay, hipShiftLabel, halo, measurer)
            if (SwingOverlayKind.TURN_ANGLES in visible && phase == SwingKeyframePhase.TOP) turnAngles(overlay, frame, halo, measurer)
        }
    }
}

private fun DrawScope.pt(p: NormalizedPoint) = Offset((p.x * size.width).toFloat(), (p.y * size.height).toFloat())

/** Ink with a thin paper halo so it stays readable over a photo. */
private fun DrawScope.ink(path: Path, color: Color, width: Float, halo: Boolean, dash: FloatArray? = null) {
    val effect = dash?.let { PathEffect.dashPathEffect(it) }
    if (halo) drawPath(path, YardageColors.Sheet.copy(alpha = 0.85f), style = Stroke(width + 2.dp.toPx(), pathEffect = effect))
    drawPath(path, color, style = Stroke(width, pathEffect = effect))
}

private fun DrawScope.label(measurer: TextMeasurer, text: String, color: Color, at: Offset, anchorX: Float, anchorY: Float) {
    val layout = measurer.measure(text, TextStyle(color = color, fontSize = 11.sp, fontWeight = FontWeight.SemiBold))
    val w = layout.size.width.toFloat()
    val h = layout.size.height.toFloat()
    val pad = 4.dp.toPx()
    val x = (at.x - anchorX * w).coerceIn(pad, maxOf(pad, size.width - w - pad))
    val y = (at.y - anchorY * h).coerceIn(pad, maxOf(pad, size.height - h - pad))
    drawRoundRect(YardageColors.Sheet.copy(alpha = 0.92f), Offset(x - 3.dp.toPx(), y - 1.dp.toPx()), Size(w + 6.dp.toPx(), h + 2.dp.toPx()), androidx.compose.ui.geometry.CornerRadius(3.dp.toPx()))
    drawText(layout, topLeft = Offset(x, y))
}

private fun DrawScope.vertical(x: Double): Path = Path().apply {
    val px = (x * size.width).toFloat()
    moveTo(px, size.height * 0.22f)
    lineTo(px, size.height * 0.95f)
}

private fun DrawScope.wall(overlay: SwingOverlayGeometry?, halo: Boolean, m: TextMeasurer) {
    val x = overlay?.wallLineX ?: return
    ink(vertical(x), YardageColors.Booked, 2.dp.toPx(), halo, floatArrayOf(6.dp.toPx(), 4.dp.toPx()))
    label(m, "WALL", YardageColors.Booked, Offset((x * size.width).toFloat() - 4.dp.toPx(), size.height * 0.22f), 1f, 1f)
}

private fun DrawScope.addressLine(overlay: SwingOverlayGeometry?, halo: Boolean, m: TextMeasurer) {
    val x = overlay?.addressLineX ?: return
    ink(vertical(x), YardageColors.Arrived, 1.5f.dp.toPx(), halo)
    label(m, "ADDRESS LINE", YardageColors.Arrived, Offset((x * size.width).toFloat() + 4.dp.toPx(), size.height * 0.22f), 0f, 1f)
}

private fun DrawScope.handPath(overlay: SwingOverlayGeometry?, frame: SwingPoseFrame, halo: Boolean) {
    val points = overlay?.handPath ?: return
    if (points.size < 2) return
    val path = Path().apply {
        val first = pt(points[0]); moveTo(first.x, first.y)
        for (p in points.drop(1)) { val o = pt(p); lineTo(o.x, o.y) }
    }
    ink(path, YardageColors.QuietInk, 1.dp.toPx(), halo, floatArrayOf(3.dp.toPx(), 3.dp.toPx()))
    frame.hands?.let { drawCircle(YardageColors.Ink, 5.dp.toPx(), pt(it), style = Stroke(1.5f.dp.toPx())) }
}

private fun DrawScope.skeleton(frame: SwingPoseFrame, halo: Boolean) {
    val bones = Path()
    for ((a, b) in SwingJoint.skeletonBones) {
        val pa = frame[a] ?: continue
        val pb = frame[b] ?: continue
        val oa = pt(pa); val ob = pt(pb)
        bones.moveTo(oa.x, oa.y); bones.lineTo(ob.x, ob.y)
    }
    val nose = frame.head
    val shoulders = frame.shoulderCenter
    if (nose != null && shoulders != null) {
        val s = pt(shoulders); val n = pt(nose)
        bones.moveTo(s.x, s.y); bones.lineTo(n.x, n.y)
    }
    ink(bones, YardageColors.Ink, 1.5f.dp.toPx(), halo)
    for (joint in SwingJoint.entries) {
        val p = frame[joint] ?: continue
        val c = pt(p)
        val r = if (joint == SwingJoint.NOSE) size.height * 0.022f else 2.5f.dp.toPx()
        drawCircle(YardageColors.Sheet, r, c)
        drawCircle(YardageColors.Ink, r, c, style = Stroke(1.2f.dp.toPx()))
    }
}

private fun DrawScope.hipShift(overlay: SwingOverlayGeometry?, text: String?, halo: Boolean, m: TextMeasurer) {
    val from = overlay?.hipCenterAtAddress ?: return
    val to = overlay.hipCenterAtImpact ?: return
    val start = pt(NormalizedPoint(from.x, from.y))
    val end = Offset((to.x * size.width).toFloat(), start.y)
    if (abs(end.x - start.x) <= 2f) return
    val dir = if (end.x > start.x) 1f else -1f
    val head = 6.dp.toPx()
    val arrow = Path().apply {
        moveTo(start.x, start.y); lineTo(end.x, end.y)
        moveTo(end.x, end.y); lineTo(end.x - dir * head, end.y - head * 0.7f)
        moveTo(end.x, end.y); lineTo(end.x - dir * head, end.y + head * 0.7f)
    }
    ink(arrow, YardageColors.Now, 2.dp.toPx(), halo)
    if (text != null) label(m, text, YardageColors.Now, Offset((start.x + end.x) / 2, start.y + 8.dp.toPx()), 0.5f, 0f)
}

private fun DrawScope.turnAngles(overlay: SwingOverlayGeometry?, frame: SwingPoseFrame, halo: Boolean, m: TextMeasurer) {
    val shoulderDeg = overlay?.shoulderTurnDegrees
    val ls = frame.leftShoulder; val rs = frame.rightShoulder
    if (ls != null && rs != null && shoulderDeg != null) {
        val line = Path().apply { val a = pt(ls); val b = pt(rs); moveTo(a.x, a.y); lineTo(b.x, b.y) }
        ink(line, YardageColors.Booked, 2.dp.toPx(), halo)
        val anchor = pt(NormalizedPoint(maxOf(ls.x, rs.x), minOf(ls.y, rs.y)))
        label(m, "Shoulders ${shoulderDeg.roundToInt()}°", YardageColors.Booked, Offset(anchor.x + 8.dp.toPx(), anchor.y - 6.dp.toPx()), 0f, 1f)
    }
    val hipDeg = overlay?.hipTurnDegrees
    val lh = frame.leftHip; val rh = frame.rightHip
    if (lh != null && rh != null && hipDeg != null) {
        val line = Path().apply { val a = pt(lh); val b = pt(rh); moveTo(a.x, a.y); lineTo(b.x, b.y) }
        ink(line, YardageColors.Booked, 2.dp.toPx(), halo)
        val anchor = pt(NormalizedPoint(maxOf(lh.x, rh.x), maxOf(lh.y, rh.y)))
        label(m, "Hips ${hipDeg.roundToInt()}°", YardageColors.Booked, Offset(anchor.x + 8.dp.toPx(), anchor.y + 6.dp.toPx()), 0f, 0f)
    }
}
