package com.openscaffoldlabs.spokanegolf.swing

import android.graphics.Bitmap
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openscaffoldlabs.spokanegolf.core.swing.NormalizedPoint
import com.openscaffoldlabs.spokanegolf.core.swing.SwingComparisonPath
import com.openscaffoldlabs.spokanegolf.core.swing.SwingJoint
import com.openscaffoldlabs.spokanegolf.core.swing.SwingKeyframePhase
import com.openscaffoldlabs.spokanegolf.core.swing.SwingKeyframes
import com.openscaffoldlabs.spokanegolf.core.swing.SwingOverlayGeometry
import com.openscaffoldlabs.spokanegolf.core.swing.SwingOverlayKind
import com.openscaffoldlabs.spokanegolf.core.swing.SwingOverlayMath
import com.openscaffoldlabs.spokanegolf.core.swing.SwingPathMarker
import com.openscaffoldlabs.spokanegolf.core.swing.SwingPlaneLine
import com.openscaffoldlabs.spokanegolf.core.swing.SwingPoseFrame
import com.openscaffoldlabs.spokanegolf.core.swing.SwingSplitHandPath
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.roundToInt

/**
 * Technical ink marks drawn over one keyframe or a playing swing video: the golfer's still (or plain sheet, or
 * transparent over live video), pose skeleton, smooth split backswing/downswing hand path with key-position labels,
 * down-the-line swing plane, optional comparison hand path, address line, hip-shift arrow, wall cue and turn angles.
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
    keyframes: SwingKeyframes? = null,
    splitHandPathOverride: SwingSplitHandPath? = null,
    swingPlaneOverride: SwingPlaneLine? = null,
    comparison: SwingComparisonPath? = null,
    isOverVideo: Boolean = false,
) {
    val measurer = rememberTextMeasurer()
    val effectivePlane = overlay?.swingPlane ?: swingPlaneOverride
    val effectiveSplit = splitHandPathOverride ?: if (overlay != null && keyframes != null && overlay.handPath.isNotEmpty()) {
        SwingOverlayMath.splitHandPath(overlay.handPath, keyframes)
    } else null

    val marks = SwingOverlayKind.entries.filter { kind ->
        kind in visible && (kind != SwingOverlayKind.SWING_PLANE || effectivePlane != null)
    }.joinToString(", ") { it.title }.ifEmpty { "none" }
    val compareDesc = comparison?.let { " Comparing with ${it.label}." } ?: ""

    Box(modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Canvas(
            Modifier
                .then(if (isOverVideo) Modifier.fillMaxSize() else
                    Modifier.heightIn(max = 460.dp).aspectRatio(aspectRatio.toFloat().coerceIn(0.3f, 3f)))
                .clip(RoundedCornerShape(8.dp))
                .border(1.dp, YardageColors.Rule, RoundedCornerShape(8.dp))
                .semantics { contentDescription = "${if (phase == SwingKeyframePhase.IMPACT) "Return" else phase.title} keyframe. Marks shown: $marks.$compareDesc" },
        ) {
            if (!isOverVideo) {
                drawRect(YardageColors.Sheet)
                if (still != null) {
                    drawImage(still.asImageBitmap(), dstSize = IntSize(size.width.roundToInt(), size.height.roundToInt()))
                } else {
                    val y = size.height * 0.92f
                    drawLine(YardageColors.Rule, Offset(12.dp.toPx(), y), Offset(size.width - 12.dp.toPx(), y), strokeWidth = 1.dp.toPx())
                }
            }
            if (frame == null) return@Canvas
            val halo = still != null || isOverVideo
            if (SwingOverlayKind.WALL_LINE in visible) wall(overlay, halo, measurer)
            if (SwingOverlayKind.ADDRESS_LINE in visible) addressLine(overlay, halo, measurer)
            if (SwingOverlayKind.SWING_PLANE in visible) swingPlane(effectivePlane, halo, measurer)
            if (SwingOverlayKind.HAND_PATH in visible) {
                if (comparison != null) comparisonHandPath(comparison, halo)
                handPath(effectiveSplit, frame, halo)
            }
            if (SwingOverlayKind.SKELETON in visible) skeleton(frame, halo)
            if (SwingOverlayKind.HAND_PATH in visible && effectiveSplit != null) {
                drawKeyPositionMarkers(
                effectiveSplit.markers, phase, isOverVideo, halo, measurer,
                frame = frame,
                split = effectiveSplit,
                comparison = comparison,
                plane = if (SwingOverlayKind.SWING_PLANE in visible) effectivePlane else null,
            )
            }
            if (SwingOverlayKind.HIP_SHIFT_ARROW in visible && (phase == SwingKeyframePhase.IMPACT || phase == SwingKeyframePhase.FINISH)) {
                hipShift(overlay, hipShiftLabel, halo, measurer)
            }
            if (SwingOverlayKind.TURN_ANGLES in visible && phase == SwingKeyframePhase.TOP) {
                turnAngles(overlay, frame, halo, measurer)
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SwingOverlayLegend(
    showHandPath: Boolean,
    showSwingPlane: Boolean,
    comparisonLabel: String?,
    onClearComparison: (() -> Unit)? = null,
) {
    if (!showHandPath && !showSwingPlane && comparisonLabel == null) return
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            if (showHandPath) {
                LegendItem(YardageColors.Booked, dashed = false, text = "Backswing")
                LegendItem(YardageColors.Ink, dashed = false, text = "Downswing")
            }
            if (showSwingPlane) {
                LegendItem(YardageColors.Arrived, dashed = true, text = "Hands-shoulders plane")
            }
        }
        if (comparisonLabel != null) {
            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                LegendItem(YardageColors.QuietInk, dashed = true, text = "Compare: $comparisonLabel (aligned at Address)", modifier = Modifier.weight(1f))
                if (onClearComparison != null) {
                    Spacer(Modifier.width(8.dp))
                    Box(
                        Modifier
                            .defaultMinSize(minWidth = 48.dp, minHeight = 48.dp)
                            .clickable(onClick = onClearComparison)
                            .padding(horizontal = 8.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            "Clear",
                            style = MaterialTheme.typography.labelMedium,
                            fontWeight = FontWeight.SemiBold,
                            color = YardageColors.Booked,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun LegendItem(color: Color, dashed: Boolean, text: String, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Canvas(Modifier.width(16.dp).height(8.dp)) {
            val effect = if (dashed) PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx())) else null
            drawLine(
                color = color,
                start = Offset(0f, size.height / 2f),
                end = Offset(size.width, size.height / 2f),
                strokeWidth = 2.2f.dp.toPx(),
                cap = StrokeCap.Round,
                pathEffect = effect,
            )
        }
        Text(
            text,
            style = MaterialTheme.typography.bodySmall,
            color = YardageColors.QuietInk,
        )
    }
}

private fun DrawScope.pt(p: NormalizedPoint) = Offset((p.x * size.width).toFloat(), (p.y * size.height).toFloat())

private fun DrawScope.smoothPath(points: List<NormalizedPoint>): Path {
    val segments = SwingOverlayMath.smoothCurve(points)
    val path = Path()
    val first = segments.firstOrNull() ?: return path
    val s = pt(first.start)
    path.moveTo(s.x, s.y)
    for (seg in segments) {
        val c1 = pt(seg.control1)
        val c2 = pt(seg.control2)
        val end = pt(seg.end)
        path.cubicTo(c1.x, c1.y, c2.x, c2.y, end.x, end.y)
    }
    return path
}

/** Ink with a thin paper halo so it stays readable over a photo or playing video. */
private fun DrawScope.ink(
    path: Path,
    color: Color,
    width: Float,
    halo: Boolean,
    dash: FloatArray? = null,
    forceHalo: Boolean = false,
) {
    val effect = dash?.let { PathEffect.dashPathEffect(it) }
    if (halo || forceHalo) {
        val alpha = if (halo) 0.88f else 0.72f
        drawPath(
            path,
            YardageColors.Sheet.copy(alpha = alpha),
            style = Stroke(width + 2.4f.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round, pathEffect = effect),
        )
    }
    drawPath(path, color, style = Stroke(width, cap = StrokeCap.Round, join = StrokeJoin.Round, pathEffect = effect))
}

