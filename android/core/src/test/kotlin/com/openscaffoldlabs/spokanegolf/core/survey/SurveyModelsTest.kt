package com.openscaffoldlabs.spokanegolf.core.survey

import com.openscaffoldlabs.spokanegolf.core.api.ApiJson
import com.openscaffoldlabs.spokanegolf.core.api.Envelope
import com.openscaffoldlabs.spokanegolf.core.api.SurveyElevation
import com.openscaffoldlabs.spokanegolf.core.api.SurveyGreen
import com.openscaffoldlabs.spokanegolf.core.api.SurveyHoleMap
import com.openscaffoldlabs.spokanegolf.core.api.SurveyTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SurveyModelsTest {
    private val json = ApiJson.json

    private val mapJson = """
        {"schemaVersion":1,"data":{
          "get_hole":{"par":5,"yards":506,"tee":{"latitude":47.69,"longitude":-117.46},
            "green":{"front":{"latitude":47.694,"longitude":-117.457},"center":{"latitude":47.6942,"longitude":-117.4569},"depthYards":31},
            "centerline":[{"latitude":47.69,"longitude":-117.46},{"latitude":47.6942,"longitude":-117.4569}],"extra":"ignored"},
          "get_green_shape":{"features":{"type":"FeatureCollection","features":[
            {"type":"Feature","properties":{},"geometry":{"type":"Polygon","coordinates":[[[-117.457,47.694],[-117.456,47.694],[-117.456,47.695],[-117.457,47.694]]]}}]}},
          "get_fairway":{"features":{"features":[
            {"geometry":{"type":"MultiPolygon","coordinates":[[[[-117.459,47.691],[-117.458,47.691],[-117.458,47.692]]],[[[-117.457,47.693],[-117.456,47.693],[-117.456,47.6935],[-117.457,47.693]]]]}}]}},
          "get_bunkers":null,
          "get_water":{"features":{"features":[{"geometry":{"type":"LineString","coordinates":[[-117.45,47.69],[-117.44,47.69]]}}]}},
          "attribution":["Course surveys","OpenStreetMap contributors (ODbL)"],
          "fetchedAt":"2026-12-17T18:00:00.123Z","cached":true}}
    """.trimIndent()

    @Test fun holeMapDecodesThroughTheEnvelopeWithPolygonsAndMultiPolygons() {
        val map = json.decodeFromString(Envelope.serializer(SurveyHoleMap.serializer()), mapJson).data
        assertEquals(5, map.hole?.par)
        assertEquals(506, map.hole?.yards)
        assertEquals(47.6942, map.hole?.green?.center?.latitude!!, 1e-9)
        assertEquals(-117.4569, map.hole?.green?.center?.longitude!!, 1e-9)
        assertEquals(1, map.greenShape?.outlines?.size)
        // GeoJSON is [longitude, latitude]; the model swaps it into named fields.
        assertEquals(47.694, map.greenShape!!.outlines[0][0].latitude, 1e-9)
        assertEquals(-117.457, map.greenShape!!.outlines[0][0].longitude, 1e-9)
        assertEquals("MultiPolygon is two outlines", 2, map.fairway?.outlines?.size)
        assertNull("null section stays null", map.bunkers)
        assertEquals("a LineString draws no polygon", 0, map.water?.outlines?.size)
        assertTrue(map.cached)
        assertEquals(listOf("Course surveys", "OpenStreetMap contributors (ODbL)"), map.attribution)
        assertNotNull(map.fetchedInstant)
    }

    @Test fun holeMapWithOnlyTheHoleSectionStillDecodes() {
        val map = json.decodeFromString(SurveyHoleMap.serializer(), """{"get_hole":{"par":3},"fetchedAt":"2026-12-17T18:00:00Z"}""")
        assertEquals(3, map.hole?.par)
        assertNull(map.fairway)
        assertNull(map.greenShape)
        assertFalse(map.cached)
        assertEquals(emptyList<String>(), map.attribution)
    }

    @Test fun geometryRoundTripsThroughJson() {
        val map = json.decodeFromString(Envelope.serializer(SurveyHoleMap.serializer()), mapJson).data
        val again = json.decodeFromString(SurveyHoleMap.serializer(), json.encodeToString(SurveyHoleMap.serializer(), map))
        assertEquals(map.greenShape, again.greenShape)
        assertEquals(map.fairway, again.fairway)
    }

    @Test fun greenGridDecodesWithMaskAndHeights() {
        val green = json.decodeFromString(SurveyGreen.serializer(), """
            {"grid":{"rows":2,"columns":3,"cellSizeM":{"east":0.5,"north":0.5},
              "cornersLngLat":{"nw":[-117.457,47.6945],"ne":[-117.456,47.6945],"se":[-117.456,47.694],"sw":[-117.457,47.694]},
              "heightsCm":[[0,4,9],[2,6,11]],"greenMask":["011","110"],"downsampleFactor":2},
             "reliefOnGreenFt":1.4,"attribution":["USGS 3DEP lidar"],"fetchedAt":"2026-12-17T18:00:00Z","cached":false}
        """.trimIndent())
        assertTrue(green.grid.isGreen(0, 1))
        assertFalse(green.grid.isGreen(0, 0))
        assertFalse("out of range is off the green", green.grid.isGreen(5, 5))
        assertFalse(green.grid.isGreen(-1, 0))
        assertEquals(11, green.grid.height(1, 2))
        assertNull(green.grid.height(2, 0))
        assertEquals(1.4, green.reliefOnGreenFt!!, 1e-9)
    }

    @Test fun elevationToleratesNullsAndMissingFields() {
        val e = json.decodeFromString(SurveyElevation.serializer(), """
            {"tee":{"elevationFt":null},"greenCenter":null,"netChangeFt":null,
             "profile":[{"yards":0,"ftFromTee":0},{"yards":10,"ftFromTee":null}],"fetchedAt":"2026-12-17T18:00:00Z"}
        """.trimIndent())
        assertNull(e.netChangeFt)
        assertNull(e.greenCenter)
        assertNull(e.profile[1].ftFromTee)
        assertEquals("no net change and a flat profile give no tags", emptyList<SurveyElevation.Callout>(), e.callouts())
    }

    @Test fun elevationCalloutsGiveGreenHighAndLowWithLabels() {
        val tags = SurveyFixtures.elevation().callouts()
        assertEquals(listOf(SurveyElevation.Callout.Kind.GREEN, SurveyElevation.Callout.Kind.HIGH, SurveyElevation.Callout.Kind.LOW), tags.map { it.kind })
        assertEquals("+30 ft", tags[0].label)
        assertEquals(420, tags[0].yardsFromTee)
        assertEquals("+41 ft", tags[1].label)
        assertEquals(200, tags[1].yardsFromTee)
        assertEquals("-8 ft", tags[2].label)
        assertEquals(300, tags[2].yardsFromTee)
    }

    @Test fun lowAndHighTagsNeedToStandClearOfTheTeeAndTheGreen() {
        // Highest point only 2 ft above the green: no HIGH tag. Lowest only 2 ft below the tee: no LOW tag.
        val e = SurveyFixtures.elevation(net = 10.0, profile = listOf(0 to 0.0, 100 to 12.0, 200 to -2.0, 400 to 10.0))
        assertEquals(listOf(SurveyElevation.Callout.Kind.GREEN), e.callouts().map { it.kind })
        // A dip of 9 ft below the tee is tagged.
        val dip = SurveyFixtures.elevation(net = 0.0, profile = listOf(0 to 0.0, 150 to -9.0, 400 to 0.0))
        val tags = dip.callouts()
        assertEquals(listOf("level", "-9 ft"), tags.map { it.label })
        // Points within 40 yards of either end are never tagged.
        val ends = SurveyFixtures.elevation(net = 0.0, profile = listOf(0 to 0.0, 20 to 30.0, 390 to -30.0, 400 to 0.0))
        assertEquals(1, ends.callouts().size)
    }

    @Test fun fetchedAtParsesWithAndWithoutFractionsAndToleratesJunk() {
        assertNotNull(SurveyTime.parse("2026-12-17T18:00:00Z"))
        assertNotNull(SurveyTime.parse("2026-12-17T18:00:00.123Z"))
        assertNull(SurveyTime.parse("yesterday"))
        assertNull(SurveyTime.parse(""))
    }
}
