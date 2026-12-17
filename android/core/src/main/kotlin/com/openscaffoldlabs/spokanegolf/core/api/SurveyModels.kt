package com.openscaffoldlabs.spokanegolf.core.api

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.put
import java.time.Instant
import kotlin.math.roundToInt

// Wire models for the course-survey endpoints on the shared API (server/src/surveys.ts), matching the iPhone's
// SurveyModels.swift. Field names follow the JSON the server proxies (snake_case section keys, camelCase inside). Every
// field the renderers do not need is optional or ignored, so a payload with extra keys still decodes.
//
// License posture (TEAM.md, phase 8): survey data is display-only for the signed-in golfer and held in memory for the
// session at most. These models are never written to disk on the phone.

/** A WGS84 coordinate, the shape the survey emits for tees, greens and centerlines. */
@Serializable
data class SurveyPoint(val latitude: Double, val longitude: Double)

/**
 * GeoJSON geometry, decoded only as far as the renderers need: polygon rings as survey points. Polygon and MultiPolygon
 * both become a list of polygons (each a list of rings, the first ring the outline); any other type decodes to no
 * polygons, keeping the type string for debugging.
 */
@Serializable(with = SurveyGeometrySerializer::class)
data class SurveyGeometry(val type: String, val polygons: List<List<List<SurveyPoint>>>) {
    /** The outline ring of every polygon. */
    val outlines: List<List<SurveyPoint>> get() = polygons.mapNotNull { it.firstOrNull() }
}

object SurveyGeometrySerializer : KSerializer<SurveyGeometry> {
    override val descriptor: SerialDescriptor = buildClassSerialDescriptor("SurveyGeometry")

    override fun deserialize(decoder: Decoder): SurveyGeometry {
        val input = decoder as? JsonDecoder ?: throw SerializationException("Survey geometry is JSON only")
        val obj = input.decodeJsonElement() as? JsonObject ?: throw SerializationException("Survey geometry must be an object")
        val type = (obj["type"] as? JsonPrimitive)?.content ?: throw SerializationException("Survey geometry has no type")
        val coordinates = obj["coordinates"]
        val polygons = when (type) {
            "Polygon" -> listOf(rings(coordinates))
            "MultiPolygon" -> (coordinates as? JsonArray).orEmpty().map { rings(it) }
            else -> emptyList()
        }
        return SurveyGeometry(type, polygons)
    }

    override fun serialize(encoder: Encoder, value: SurveyGeometry) {
        val output = encoder as? JsonEncoder ?: throw SerializationException("Survey geometry is JSON only")
        fun ring(points: List<SurveyPoint>) = JsonArray(points.map { JsonArray(listOf(JsonPrimitive(it.longitude), JsonPrimitive(it.latitude))) })
        fun polygon(rings: List<List<SurveyPoint>>) = JsonArray(rings.map(::ring))
        val coordinates: JsonElement = when (value.type) {
            "Polygon" -> polygon(value.polygons.firstOrNull().orEmpty())
            "MultiPolygon" -> JsonArray(value.polygons.map(::polygon))
            else -> JsonArray(emptyList())
        }
        output.encodeJsonElement(buildJsonObject { put("type", value.type); put("coordinates", coordinates) })
    }

    /** GeoJSON positions are [longitude, latitude]; a position with fewer than two numbers is skipped. */
    private fun rings(element: JsonElement?): List<List<SurveyPoint>> =
        (element as? JsonArray).orEmpty().map { ring ->
            (ring as? JsonArray).orEmpty().mapNotNull { position ->
                val numbers = (position as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.doubleOrNull }
                if (numbers == null || numbers.size < 2) null else SurveyPoint(latitude = numbers[1], longitude = numbers[0])
            }
        }
}

@Serializable
data class SurveyFeature(val geometry: SurveyGeometry? = null)

@Serializable
data class SurveyFeatureCollection(val features: List<SurveyFeature> = emptyList()) {
    /** Outline rings of every polygon in the collection. */
    val outlines: List<List<SurveyPoint>> get() = features.flatMap { it.geometry?.outlines.orEmpty() }
}

/** The shape sections arrive wrapped one level deeper: {"features": {"features": [ ... ]}}. */
@Serializable
data class SurveyShapeSection(val features: SurveyFeatureCollection? = null)

/** The get_hole section of a hole map: facts plus the points the map renderer draws. */
@Serializable
data class SurveyHoleData(
    val par: Int? = null,
    val yards: Int? = null,
    val tee: SurveyPoint? = null,
    val green: Green? = null,
    val centerline: List<SurveyPoint>? = null,
) {
    @Serializable
    data class Green(val front: SurveyPoint? = null, val center: SurveyPoint? = null, val back: SurveyPoint? = null, val depthYards: Int? = null)
}

/**
 * GET /api/v1/courses/{course}/holes/{hole}/map: every section the server could fetch (null when there is none, which
 * is normal for a hole without bunkers or water), plus the attribution and cache facts the server adds.
 */
@Serializable
data class SurveyHoleMap(
    @SerialName("get_hole") val hole: SurveyHoleData? = null,
    @SerialName("get_green_shape") val greenShapeSection: SurveyShapeSection? = null,
    @SerialName("get_fairway") val fairwaySection: SurveyShapeSection? = null,
    @SerialName("get_bunkers") val bunkersSection: SurveyShapeSection? = null,
    @SerialName("get_water") val waterSection: SurveyShapeSection? = null,
    val attribution: List<String> = emptyList(),
    val fetchedAt: String = "",
    val cached: Boolean = false,
) {
    val greenShape: SurveyFeatureCollection? get() = greenShapeSection?.features
    val fairway: SurveyFeatureCollection? get() = fairwaySection?.features
    val bunkers: SurveyFeatureCollection? get() = bunkersSection?.features
    val water: SurveyFeatureCollection? get() = waterSection?.features
    val fetchedInstant: Instant? get() = SurveyTime.parse(fetchedAt)
}

