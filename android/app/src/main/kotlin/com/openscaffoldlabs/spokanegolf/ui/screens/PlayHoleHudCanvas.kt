package com.openscaffoldlabs.spokanegolf.ui.screens

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openscaffoldlabs.spokanegolf.core.HoleShotPlan
import com.openscaffoldlabs.spokanegolf.core.NormalizedHolePoint
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import kotlin.math.abs
import kotlin.math.roundToInt

/** Solid HUD colors: matte carbon and white, no blur or translucent glass. */
object PlayHudColors {
    val Carbon = Color(0xFF1A1A1A)
    val CarbonBorder = Color(0x2EFFFFFF)
    val CardWhite = Color(0xFFFFFFFF)
    val HudBlue = Color(0xFF5CABFF)
    val MutedLight = Color(0xB8FFFFFF)

    val DeepRough = Color(0xFF2E4D33)
    val OuterRough = Color(0xFF3D6340)
    val Fairway = Color(0xFF548A4F)
    val FairwayStripe = Color(0xFF5E9657)
    val GreenSurface = Color(0xFF6EB061)
    val GreenCollar = Color(0xFF4D804A)
    val BunkerSand = Color(0xFFE3D9BD)
    val BunkerEdge = Color(0xFFBAAD8F)
    val TreeCanopy = Color(0xFF213B26)
    val CartPath = Color(0x73BFBDB3)
    val Water = Color(0xFF265E8A)
}

