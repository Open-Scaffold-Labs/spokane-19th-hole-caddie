package com.openscaffoldlabs.spokanegolf.ui.survey

import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.google.android.gms.maps.CameraUpdateFactory
import com.google.android.gms.maps.model.CameraPosition
import com.google.android.gms.maps.model.Dash
import com.google.android.gms.maps.model.Gap
import com.google.android.gms.maps.model.LatLng
import com.google.maps.android.compose.GoogleMap
import com.google.maps.android.compose.MapProperties
import com.google.maps.android.compose.MapType
import com.google.maps.android.compose.MapUiSettings
import com.google.maps.android.compose.Polygon
import com.google.maps.android.compose.Polyline
import com.google.maps.android.compose.rememberCameraPositionState
import com.openscaffoldlabs.spokanegolf.core.api.SurveyPoint
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyCamera
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyCameraFit
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyLabelLayout
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyOverlayPlan
import kotlinx.coroutines.delay

/** Overlay palette for photographs: bright on purpose, these lines sit on imagery, not on paper. Same as the iPhone. */
object SatelliteOverlayColors {
    val GreenLine = Color(0xFF6BFF73)
    val FairwayLine = Color(0xFFC7F29E)
    val WaterLine = Color(0xFF73BFFF)
    val White = Color(0xFFFFFFFF)
}

/**
 * The realistic hole: satellite imagery turned so the hole plays up the screen (camera bearing = tee-to-green bearing),
 * framed tee to green, with the survey's shapes laid over it as translucent outlines, the playing line, yardage arcs to
 * the middle of the green, and placed labels and elevation tags.
 *
 * Location stays off: the golfer's own location layer, its button and its blue dot are never turned on, and this file
 * asks for no location permission.
 *
 * [interactive] false is the still card on the hole page (no gestures). true is the full-screen view: pinch to zoom,
 * pan and rotate, and [recenter] (any new value) flies back to the framed hole. If the map has not drawn within
 * [loadTimeoutMs], [onLoadFailed] lets the caller fall back to the sketch.
 */
