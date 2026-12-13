package com.openscaffoldlabs.spokanegolf.core

import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ClubsTest {
    @Test fun wireNamesMatchTheServerList() {
        val server = listOf(
            "driver", "wood3", "wood5", "wood7", "hybrid3", "hybrid4", "hybrid5", "hybrid6",
            "iron3", "iron4", "iron5", "iron6", "iron7", "iron8", "iron9",
            "pitchingWedge", "gapWedge", "sandWedge", "lobWedge", "putter",
        )
        assertEquals(server, Club.entries.map { it.wire })
        for (club in Club.entries) {
            assertEquals("\"${club.wire}\"", Json.encodeToString(Club.serializer(), club))
        }
        assertEquals("7 iron", Club.IRON7.displayName)
        assertEquals("PW", Club.PITCHING_WEDGE.shortName)
    }

    @Test fun defaultBagFollowsTheSwiftBuilder() {
        val bag = DefaultBag.standard
        assertEquals(Club.DRIVER, bag.first().club)
        assertEquals(230, bag.first().carryYards)
        assertEquals(Club.PUTTER, bag.last().club)
        assertNull(bag.last().carryYards)
        // Carries strictly decrease by at least 3 yards.
        val carries = bag.mapNotNull { it.carryYards }
        for (i in 1 until carries.size) assertTrue(carries[i] <= carries[i - 1] - 3)
        assertTrue(bag.filter { !it.club.isPutter }.all { it.isEstimate })
    }

    @Test fun driverTypedByTheGolferIsNotAnEstimate() {
        val bag = DefaultBag.bag(HandicapRange.SIX_TO_TEN, 260, driverEntered = true)
        assertEquals(false, bag.first().isEstimate)
        assertEquals(true, bag[1].isEstimate)
        assertEquals(14, bag.size)
    }

    @Test fun driverCarryIsClamped() {
        assertEquals(100, DefaultBag.suggestedCarry(Club.DRIVER, 20))
        assertEquals(350, DefaultBag.suggestedCarry(Club.DRIVER, 999))
        assertNull(DefaultBag.suggestedCarry(Club.PUTTER, 230))
    }

    private val bag = listOf(
        BagEntry(Club.DRIVER, 230), BagEntry(Club.IRON7, 150), BagEntry(Club.IRON8, 140),
        BagEntry(Club.PITCHING_WEDGE, 110), BagEntry(Club.PUTTER),
    )

    @Test fun recommendsTheNearestCarryAtOrAboveTheDistance() {
        assertEquals(Club.IRON7, ClubRecommender.recommend(bag, 145, false))
        assertEquals(Club.IRON8, ClubRecommender.recommend(bag, 140, false))
        assertEquals(Club.PITCHING_WEDGE, ClubRecommender.recommend(bag, 20, false))
    }

    @Test fun fallsBackToTheLongestWhenNothingCarriesFarEnough() {
        assertEquals(Club.DRIVER, ClubRecommender.recommend(bag, 400, false))
    }

    @Test fun noAdviceInCompetitionModeOrWithoutCarries() {
        assertNull(ClubRecommender.recommend(bag, 145, competitionMode = true))
        assertNull(ClubRecommender.recommend(listOf(BagEntry(Club.PUTTER)), 100, false))
        assertNull(ClubRecommender.recommend(emptyList(), 100, false))
    }

    @Test fun bagEntryJsonMatchesTheServerShape() {
        val text = Json { explicitNulls = false }.encodeToString(BagEntry.serializer(), BagEntry(Club.IRON7, 150, "Example 7", true))
        assertEquals("""{"club":"iron7","carryYards":150,"brandModel":"Example 7","isEstimate":true}""", text)
    }
}

class DefaultBagMergeTest {
    @Test fun f3_mergeKeepsCustomizedClubsAndRefreshesEstimates() {
        val existing = DefaultBag.bag(HandicapRange.ELEVEN_TO_FIFTEEN, 230, driverEntered = true).map {
            if (it.club == Club.IRON7) it.copy(carryYards = 141, isEstimate = false, brandModel = "Mizuno") else it
        }
        val merged = DefaultBag.merge(existing, HandicapRange.ELEVEN_TO_FIFTEEN, 250, driverHeard = true)
        assertEquals(1, merged.keptOwn)
        assertEquals(141, merged.bag.first { it.club == Club.IRON7 }.carryYards)
        assertEquals("Mizuno", merged.bag.first { it.club == Club.IRON7 }.brandModel)
        assertEquals(250, merged.bag.first { it.club == Club.DRIVER }.carryYards)
    }
}