/** Full-bleed drawn hole used when there is no satellite survey (offline, Competition Mode, or the Sketch toggle). */
@Composable
fun StylizedHoleCanvas(holeNumber: Int, par: Int, lengthYards: Int, modifier: Modifier = Modifier) {
    Canvas(
        modifier.fillMaxSize().testTag("play.hud.stylizedCanvas")
            .semantics { contentDescription = "Hole $holeNumber, par $par, $lengthYards yards" },
    ) {
        val w = size.width
        val h = size.height
        if (w < 10f || h < 10f) return@Canvas
        drawRect(PlayHudColors.DeepRough)
        val contour = Color.White.copy(alpha = 0.06f)
        for (i in 0 until 7) {
            val insetX = i * w * 0.06f
            val insetY = i * h * 0.05f
            drawOval(contour, topLeft = Offset(-w * 0.15f + insetX, h * 0.06f + insetY),
                size = Size(w * 1.3f - insetX * 2f, h * 0.9f - insetY * 1.4f), style = Stroke(width = 1.dp.toPx()))
        }
        val bendSign = if (holeNumber % 2 == 0) 1f else -1f
        val bendAmount = if (par == 3) 0f else (if (holeNumber % 3 == 0) 0.075f else 0.045f) * bendSign
        val teePt = Offset(w * NormalizedHolePoint.DEFAULT_TEE.x.toFloat(), h * NormalizedHolePoint.DEFAULT_TEE.y.toFloat())
        val greenPt = Offset(w * NormalizedHolePoint.DEFAULT_GREEN.x.toFloat(), h * NormalizedHolePoint.DEFAULT_GREEN.y.toFloat())
        val midX = w * (0.50f + bendAmount)
        val midY = h * 0.52f

        val cart = Path().apply { moveTo(w * 0.18f, h * 0.94f); quadraticTo(w * 0.14f, h * 0.50f, w * 0.24f, h * 0.08f) }
        drawPath(cart, PlayHudColors.CartPath, style = Stroke(width = 5.dp.toPx(), cap = StrokeCap.Round))

        val outer = Path().apply {
            moveTo(teePt.x - w * 0.18f, teePt.y + h * 0.06f)
            quadraticTo(midX - w * 0.28f, midY, greenPt.x - w * 0.22f, greenPt.y - h * 0.08f)
            lineTo(greenPt.x + w * 0.22f, greenPt.y - h * 0.08f)
            quadraticTo(midX + w * 0.28f, midY, teePt.x + w * 0.18f, teePt.y + h * 0.06f)
            close()
        }
        drawPath(outer, PlayHudColors.OuterRough)

        val fw = w * if (par == 3) 0.085f else 0.115f
        val fairway = Path().apply {
            moveTo(teePt.x - fw * 0.65f, teePt.y - h * 0.04f)
            quadraticTo(midX - fw * 1.15f, midY, greenPt.x - fw * 0.85f, greenPt.y + h * 0.05f)
            lineTo(greenPt.x + fw * 0.85f, greenPt.y + h * 0.05f)
            quadraticTo(midX + fw * 1.15f, midY, teePt.x + fw * 0.65f, teePt.y - h * 0.04f)
            close()
        }
        drawPath(fairway, PlayHudColors.Fairway)
        clipPath(fairway) {
            val stripe = 18.dp.toPx()
            var y = greenPt.y
            var idx = 0
            while (y < teePt.y) {
                if (idx % 2 == 0) drawRect(PlayHudColors.FairwayStripe.copy(alpha = 0.45f), topLeft = Offset(0f, y), size = Size(w, stripe))
                y += stripe
                idx++
            }
        }
        drawPath(fairway, Color.White.copy(alpha = 0.28f), style = Stroke(width = 1.dp.toPx()))

        if (holeNumber % 4 == 0) {
            drawOval(PlayHudColors.Water, topLeft = Offset(w * 0.62f, h * 0.44f), size = Size(w * 0.24f, h * 0.14f))
            drawOval(Color(0xB373BFFF), topLeft = Offset(w * 0.62f, h * 0.44f), size = Size(w * 0.24f, h * 0.14f), style = Stroke(width = 1.2.dp.toPx()))
        }

        val minDim = minOf(w, h)
        val trees = listOf(
            Triple(0.08f, 0.22f, 0.085f), Triple(0.12f, 0.36f, 0.075f), Triple(0.07f, 0.56f, 0.09f), Triple(0.11f, 0.72f, 0.08f),
            Triple(0.89f, 0.28f, 0.09f), Triple(0.85f, 0.44f, 0.08f), Triple(0.91f, 0.62f, 0.085f), Triple(0.84f, 0.77f, 0.075f),
            Triple(0.30f, 0.12f, 0.07f), Triple(0.72f, 0.14f, 0.08f),
        )
        for ((tx, ty, tr) in trees) drawCircle(PlayHudColors.TreeCanopy.copy(alpha = 0.78f), radius = minDim * tr, center = Offset(w * tx, h * ty))

        val bunkers = listOf(
            Offset(greenPt.x - w * 0.135f, greenPt.y + h * 0.005f) to Size(w * 0.075f, h * 0.032f),
            Offset(greenPt.x + w * 0.068f, greenPt.y - h * 0.025f) to Size(w * 0.068f, h * 0.028f),
            Offset(midX - w * 0.145f * bendSign, midY - h * 0.02f) to Size(w * 0.065f, h * 0.035f),
        )
        for ((tl, sz) in bunkers) {
            drawOval(PlayHudColors.BunkerSand, topLeft = tl, size = sz)
            drawOval(PlayHudColors.BunkerEdge, topLeft = tl, size = sz, style = Stroke(width = 1.2.dp.toPx()))
        }

        val pxPerYard = abs(teePt.y - greenPt.y) / maxOf(lengthYards, 1).toFloat()
        val dash = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 4.dp.toPx()))
        for (arcYards in listOf(100, 150, 200)) {
            if (arcYards < lengthYards - 30) {
                val r = arcYards * pxPerYard
                drawArc(Color.White.copy(alpha = 0.32f), startAngle = 62f, sweepAngle = 56f, useCenter = false,
                    topLeft = Offset(greenPt.x - r, greenPt.y - r), size = Size(r * 2f, r * 2f),
                    style = Stroke(width = 1.dp.toPx(), pathEffect = dash))
            }
        }

        drawOval(PlayHudColors.GreenCollar, topLeft = Offset(greenPt.x - w * 0.078f, greenPt.y - h * 0.046f), size = Size(w * 0.156f, h * 0.092f))
        drawOval(PlayHudColors.GreenSurface, topLeft = Offset(greenPt.x - w * 0.062f, greenPt.y - h * 0.036f), size = Size(w * 0.124f, h * 0.072f))
        drawOval(Color.White.copy(alpha = 0.55f), topLeft = Offset(greenPt.x - w * 0.062f, greenPt.y - h * 0.036f),
            size = Size(w * 0.124f, h * 0.072f), style = Stroke(width = 1.4.dp.toPx()))

        val teeW = 32.dp.toPx()
        val teeH = 14.dp.toPx()
        val teeTl = Offset(teePt.x - teeW / 2f, teePt.y - teeH / 2f)
        drawRoundRect(PlayHudColors.GreenSurface, topLeft = teeTl, size = Size(teeW, teeH), cornerRadius = CornerRadius(3.dp.toPx()))
        drawRoundRect(Color.White.copy(alpha = 0.6f), topLeft = teeTl, size = Size(teeW, teeH), cornerRadius = CornerRadius(3.dp.toPx()),
            style = Stroke(width = 1.dp.toPx()))
    }
}

