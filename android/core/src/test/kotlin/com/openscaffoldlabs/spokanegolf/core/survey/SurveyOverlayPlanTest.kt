package com.openscaffoldlabs.spokanegolf.core.survey

import com.openscaffoldlabs.spokanegolf.core.api.SurveyHoleData
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyOverlayPlan.LabelKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

class SurveyOverlayPlanTest {
    @Test fun buildsEveryLayerForAFullSurvey() {
        val plan = SurveyOverlayPlan.build(SurveyFixtures.hole(), SurveyFixtures.elevation())!!
        assertEquals(1, plan.fairways.size)
        assertEquals(1, plan.greens.size)
        assertEquals(2, plan.bunkers.size)
        assertEquals(1, plan.water.size)
        assertEquals(3, plan.line.size)
        assertEquals(listOf(100, 150, 200, 250), plan.arcs.map { it.yards })
        val texts = plan.labels.map { it.text }
        assertTrue(texts.containsAll(listOf("GREEN", "TEE", "WATER", "BUNKER 1", "BUNKER 2", "100", "150", "200", "250", "+30 ft", "+41 ft", "-8 ft")))
        assertTrue(abs(((plan.frame.headingDegrees - 35.0) % 360 + 540) % 360 - 180) < 0.3)
    }

    @Test fun greenLabelIsTheMostImportantAndArcsTheLeast() {
        val plan = SurveyOverlayPlan.build(SurveyFixtures.hole(), SurveyFixtures.elevation())!!
        assertEquals(LabelKind.GREEN, plan.labels.minByOrNull { it.priority }!!.kind)
        assertEquals(LabelKind.ARC, plan.labels.maxByOrNull { it.priority }!!.kind)
        assertEquals("ids are unique", plan.labels.size, plan.labels.map { it.id }.toSet().size)
    }

    @Test fun heightTagsSitAlongTheLineAndTheGreenTagOnTheGreen() {
        val plan = SurveyOverlayPlan.build(SurveyFixtures.hole(), SurveyFixtures.elevation())!!
        val greenTag = plan.labels.first { it.text == "+30 ft" }
        assertEquals(plan.greenCenter, greenTag.anchor)
        assertEquals(LabelKind.HEIGHT_UP, greenTag.kind)
        val low = plan.labels.first { it.text == "-8 ft" }
        assertEquals(LabelKind.HEIGHT_DOWN, low.kind)
        val y = plan.frame.projection.project(low.anchor).y
        assertEquals(300 * 0.9144, y, 2.0)
    }

    @Test fun noElevationMeansNoHeightTags() {
        val plan = SurveyOverlayPlan.build(SurveyFixtures.hole(), null)!!
        assertFalse(plan.labels.any { it.kind == LabelKind.HEIGHT_UP || it.kind == LabelKind.HEIGHT_DOWN })
    }

    @Test fun shortHolesOnlyGetArcsThatFit() {
        assertEquals(listOf(100), SurveyOverlayPlan.build(SurveyFixtures.hole(yards = 165), null)!!.arcs.map { it.yards })
        assertEquals(emptyList<Int>(), SurveyOverlayPlan.build(SurveyFixtures.hole(yards = 120), null)!!.arcs.map { it.yards })
    }

    @Test fun aSurveyWithoutShapesStillFramesTheHole() {
        val plan = SurveyOverlayPlan.build(SurveyFixtures.hole(withShapes = false), null)!!
        assertTrue(plan.greens.isEmpty())
        assertFalse(plan.labels.any { it.kind == LabelKind.GREEN })
        assertTrue(plan.labels.any { it.kind == LabelKind.TEE })
    }

    @Test fun noTeeOrNoGreenCentreMeansNothingToDraw() {
        val map = SurveyFixtures.hole()
        assertNull(SurveyOverlayPlan.build(map.copy(hole = map.hole!!.copy(tee = null)), null))
        assertNull(SurveyOverlayPlan.build(map.copy(hole = map.hole!!.copy(green = SurveyHoleData.Green())), null))
        assertNull(SurveyOverlayPlan.build(map.copy(hole = null), null))
    }

    @Test fun missingCenterlineFallsBackToTheStraightLine() {
        val map = SurveyFixtures.hole()
        val plan = SurveyOverlayPlan.build(map.copy(hole = map.hole!!.copy(centerline = null)), null)
        assertNotNull(plan)
        assertEquals(listOf(plan!!.tee, plan.greenCenter), plan.line)
    }

    @Test fun greenCloseUpShowsOnlyTheGreenAndNearbyBunkers() {
        val plan = SurveyOverlayPlan.build(SurveyFixtures.hole(), SurveyFixtures.elevation())!!
        val close = plan.labelsFor(greenCloseUp = true).map { it.kind }.toSet()
        assertEquals(setOf(LabelKind.GREEN, LabelKind.BUNKER), close)
        assertTrue("the close-up is far tighter than the whole hole", plan.greenFrame.lengthMeters < plan.frame.lengthMeters / 3)
        assertEquals(plan.frame.headingDegrees, plan.greenFrame.headingDegrees, 1e-9)
    }
}