/**
 * The elevation grid section of GET .../green: rows x columns of heights in centimetres above the grid's lowest point, a
 * "0"/"1" mask marking green cells, and the grid's corner coordinates.
 */
@Serializable
data class SurveyGreenGrid(
    val rows: Int,
    val columns: Int,
    val cellSizeM: CellSize,
    val cornersLngLat: Corners? = null,
    val heightsCm: List<List<Int>>,
    val greenMask: List<String> = emptyList(),
    val downsampleFactor: Int? = null,
) {
    @Serializable
    data class CellSize(val east: Double, val north: Double)

    /** Each corner is [longitude, latitude]. */
    @Serializable
    data class Corners(val nw: List<Double>, val ne: List<Double>, val se: List<Double>, val sw: List<Double>)

    /** True when (row, column) is on the green according to the mask. Out-of-range cells are off the green. */
    fun isGreen(row: Int, column: Int): Boolean {
        if (row < 0 || row >= greenMask.size || column < 0) return false
        val line = greenMask[row]
        return column < line.length && line[column] == '1'
    }

    /** Height in centimetres, or null outside the grid. */
    fun height(row: Int, column: Int): Int? = heightsCm.getOrNull(row)?.getOrNull(column)
}

/** GET /api/v1/courses/{course}/holes/{hole}/green: the grid, the green outline, and cache facts. */
@Serializable
data class SurveyGreen(
    val grid: SurveyGreenGrid,
    val outline: SurveyGeometry? = null,
    val reliefOnGreenFt: Double? = null,
    val attribution: List<String> = emptyList(),
    val fetchedAt: String = "",
    val cached: Boolean = false,
)

/**
 * GET /api/v1/courses/{course}/holes/{hole}/elevation: the lidar profile along the tee-to-green line. Heights are feet;
 * ftFromTee is relative to the tee and may be null where the survey has a gap.
 */
@Serializable
data class SurveyElevation(
    val tee: Spot? = null,
    val greenCenter: Spot? = null,
    val netChangeFt: Double? = null,
    val profile: List<Sample> = emptyList(),
    val attribution: List<String> = emptyList(),
    val fetchedAt: String = "",
    val cached: Boolean = false,
) {
    @Serializable
    data class Spot(val elevationFt: Double? = null)

    @Serializable
    data class Sample(val yards: Int, val ftFromTee: Double? = null)

    /** One height tag for the map: where along the line (yards from the tee) and how far above or below the tee. */
    data class Callout(val kind: Kind, val yardsFromTee: Int, val feetFromTee: Int) {
        enum class Kind { GREEN, HIGH, LOW }

        /** "+14 ft", "-6 ft", "level". */
        val label: String get() = when {
            feetFromTee == 0 -> "level"
            feetFromTee > 0 -> "+$feetFromTee ft"
            else -> "$feetFromTee ft"
        }
    }

    /**
     * At most three tags: the green (from the net change), plus the highest and lowest points along the line when they
     * sit at least [minimumFeet] off the tee and off the green and well clear of both ends. Same rule as the iPhone.
     */
    fun callouts(minimumFeet: Double = 4.0, clearOfEndsYards: Int = 40): List<Callout> {
        val tags = mutableListOf<Callout>()
        val last = profile.lastOrNull()?.yards ?: 0
        netChangeFt?.let { tags += Callout(Callout.Kind.GREEN, last, it.roundToInt()) }
        val middle = profile.filter { it.ftFromTee != null && it.yards >= clearOfEndsYards && it.yards <= last - clearOfEndsYards }
        val net = netChangeFt ?: 0.0
        middle.maxByOrNull { it.ftFromTee!! }?.let { high ->
            val ft = high.ftFromTee!!
            if (ft >= minimumFeet && ft - net >= minimumFeet) tags += Callout(Callout.Kind.HIGH, high.yards, ft.roundToInt())
        }
        middle.minByOrNull { it.ftFromTee!! }?.let { low ->
            val ft = low.ftFromTee!!
            if (ft <= -minimumFeet && net - ft >= minimumFeet) tags += Callout(Callout.Kind.LOW, low.yards, ft.roundToInt())
        }
        return tags
    }
}

/** POST/GET .../prefetch: the server-side walk that warms every hole of a course into its cache. */
@Serializable
data class SurveyPrefetchStatus(val state: String, val done: Int, val total: Int, val failed: Int)

/** Tolerant ISO-8601 parsing for fetchedAt: with or without fractional seconds. */
object SurveyTime {
    fun parse(raw: String?): Instant? = raw?.takeIf { it.isNotBlank() }?.let { runCatching { Instant.parse(it) }.getOrNull() }
}

/**
 * The read calls the survey feature needs. [SpokaneApiClient] is the real one; tests script their own. Every call is
 * blocking and may throw [ApiException].
 */
interface SurveySource {
    fun surveyHoleMap(courseSlug: String, hole: Int): SurveyHoleMap
    fun surveyGreen(courseSlug: String, hole: Int): SurveyGreen
    fun surveyElevation(courseSlug: String, hole: Int): SurveyElevation
}