@Composable
fun SurveySatelliteHoleMap(
    plan: SurveyOverlayPlan,
    greenCloseUp: Boolean,
    interactive: Boolean,
    modifier: Modifier = Modifier,
    recenter: Int = 0,
    topKeepOutDp: Float = 0f,
    loadTimeoutMs: Long = 12_000,
    onLoadFailed: () -> Unit = {},
    showArcs: Boolean = true,
) {
    val density = LocalDensity.current
    BoxWithConstraints(
        modifier
            .testTag(if (greenCloseUp) "survey.satelliteGreen" else "survey.satellite")
            .semantics { contentDescription = SurveyText.mapDescription(plan, greenCloseUp, satellite = true) },
    ) {
        val frame = if (greenCloseUp) plan.greenFrame else plan.frame
        val fit = SurveyCamera.fit(frame, maxWidth.value.toDouble(), maxHeight.value.toDouble(), plan.frame.headingDegrees)
        val camera = rememberCameraPositionState { position = fit.toCameraPosition() }
        var loaded by remember { mutableStateOf(false) }
        LaunchedEffect(fit, recenter) {
            if (recenter == 0) camera.move(CameraUpdateFactory.newCameraPosition(fit.toCameraPosition()))
            else camera.animate(CameraUpdateFactory.newCameraPosition(fit.toCameraPosition()), 600)
        }
        LaunchedEffect(Unit) {
            delay(loadTimeoutMs)
            if (!loaded) onLoadFailed()
        }
        val stroke = { dp: Float -> with(density) { dp.dp.toPx() } }
        GoogleMap(
            modifier = Modifier.matchParentSize(),
            cameraPositionState = camera,
            properties = MapProperties(
                mapType = MapType.SATELLITE,
                isMyLocationEnabled = false,
                isBuildingEnabled = false,
                isIndoorEnabled = false,
                isTrafficEnabled = false,
            ),
            uiSettings = MapUiSettings(
                compassEnabled = false,
                indoorLevelPickerEnabled = false,
                mapToolbarEnabled = false,
                myLocationButtonEnabled = false,
                rotationGesturesEnabled = interactive,
                scrollGesturesEnabled = interactive,
                scrollGesturesEnabledDuringRotateOrZoom = interactive,
                tiltGesturesEnabled = false,
                zoomControlsEnabled = false,
                zoomGesturesEnabled = interactive,
            ),
            onMapLoaded = { loaded = true },
        ) {
            for (ring in plan.fairways) {
                Polygon(points = ring.latLngs(), fillColor = SatelliteOverlayColors.FairwayLine.copy(alpha = 0.14f),
                    strokeColor = SatelliteOverlayColors.FairwayLine.copy(alpha = 0.85f), strokeWidth = stroke(1.2f), zIndex = 1f)
            }
            for (ring in plan.water) {
                Polygon(points = ring.latLngs(), fillColor = SatelliteOverlayColors.WaterLine.copy(alpha = 0.22f),
                    strokeColor = SatelliteOverlayColors.WaterLine, strokeWidth = stroke(1.5f), zIndex = 2f)
            }
            for (ring in plan.bunkers) {
                Polygon(points = ring.latLngs(), fillColor = SatelliteOverlayColors.White.copy(alpha = 0.28f),
                    strokeColor = SatelliteOverlayColors.White.copy(alpha = 0.95f), strokeWidth = stroke(1.4f), zIndex = 3f)
            }
            for (ring in plan.greens) {
                Polygon(points = ring.latLngs(), fillColor = SatelliteOverlayColors.GreenLine.copy(alpha = 0.26f),
                    strokeColor = SatelliteOverlayColors.GreenLine, strokeWidth = stroke(2f), zIndex = 4f)
            }
            if (!greenCloseUp) {
                Polyline(points = plan.line.latLngs(), color = SatelliteOverlayColors.White.copy(alpha = 0.75f), width = stroke(1.2f),
                    pattern = listOf(Dash(stroke(4f)), Gap(stroke(5f))), zIndex = 5f)
                for (arc in if (showArcs) plan.arcs else emptyList()) {
                    Polyline(points = arc.points.latLngs(), color = SatelliteOverlayColors.White.copy(alpha = 0.6f), width = stroke(1f),
                        pattern = listOf(Dash(stroke(2f)), Gap(stroke(3f))), zIndex = 5f)
                }
            }
        }
        if (loaded) {
            // Reading the position recomposes the labels whenever the camera moves (full-screen pan and zoom).
            @Suppress("UNUSED_VARIABLE") val position = camera.position
            val projection = camera.projection
            if (projection != null) {
                val labels = plan.labelsFor(greenCloseUp).map { label ->
                    val point = projection.toScreenLocation(label.anchor.latLng())
                    ScreenLabel(label, point.x.toFloat(), point.y.toFloat())
                }
                val w = with(density) { maxWidth.toPx() }
                val h = with(density) { maxHeight.toPx() }
                // Keep the map's own attribution (bottom left) and any controls above the map clear of labels.
                val keepOut = buildList {
                    add(SurveyLabelLayout.Box(0f, h - with(density) { 34.dp.toPx() }, with(density) { 120.dp.toPx() }, h))
                    if (topKeepOutDp > 0f) add(SurveyLabelLayout.Box(0f, 0f, w, with(density) { topKeepOutDp.dp.toPx() }))
                }
                SurveyLabelsOverlay(labels, keepOut, leaderColor = SatelliteOverlayColors.White.copy(alpha = 0.9f), modifier = Modifier.matchParentSize())
            }
        }
    }
}

fun SurveyPoint.latLng() = LatLng(latitude, longitude)
private fun List<SurveyPoint>.latLngs() = map { it.latLng() }
private fun SurveyCameraFit.toCameraPosition() = CameraPosition(center.latLng(), zoom.toFloat(), 0f, bearingDegrees.toFloat())
