package com.openscaffoldlabs.spokanegolf.ui.screens

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openscaffoldlabs.spokanegolf.core.WindCondition
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.Rule
import com.openscaffoldlabs.spokanegolf.ui.components.YbButton
import com.openscaffoldlabs.spokanegolf.ui.components.YbCard
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Plays Like wind adjustment: drag the compass handle to set wind direction (Reset returns to the default),
 * slide to set wind speed, and read Actual Distance, Plays Like and the Club Recommendation as they change.
 * Never shown in Competition Mode. Matches the iPhone's Play wind screen.
 */
@Composable
fun PlayWindAdjust(
    wind: WindCondition,
    onWindChange: (WindCondition) -> Unit,
    actualYards: Int,
    playsLikeYards: Int,
    clubCode: String?,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier.fillMaxWidth().verticalScroll(rememberScrollState()).testTag("play.wind.screen"),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Row(Modifier.fillMaxWidth().padding(top = 4.dp), verticalAlignment = Alignment.Top) {
            Stat("Actual Distance", "$actualYards", "Yds", "play.wind.actual", Modifier.weight(1f))
            Column(Modifier.weight(1.2f).testTag("play.wind.playsLike"), horizontalAlignment = Alignment.CenterHorizontally) {
                Text("Plays Like", fontWeight = FontWeight.SemiBold, color = YardageColors.QuietInk)
                Row(verticalAlignment = Alignment.Bottom) {
                    Text("$playsLikeYards", fontSize = 48.sp, fontWeight = FontWeight.Bold, color = YardageColors.Ink)
                    Text(" Yds", fontWeight = FontWeight.SemiBold, color = YardageColors.QuietInk)
                }
            }
            Stat("Club Recommendation", clubCode ?: "—", null, "play.wind.club", Modifier.weight(1f))
        }

        YbCard {
            Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("Adjust Wind Direction", fontWeight = FontWeight.SemiBold, color = YardageColors.Ink)
                    Spacer(Modifier.weight(1f))
                    YbOutlineButton("Reset", { onWindChange(WindCondition.GENTLE_DEFAULT) }, Modifier.testTag("play.wind.reset"))
                }
                WindCompass(wind.normalizedDirectionDegrees) { onWindChange(WindCondition(wind.speedMph, it)) }

                Text("Adjust Wind Speed", fontWeight = FontWeight.SemiBold, color = YardageColors.Ink)
                Row(Modifier.fillMaxWidth().heightIn(min = 44.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Slider(
                        value = wind.speedMph.coerceIn(0, 30).toFloat(),
                        onValueChange = { onWindChange(WindCondition(it.roundToInt(), wind.directionDegrees)) },
                        valueRange = 0f..30f,
                        steps = 29,
                        colors = SliderDefaults.colors(thumbColor = YardageColors.Booked, activeTrackColor = YardageColors.Booked),
                        modifier = Modifier.weight(1f).testTag("play.wind.speed")
                            .semantics { contentDescription = "Adjust wind speed, ${wind.speedMph} miles per hour" },
                    )
                    Quiet("30+")
                }

                Rule()

                val delta = playsLikeYards - actualYards
                Row(
                    Modifier.fillMaxWidth().testTag("play.wind.conditions"),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Text("Current Conditions", fontWeight = FontWeight.SemiBold, color = YardageColors.Ink)
                    Spacer(Modifier.weight(1f))
                    Text("${wind.speedMph} mph", fontWeight = FontWeight.Bold, color = YardageColors.Ink)
                    Text("↑", fontSize = 18.sp, color = YardageColors.Ink)
                    Text(wind.directionLabel, fontWeight = FontWeight.SemiBold, color = YardageColors.Ink)
                    Text("${if (delta > 0) "+" else ""}$delta yds", fontWeight = FontWeight.Bold, color = YardageColors.Ink)
                }
            }
        }

        YbButton("Back to Hole", onBack, Modifier.fillMaxWidth().testTag("play.wind.back"))
    }
}

@Composable
private fun Stat(label: String, value: String, suffix: String?, tag: String, modifier: Modifier) {
    Column(modifier.testTag(tag), horizontalAlignment = Alignment.CenterHorizontally) {
        Quiet(label)
        Row(verticalAlignment = Alignment.Bottom) {
            Text(value, fontSize = 24.sp, fontWeight = FontWeight.Bold, color = YardageColors.Ink)
            if (suffix != null) Quiet(" $suffix")
        }
    }
}

/** Compass with the hole playing up the screen, and a draggable handle showing where the wind comes from. */
@Composable
private fun WindCompass(directionDegrees: Double, onDirection: (Double) -> Unit) {
    Canvas(
        Modifier.fillMaxWidth().height(250.dp).testTag("play.wind.compass")
            .semantics { contentDescription = "Wind direction compass, ${directionDegrees.roundToInt()} degrees" }
            .pointerInput(Unit) {
                fun angle(p: Offset): Double {
                    val cx = size.width / 2.0
                    val cy = size.height / 2.0
                    val deg = Math.toDegrees(atan2(p.x - cx, cy - p.y))
                    return ((deg % 360.0) + 360.0) % 360.0
                }
                detectDragGestures(onDragStart = { onDirection(angle(it)) }) { change, _ -> onDirection(angle(change.position)) }
            },
    ) {
        val centre = Offset(size.width / 2, size.height / 2)
        val radius = minOf(size.width, size.height) / 2 - 28 * density
        drawCircle(YardageColors.Sheet, radius, centre)
        drawCircle(YardageColors.Rule, radius, centre, style = Stroke(1.5f * density))
        for (i in 0 until 8) {
            val a = Math.toRadians(i * 45.0)
            val outer = Offset(centre.x + (radius * sin(a)).toFloat(), centre.y - (radius * cos(a)).toFloat())
            val inner = Offset(centre.x + (radius * 0.9 * sin(a)).toFloat(), centre.y - (radius * 0.9 * cos(a)).toFloat())
            drawLine(YardageColors.QuietInk, inner, outer, 1.5f * density)
        }
        // Hole direction: plays up the screen.
        drawLine(YardageColors.Arrived, Offset(centre.x, centre.y + radius * 0.55f), Offset(centre.x, centre.y - radius * 0.55f), 2 * density)
        val tipY = centre.y - radius * 0.55f
        val hole = Path().apply {
            moveTo(centre.x, tipY - 8 * density)
            lineTo(centre.x - 6 * density, tipY + 2 * density)
            lineTo(centre.x + 6 * density, tipY + 2 * density)
            close()
        }
        drawPath(hole, YardageColors.Arrived)
        // Wind arrow from the edge toward the centre, pointing the way the wind blows.
        val rad = Math.toRadians(directionDegrees)
        val from = Offset(centre.x + (radius * sin(rad)).toFloat(), centre.y - (radius * cos(rad)).toFloat())
        val to = Offset(centre.x - (radius * 0.35 * sin(rad)).toFloat(), centre.y + (radius * 0.35 * cos(rad)).toFloat())
        drawLine(YardageColors.Booked, from, to, 3 * density)
        drawCircle(YardageColors.Booked, 16 * density, from)
        drawCircle(YardageColors.Sheet, 16 * density, from, style = Stroke(2 * density))
    }
}