/** The draggable target and the two shot lines (tee to target, target to green) with their callouts. */
@Composable
fun HoleTargetOverlay(plan: HoleShotPlan, onMoveTarget: (NormalizedHolePoint) -> Unit, modifier: Modifier = Modifier) {
    val density = LocalDensity.current
    BoxWithConstraints(modifier.fillMaxSize()) {
        val wPx = with(density) { maxWidth.toPx() }
        val hPx = with(density) { maxHeight.toPx() }
        fun dp(v: Int) = with(density) { v.dp.toPx() }

        Box(
            Modifier.fillMaxSize().testTag("play.hud.targetDragLayer")
                .pointerInput(wPx, hPx) {
                    detectTapGestures { o ->
                        if (wPx > 1f && hPx > 1f) onMoveTarget(NormalizedHolePoint((o.x / wPx).toDouble(), (o.y / hPx).toDouble()).clampedToPlayableCanvas())
                    }
                }
                .pointerInput(wPx, hPx) {
                    detectDragGestures { change, _ ->
                        change.consume()
                        val p = change.position
                        if (wPx > 1f && hPx > 1f) onMoveTarget(NormalizedHolePoint((p.x / wPx).toDouble(), (p.y / hPx).toDouble()).clampedToPlayableCanvas())
                    }
                },
        )

        Canvas(Modifier.fillMaxSize()) {
            val tee = Offset(size.width * plan.tee.x.toFloat(), size.height * plan.tee.y.toFloat())
            val tgt = Offset(size.width * plan.target.x.toFloat(), size.height * plan.target.y.toFloat())
            val grn = Offset(size.width * plan.green.x.toFloat(), size.height * plan.green.y.toFloat())
            val line = Path().apply { moveTo(tee.x, tee.y); lineTo(tgt.x, tgt.y); lineTo(grn.x, grn.y) }
            drawPath(line, Color.White.copy(alpha = 0.92f), style = Stroke(width = 1.6.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
            drawCircle(Color.White, radius = 5.dp.toPx(), center = tee)
            drawCircle(PlayHudColors.Carbon, radius = 5.dp.toPx(), center = tee, style = Stroke(width = 1.5.dp.toPx()))
            drawCircle(Color.White, radius = 4.5.dp.toPx(), center = grn)
            drawCircle(PlayHudColors.Carbon, radius = 4.5.dp.toPx(), center = grn, style = Stroke(width = 1.5.dp.toPx()))
            val r = 24.dp.toPx()
            val tick = 7.dp.toPx()
            val sw = 1.6.dp.toPx()
            drawCircle(Color.White, radius = r, center = tgt, style = Stroke(width = 1.8.dp.toPx()))
            drawLine(Color.White, Offset(tgt.x, tgt.y - r), Offset(tgt.x, tgt.y - r + tick), strokeWidth = sw)
            drawLine(Color.White, Offset(tgt.x, tgt.y + r), Offset(tgt.x, tgt.y + r - tick), strokeWidth = sw)
            drawLine(Color.White, Offset(tgt.x - r, tgt.y), Offset(tgt.x - r + tick, tgt.y), strokeWidth = sw)
            drawLine(Color.White, Offset(tgt.x + r, tgt.y), Offset(tgt.x + r - tick, tgt.y), strokeWidth = sw)
            drawCircle(Color.White, radius = 3.5.dp.toPx(), center = tgt)
        }

        // Approach callout sits up and left of the target-to-green line, clear of the right rail.
        val ax = (wPx * plan.targetToGreenMidpoint.x.toFloat() - dp(150)).coerceIn(dp(10), maxOf(dp(10), wPx - dp(220)))
        val ay = (hPx * plan.targetToGreenMidpoint.y.toFloat() - dp(26)).coerceIn(dp(88), maxOf(dp(88), hPx - dp(190)))
        ApproachCalloutPill(plan, Modifier.offset { IntOffset(ax.roundToInt(), ay.roundToInt()) }.testTag("play.hud.approachCallout"))

        val tx = (wPx * plan.teeToTargetMidpoint.x.toFloat() + dp(14)).coerceIn(dp(14), maxOf(dp(14), wPx - dp(230)))
        val ty = (hPx * plan.teeToTargetMidpoint.y.toFloat() - dp(24)).coerceIn(dp(140), maxOf(dp(140), hPx - dp(130)))
        TeeShotCalloutPill(plan, Modifier.offset { IntOffset(tx.roundToInt(), ty.roundToInt()) }.testTag("play.hud.teeShotCallout"))
    }
}

@Composable
private fun ApproachCalloutPill(plan: HoleShotPlan, modifier: Modifier = Modifier) {
    Surface(modifier, shape = RoundedCornerShape(16.dp), color = PlayHudColors.CardWhite, border = BorderStroke(1.dp, YardageColors.Rule)) {
        Column(Modifier.padding(horizontal = 12.dp, vertical = 7.dp)) {
            if (plan.showsPlaysLike) Text("Plays Like", fontSize = 11.sp, color = YardageColors.QuietInk, fontWeight = FontWeight.Medium)
            Row(verticalAlignment = Alignment.CenterVertically) {
                val yards = if (plan.showsPlaysLike) (plan.targetToGreenPlaysLikeYards ?: plan.targetToGreenRawYards) else plan.targetToGreenRawYards
                Text("${yards}y", fontSize = 20.sp, fontWeight = FontWeight.Bold, color = YardageColors.Ink)
                val club = plan.recommendedClubShortCode
                if (plan.showsPlaysLike && club != null) {
                    Text("  $club ›", fontSize = 17.sp, fontWeight = FontWeight.Bold, color = YardageColors.Ink)
                }
            }
        }
    }
}

@Composable
private fun TeeShotCalloutPill(plan: HoleShotPlan, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        Box(
            Modifier.size(48.dp).background(PlayHudColors.Carbon, CircleShape).border(1.dp, PlayHudColors.CarbonBorder, CircleShape),
            contentAlignment = Alignment.Center,
        ) { Text("${plan.teeToTargetRawYards}y", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = Color.White) }
        val playsLike = plan.teeToTargetPlaysLikeYards
        if (plan.showsPlaysLike && playsLike != null) {
            Surface(Modifier.offset(x = (-8).dp), shape = RoundedCornerShape(14.dp), color = PlayHudColors.CardWhite,
                border = BorderStroke(1.dp, YardageColors.Rule)) {
                Column(Modifier.padding(start = 14.dp, end = 12.dp, top = 6.dp, bottom = 6.dp)) {
                    Text("Plays Like", fontSize = 10.sp, color = YardageColors.QuietInk, fontWeight = FontWeight.Medium)
                    Text("${playsLike}y", fontSize = 16.sp, fontWeight = FontWeight.Bold, color = YardageColors.Ink)
                }
            }
        }
    }
}

/** Small drawn green with slope bands, for the Green Maps card. */
@Composable
fun GreenContourPreviewGraphic(modifier: Modifier = Modifier) {
    Canvas(modifier) {
        val w = size.width
        val h = size.height
        val blob = Path().apply {
            moveTo(w * 0.52f, h * 0.08f)
            cubicTo(w * 0.82f, h * 0.12f, w * 0.88f, h * 0.34f, w * 0.84f, h * 0.58f)
            cubicTo(w * 0.80f, h * 0.84f, w * 0.64f, h * 0.94f, w * 0.44f, h * 0.92f)
            cubicTo(w * 0.22f, h * 0.90f, w * 0.14f, h * 0.72f, w * 0.18f, h * 0.54f)
            cubicTo(w * 0.22f, h * 0.30f, w * 0.30f, h * 0.06f, w * 0.52f, h * 0.08f)
            close()
        }
        drawPath(blob, Brush.verticalGradient(listOf(Color(0xFFD94033), Color(0xFFEBC238), Color(0xFF4DC766), Color(0xFF2E8FDB))))
        drawPath(blob, Color.White.copy(alpha = 0.65f), style = Stroke(width = 1.dp.toPx()))
        clipPath(blob) {
            for (f in listOf(0.30f, 0.52f, 0.72f)) {
                val l = Path().apply { moveTo(0f, h * f); quadraticTo(w * 0.5f, h * (f - 0.08f), w, h * (f + 0.06f)) }
                drawPath(l, Color.Black.copy(alpha = 0.32f), style = Stroke(width = 1.dp.toPx()))
            }
        }
    }
}
