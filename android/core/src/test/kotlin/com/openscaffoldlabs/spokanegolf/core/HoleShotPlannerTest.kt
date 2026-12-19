package com.openscaffoldlabs.spokanegolf.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class HoleShotPlannerTest {
    @Test
    fun defaultTargetPlacesRealisticLayupOnPar4() {
        val target = HoleShotPlanner.defaultTarget(holeLengthYards = 380, driverCarryYards = 220)
        assertEquals(0.50, target.x, 0.001)
        assertTrue(target.y > NormalizedHolePoint.DEFAULT_GREEN.y)
        assertTrue(target.y < NormalizedHolePoint.DEFAULT_TEE.y)

        val plan = HoleShotPlanner.plan(holeLengthYards = 380, target = target)
        assertTrue(kotlin.math.abs(plan.teeToTargetRawYards - 220) <= 2)
        assertTrue(kotlin.math.abs(plan.targetToGreenRawYards - 160) <= 2)
    }

    @Test
    fun shortPar4SumsAlongCenterline() {
        val target = HoleShotPlanner.defaultTarget(holeLengthYards = 292, driverCarryYards = 217)
        val plan = HoleShotPlanner.plan(holeLengthYards = 292, target = target)
        assertTrue(kotlin.math.abs((plan.teeToTargetRawYards + plan.targetToGreenRawYards) - 292) <= 1)
    }

    @Test
    fun competitionModeHidesPlaysLikeWindAndClub() {
        val bag = listOf(
            BagEntry(Club.GAP_WEDGE, 95),
            BagEntry(Club.PITCHING_WEDGE, 115),
            BagEntry(Club.IRON9, 130),
        )
        val target = HoleShotPlanner.defaultTarget(holeLengthYards = 292, driverCarryYards = 205)
        val plan = HoleShotPlanner.plan(
            holeLengthYards = 292,
            elevationDeltaFeet = 24.0,
            wind = WindCondition(speedMph = 12, directionDegrees = 180.0),
            target = target,
            competitionMode = true,
            bag = bag,
        )
        assertFalse(plan.showsPlaysLike)
        assertFalse(plan.showsWind)
        assertNull(plan.teeToTargetPlaysLikeYards)
        assertNull(plan.targetToGreenPlaysLikeYards)
        assertNull(plan.recommendedClub)
        assertNull(plan.recommendedClubShortCode)
        assertTrue(plan.teeToTargetRawYards > 0)
        assertTrue(plan.targetToGreenRawYards > 0)
    }

    @Test
    fun uphillAndHeadwindIncreasePlaysLikeAndRecommendClub() {
        val bag = listOf(
            BagEntry(Club.GAP_WEDGE, 95),
            BagEntry(Club.PITCHING_WEDGE, 115),
            BagEntry(Club.IRON9, 130),
        )
        val target = NormalizedHolePoint(0.50, 0.42)
        val plan = HoleShotPlanner.plan(
            holeLengthYards = 300,
            elevationDeltaFeet = 30.0,
            wind = WindCondition(speedMph = 10, directionDegrees = 180.0),
            target = target,
            competitionMode = false,
            bag = bag,
        )
        assertTrue(plan.showsPlaysLike)
        assertTrue(plan.showsWind)
        assertTrue((plan.teeToTargetPlaysLikeYards ?: 0) > plan.teeToTargetRawYards)
        assertTrue((plan.targetToGreenPlaysLikeYards ?: 0) > plan.targetToGreenRawYards)
        assertNotNull(plan.recommendedClub)
        assertNotNull(plan.recommendedClubShortCode)
    }

    @Test
    fun tailwindReducesPlaysLike() {
        val adj = HoleShotPlanner.windAdjustmentYards(
            rawYards = 200,
            dx = 0.0,
            dy = -0.5,
            wind = WindCondition(speedMph = 10, directionDegrees = 0.0),
        )
        assertEquals(-10, adj)
    }

    @Test
    fun targetClampsInsidePlayableCanvas() {
        val clamped = NormalizedHolePoint(-1.5, 2.0).clampedToPlayableCanvas()
        assertEquals(0.08, clamped.x, 0.0001)
        assertEquals(0.88, clamped.y, 0.0001)
    }

    @Test
    fun windConditionNormalizesSpeedAndDirection() {
        val wind = WindCondition(speedMph = 99, directionDegrees = -45.0)
        assertEquals(40, wind.clampedSpeedMph)
        assertEquals(315.0, wind.normalizedDirectionDegrees, 0.001)
        assertEquals("Helping R→L", wind.directionLabel)
    }
}