private fun DrawScope.label(measurer: TextMeasurer, text: String, color: Color, at: Offset, anchorX: Float, anchorY: Float) {
    val layout = measurer.measure(text, TextStyle(color = color, fontSize = 11.sp, fontWeight = FontWeight.SemiBold))
    val w = layout.size.width.toFloat()
    val h = layout.size.height.toFloat()
    val pad = 4.dp.toPx()
    val x = (at.x - anchorX * w).coerceIn(pad, maxOf(pad, size.width - w - pad))
    val y = (at.y - anchorY * h).coerceIn(pad, maxOf(pad, size.height - h - pad))
    drawRoundRect(
        YardageColors.Sheet.copy(alpha = 0.92f),
        Offset(x - 3.dp.toPx(), y - 1.dp.toPx()),
        Size(w + 6.dp.toPx(), h + 2.dp.toPx()),
        CornerRadius(3.dp.toPx()),
    )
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

private fun DrawScope.swingPlane(plane: SwingPlaneLine?, halo: Boolean, m: TextMeasurer) {
    if (plane == null) return
    val start = pt(plane.start)
    val end = pt(plane.end)
    val line = Path().apply { moveTo(start.x, start.y); lineTo(end.x, end.y) }
    ink(line, YardageColors.Arrived, 1.75f.dp.toPx(), halo, floatArrayOf(8.dp.toPx(), 5.dp.toPx()))

    val shoulder = pt(plane.through)
    drawCircle(YardageColors.Sheet, 3.5f.dp.toPx(), shoulder)
    drawCircle(YardageColors.Arrived, 3.5f.dp.toPx(), shoulder, style = Stroke(1.4f.dp.toPx()))

    val anchorX = if (end.x > size.width / 2f) 1f else 0f
    label(m, plane.label, YardageColors.Arrived, Offset(end.x, end.y - 4.dp.toPx()), anchorX, 1f)
}

private fun DrawScope.comparisonHandPath(comparison: SwingComparisonPath, halo: Boolean) {
    val dash = floatArrayOf(6.dp.toPx(), 4.dp.toPx())
    if (comparison.backswing.size > 1) {
        ink(smoothPath(comparison.backswing), YardageColors.Booked.copy(alpha = 0.8f), 2.25f.dp.toPx(), halo, dash)
    }
    if (comparison.downswing.size > 1) {
        ink(smoothPath(comparison.downswing), YardageColors.Ink.copy(alpha = 0.7f), 2.25f.dp.toPx(), halo, dash)
    }
    for (marker in comparison.markers) {
        if (marker.phase != SwingKeyframePhase.TOP && marker.phase != SwingKeyframePhase.FINISH) continue
        val c = pt(marker.point)
        val color = if (marker.phase == SwingKeyframePhase.TOP) YardageColors.Booked.copy(alpha = 0.6f) else YardageColors.QuietInk
        drawCircle(YardageColors.Sheet, 2.5f.dp.toPx(), c)
        drawCircle(color, 2.5f.dp.toPx(), c, style = Stroke(1.2f.dp.toPx()))
    }
}

private fun DrawScope.handPath(
    split: SwingSplitHandPath?,
    frame: SwingPoseFrame,
    halo: Boolean,
) {
    if (split == null) return
    if (split.backswing.size > 1) {
        ink(smoothPath(split.backswing), YardageColors.Booked, 2.5f.dp.toPx(), halo, forceHalo = true)
    }
    if (split.downswing.size > 1) {
        ink(smoothPath(split.downswing), YardageColors.Ink, 2.5f.dp.toPx(), halo, forceHalo = true)
    }

    frame.hands?.let {
        val c = pt(it)
        if (halo) drawCircle(YardageColors.Sheet.copy(alpha = 0.9f), 5.5f.dp.toPx(), c, style = Stroke(3.5f.dp.toPx()))
        drawCircle(YardageColors.Ink, 5.5f.dp.toPx(), c, style = Stroke(1.8f.dp.toPx()))
    }
}

private fun DrawScope.drawKeyPositionMarkers(
    markers: List<SwingPathMarker>,
    selectedPhase: SwingKeyframePhase,
    isOverVideo: Boolean,
    halo: Boolean,
    m: TextMeasurer,
    frame: SwingPoseFrame?,
    split: SwingSplitHandPath?,
    comparison: SwingComparisonPath?,
    plane: SwingPlaneLine?,
) {
    if (markers.isEmpty() || size.width <= 1f || size.height <= 1f) return
    val layouts = HashMap<SwingKeyframePhase, TextLayoutResult>()
    val sizes = HashMap<SwingKeyframePhase, NormalizedPoint>()
    val padX = 4.dp.toPx()
    val padY = 2.dp.toPx()

    for (marker in markers) {
        val color = markerColor(marker.phase)
        val layout = m.measure(if (marker.phase == SwingKeyframePhase.IMPACT) "Return" else marker.phase.title, TextStyle(color = color, fontSize = 10.sp, fontWeight = FontWeight.SemiBold))
        layouts[marker.phase] = layout
        sizes[marker.phase] = NormalizedPoint(
            ((layout.size.width + padX * 2) / size.width).toDouble(),
            ((layout.size.height + padY * 2) / size.height).toDouble(),
        )
    }

    val obstacles = SwingOverlayMath.labelObstacles(frame, split, comparison, plane)
    val placed = SwingOverlayMath.layoutMarkerLabels(markers, sizes, margin = 0.02, obstacles = obstacles)
    for (item in placed) {
        val dotCenter = pt(item.anchor)
        val color = markerColor(item.phase)
        val isSelected = !isOverVideo && item.phase == selectedPhase
        val radius = if (isSelected) 4.5f.dp.toPx() else 3.2f.dp.toPx()

        val bx = (item.rect.x * size.width).toFloat()
        val by = (item.rect.y * size.height).toFloat()
        val bw = (item.rect.width * size.width).toFloat()
        val bh = (item.rect.height * size.height).toFloat()

        val nearestX = dotCenter.x.coerceIn(bx, bx + bw)
        val nearestY = dotCenter.y.coerceIn(by, by + bh)
        if (hypot((nearestX - dotCenter.x).toDouble(), (nearestY - dotCenter.y).toDouble()) > radius + 2.dp.toPx()) {
            val leader = Path().apply { moveTo(dotCenter.x, dotCenter.y); lineTo(nearestX, nearestY) }
            ink(leader, color.copy(alpha = 0.65f), 1.dp.toPx(), halo)
        }

        drawCircle(if (isSelected) color else YardageColors.Sheet, radius, dotCenter)
        drawCircle(color, radius, dotCenter, style = Stroke(1.8f.dp.toPx()))

        drawRoundRect(
            YardageColors.Sheet.copy(alpha = 0.94f),
            Offset(bx, by),
            Size(bw, bh),
            CornerRadius(3.dp.toPx()),
        )
        drawRoundRect(
            if (isSelected) color else YardageColors.Rule,
            Offset(bx, by),
            Size(bw, bh),
            CornerRadius(3.dp.toPx()),
            style = Stroke(if (isSelected) 1.2f.dp.toPx() else 0.8f.dp.toPx()),
        )
        layouts[item.phase]?.let { layout ->
            drawText(layout, topLeft = Offset(bx + padX, by + padY))
        }
    }
}

private fun markerColor(phase: SwingKeyframePhase): Color = when (phase) {
    SwingKeyframePhase.ADDRESS, SwingKeyframePhase.TOP -> YardageColors.Booked
    SwingKeyframePhase.IMPACT, SwingKeyframePhase.FINISH -> YardageColors.Ink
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
