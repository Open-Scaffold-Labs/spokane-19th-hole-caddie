package com.openscaffoldlabs.spokanegolf.core.survey

import com.openscaffoldlabs.spokanegolf.core.api.SurveyElevation
import com.openscaffoldlabs.spokanegolf.core.api.SurveyHoleMap
import com.openscaffoldlabs.spokanegolf.core.api.SurveyPoint

/**
 * Everything the realistic hole view draws, worked out once from a survey and kept free of any map type so the
 * satellite map and the paper sketch draw the same thing: shapes, the playing line, the tee and green centre, yardage
 * arcs to the middle of the green, feature labels and elevation tags, and the two frames (whole hole, green close-up).
 * Mirrors the layer the iPhone's SurveySatelliteHoleView builds.
 */
data class SurveyOverlayPlan(
    val frame: SurveyHoleFrame,
    val greenFrame: SurveyHoleFrame,
    val fairways: List<List<SurveyPoint>>,
    val greens: List<List<SurveyPoint>>,
    val bunkers: List<List<SurveyPoint>>,
    val water: List<List<SurveyPoint>>,
    val line: List<SurveyPoint>,
    val tee: SurveyPoint,
    val greenCenter: SurveyPoint,
    val arcs: List<Arc>,
    val labels: List<Label>,
) {
    data class Arc(val yards: Int, val points: List<SurveyPoint>)

    enum class LabelKind { GREEN, TEE, HEIGHT_UP, HEIGHT_DOWN, WATER, BUNKER, ARC }

    /** A label to place near [anchor]. [wholeHoleOnly] labels are left off the green close-up. Lower [priority] wins. */
    data class Label(val id: String, val text: String, val kind: LabelKind, val anchor: SurveyPoint, val priority: Int, val wholeHoleOnly: Boolean)

    /** Labels for one framing: the close-up shows only the green and the bunkers and water near it. */
    fun labelsFor(greenCloseUp: Boolean): List<Label> =
        if (!greenCloseUp) labels
        else labels.filter { !it.wholeHoleOnly && ((it.kind != LabelKind.BUNKER && it.kind != LabelKind.WATER) || nearGreen(it.anchor)) }

    /** True when a point sits within [meters] of the green centre. */
    fun nearGreen(point: SurveyPoint, meters: Double = GREEN_CLOSE_UP_RADIUS_METERS): Boolean =
        frame.projection.project(point).distanceTo(frame.projection.project(greenCenter)) < meters

    companion object {
        const val GREEN_CLOSE_UP_RADIUS_METERS = 45.0
        val ARC_YARDS = listOf(100, 150, 200, 250)

        /** Null when the survey has no tee or no green centre: then there is nothing to frame. */
        fun build(map: SurveyHoleMap, elevation: SurveyElevation?): SurveyOverlayPlan? {
            val hole = map.hole ?: return null
            val tee = hole.tee ?: return null
            val center = hole.green?.center ?: return null
            val fairways = map.fairway?.outlines.orEmpty().filter { it.size >= 3 }
            val greens = map.greenShape?.outlines.orEmpty().filter { it.size >= 3 }
            val bunkers = map.bunkers?.outlines.orEmpty().filter { it.size >= 3 }
            val water = map.water?.outlines.orEmpty().filter { it.size >= 3 }
            val line = hole.centerline?.takeIf { it.size >= 2 } ?: listOf(tee, center)
            val frame = SurveyHoleFrame.make(tee, center, fairways + greens + bunkers + line.map { listOf(it) }, paddingMeters = 22.0)
            val projection = frame.projection
            val centerXY = projection.project(center)
            val nearBunkers = bunkers.filter { ring -> ring.any { projection.project(it).distanceTo(centerXY) < GREEN_CLOSE_UP_RADIUS_METERS } }
            val greenFrame = SurveyHoleFrame.make(tee, center, greens + nearBunkers, includeTee = false, paddingMeters = 12.0)

            val lengthYards = centerXY.y / SurveyProjection.METERS_PER_YARD
            val arcs = ARC_YARDS.filter { it < lengthYards - 30 }
                .map { Arc(it, frame.arc(it, center, tee, halfAngleDegrees = 20.0)) }
                .filter { it.points.isNotEmpty() }

            val labels = mutableListOf<Label>()
            greens.firstOrNull()?.maxByOrNull { projection.project(it).y }?.let {
                labels += Label("green", "GREEN", LabelKind.GREEN, it, priority = 0, wholeHoleOnly = false)
            }
            labels += Label("tee", "TEE", LabelKind.TEE, tee, priority = 1, wholeHoleOnly = true)
            elevation?.callouts().orEmpty().forEachIndexed { index, tag ->
                val at = if (tag.kind == SurveyElevation.Callout.Kind.GREEN) center
                else SurveyHoleFrame.pointAlong(line, tag.yardsFromTee * SurveyProjection.METERS_PER_YARD)
                if (at != null) {
                    val kind = if (tag.feetFromTee >= 0) LabelKind.HEIGHT_UP else LabelKind.HEIGHT_DOWN
                    labels += Label("height-$index", tag.label, kind, at, priority = 2, wholeHoleOnly = true)
                }
            }
            water.forEachIndexed { index, ring ->
                ring.maxByOrNull { projection.project(it).x }?.let {
                    labels += Label("water-$index", "WATER", LabelKind.WATER, it, priority = 3, wholeHoleOnly = false)
                }
            }
            bunkers.forEachIndexed { index, ring ->
                ring.maxByOrNull { projection.project(it).x }?.let {
                    labels += Label("bunker-$index", "BUNKER ${index + 1}", LabelKind.BUNKER, it, priority = 4, wholeHoleOnly = false)
                }
            }
            arcs.forEach { arc ->
                labels += Label("arc-${arc.yards}", arc.yards.toString(), LabelKind.ARC, arc.points.last(), priority = 5, wholeHoleOnly = true)
            }
            return SurveyOverlayPlan(frame, greenFrame, fairways, greens, bunkers, water, line, tee, center, arcs, labels)
        }
    }
}
