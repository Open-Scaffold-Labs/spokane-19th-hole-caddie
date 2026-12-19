package com.openscaffoldlabs.spokanegolf.core.survey

import com.openscaffoldlabs.spokanegolf.core.api.SurveyElevation
import com.openscaffoldlabs.spokanegolf.core.api.SurveyFeature
import com.openscaffoldlabs.spokanegolf.core.api.SurveyFeatureCollection
import com.openscaffoldlabs.spokanegolf.core.api.SurveyGeometry
import com.openscaffoldlabs.spokanegolf.core.api.SurveyHoleData
import com.openscaffoldlabs.spokanegolf.core.api.SurveyHoleMap
import com.openscaffoldlabs.spokanegolf.core.api.SurveyPoint
import com.openscaffoldlabs.spokanegolf.core.api.SurveyShapeSection
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/**
 * Synthetic survey shapes for tests: made-up geometry near Spokane, built in metres. No licensed survey data is
 * committed to the repository (TEAM.md, phase 8).
 */
object SurveyFixtures {
    val origin = SurveyPoint(47.6900, -117.4600)

    /** A point [east] and [north] metres from [from]. */
    fun offset(from: SurveyPoint, east: Double, north: Double): SurveyPoint = SurveyPoint(
        latitude = from.latitude + north / 111_320.0,
        longitude = from.longitude + east / (111_320.0 * cos(from.latitude * PI / 180)),
    )

    /** A point [meters] from [from] on compass [bearingDegrees]. */
    fun toward(from: SurveyPoint, bearingDegrees: Double, meters: Double): SurveyPoint {
        val b = bearingDegrees * PI / 180
        return offset(from, meters * sin(b), meters * cos(b))
    }

    /** A rough circle (a closed ring of 16 points) of [radius] metres around [center]. */
    fun ring(center: SurveyPoint, radius: Double): List<SurveyPoint> =
        (0..16).map { i -> toward(center, i * 360.0 / 16, radius) }

    private fun collection(vararg rings: List<SurveyPoint>) =
        SurveyShapeSection(SurveyFeatureCollection(rings.map { SurveyFeature(SurveyGeometry("Polygon", listOf(listOf(it)))) }))

    /** A hole of [yards] playing on compass [bearingDegrees], with a fairway, a green, two bunkers by the green and a pond. */
    fun hole(yards: Int = 420, bearingDegrees: Double = 35.0, tee: SurveyPoint = origin, withShapes: Boolean = true): SurveyHoleMap {
        val length = yards * 0.9144
        val green = toward(tee, bearingDegrees, length)
        val fairwayCenter = toward(tee, bearingDegrees, length * 0.6)
        val bunkerLeft = toward(green, bearingDegrees - 90, 22.0)
        val bunkerRight = toward(green, bearingDegrees + 90, 20.0)
        val pond = toward(toward(tee, bearingDegrees, length * 0.45), bearingDegrees + 90, 45.0)
        return SurveyHoleMap(
            hole = SurveyHoleData(
                par = 4,
                yards = yards,
                tee = tee,
                green = SurveyHoleData.Green(center = green, depthYards = 30),
                centerline = listOf(tee, toward(tee, bearingDegrees, length / 2), green),
            ),
            greenShapeSection = if (withShapes) collection(ring(green, 14.0)) else null,
            fairwaySection = if (withShapes) collection(ring(fairwayCenter, 30.0)) else null,
            bunkersSection = if (withShapes) collection(ring(bunkerLeft, 5.0), ring(bunkerRight, 5.0)) else null,
            waterSection = if (withShapes) collection(ring(pond, 12.0)) else null,
            attribution = listOf("Course surveys"),
            fetchedAt = "2026-12-17T18:00:00.000Z",
            cached = false,
        )
    }

    fun elevation(net: Double? = 30.4, profile: List<Pair<Int, Double?>> = listOf(0 to 0.0, 100 to 12.0, 200 to 41.0, 300 to -8.0, 420 to 30.4)) =
        SurveyElevation(
            tee = SurveyElevation.Spot(1900.0),
            greenCenter = SurveyElevation.Spot(1930.4),
            netChangeFt = net,
            profile = profile.map { SurveyElevation.Sample(it.first, it.second) },
            attribution = listOf("USGS 3DEP lidar"),
            fetchedAt = "2026-12-17T18:00:00Z",
        )
}
