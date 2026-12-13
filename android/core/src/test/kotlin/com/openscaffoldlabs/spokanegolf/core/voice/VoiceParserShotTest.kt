package com.openscaffoldlabs.spokanegolf.core.voice

import com.openscaffoldlabs.spokanegolf.core.Club
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class VoiceParserShotTest {
    private val parser = VoiceCaddieParser()

    private fun shot(transcript: String, hole: Int = 5, par: Int? = 4): Pair<ShotDraft, ParseOutcome> {
        val outcome = parser.parse(transcript, VoiceContext(currentHole = hole, par = par))
        val command = outcome.command
        if (command !is ParsedVoiceCommand.Shot) fail("expected a shot for '$transcript', got $command")
        return (command as ParsedVoiceCommand.Shot).draft to outcome
    }

    @Test fun ironWithDistanceToPinAndCombinedMiss() {
        val (draft, outcome) = shot("6-iron, 165 out, came up short right")
        assertEquals(Club.IRON6, draft.club)
        assertEquals(165, draft.yardsToPinBefore)
        assertEquals(MissDirection.SHORT_RIGHT, draft.miss)
        assertNull(draft.shotLengthYards)
        assertEquals(5, draft.hole)
        assertTrue(outcome.confidence >= ParseOutcome.AUTO_COMMIT_THRESHOLD)
        assertTrue(outcome.canAutoCommit)
    }

    @Test fun driverFairwayWithShotLength() {
        val (draft, outcome) = shot("driver, fairway, 265")
        assertEquals(Club.DRIVER, draft.club)
        assertEquals(LieType.FAIRWAY, draft.resultLie)
        assertEquals(265, draft.shotLengthYards)
        assertNull(draft.yardsToPinBefore)
        assertTrue(outcome.canAutoCommit)
    }

    @Test fun sandWedgeFromBunkerLeavesTwelveFeet() {
        val (draft, _) = shot("sand wedge from bunker, 12 feet")
        assertEquals(Club.SAND_WEDGE, draft.club)
        assertEquals(LieType.BUNKER, draft.startLie)
        assertNull(draft.resultLie)
        assertEquals(12, draft.leaveFeet)
        assertNull(draft.puttLengthFeet)
    }

    @Test fun pitchingWedgeHitTheGreen() {
        val (draft, outcome) = shot("pitching wedge, hit the green")
        assertEquals(Club.PITCHING_WEDGE, draft.club)
        assertEquals(LieType.GREEN, draft.resultLie)
        assertTrue(outcome.canAutoCommit)
    }

    @Test fun sevenIronBunkerLeft() {
        val (draft, _) = shot("seven iron, bunker left")
        assertEquals(Club.IRON7, draft.club)
        assertEquals(LieType.BUNKER, draft.resultLie)
        assertEquals(MissDirection.LEFT, draft.miss)
    }

    @Test fun bareNumberWithIronIsAssumedYardsToPinAndNeverAutoCommits() {
        val (draft, outcome) = shot("7 iron, 150, short right")
        assertEquals(150, draft.yardsToPinBefore)
        assertTrue(draft.distanceIsGuess)
        assertEquals(MissDirection.SHORT_RIGHT, draft.miss)
        assertFalse(outcome.canAutoCommit)
        assertTrue(outcome.confidence >= ParseOutcome.LOW_CONFIDENCE_THRESHOLD)
        assertTrue(outcome.confidence < ParseOutcome.AUTO_COMMIT_THRESHOLD)
    }

    @Test fun bareNumberWithDriverIsShotLengthWithoutGuessFlag() {
        val (draft, _) = shot("driver 255")
        assertEquals(255, draft.shotLengthYards)
        assertFalse(draft.distanceIsGuess)
    }

    @Test fun bareNumberWithHybridAsksWhichDistance() {
        val (_, outcome) = shot("hybrid 190")
        assertEquals(VoiceQuestion.DistanceMeaning(190), outcome.needsQuestion)
        assertFalse(outcome.canAutoCommit)
    }

    @Test fun carriedVerbMarksShotLength() {
        val (draft, _) = shot("three wood carried it 230, rough")
        assertEquals(Club.WOOD3, draft.club)
        assertEquals(230, draft.shotLengthYards)
        assertEquals(LieType.ROUGH, draft.resultLie)
    }

    @Test fun toThePinPhraseMarksYardsToPin() {
        val (draft, _) = shot("8 iron, 142 to the pin, hit the green")
        assertEquals(142, draft.yardsToPinBefore)
        assertEquals(LieType.GREEN, draft.resultLie)
    }

    @Test fun puttFeetOnlyBecomesPutter() {
        val (draft, outcome) = shot("twelve footer, burned the edge")
        assertEquals(Club.PUTTER, draft.club)
        assertEquals(12, draft.puttLengthFeet)
        assertNull(draft.leaveFeet)
        assertEquals("burned edge", draft.note)
        assertFalse(outcome.isLowConfidence)
    }

    @Test fun putterWithFeet() {
        val (draft, _) = shot("putter, 8 feet")
        assertEquals(Club.PUTTER, draft.club)
        assertEquals(8, draft.puttLengthFeet)
    }

    @Test fun waterBallIsHazardWithPenalty() {
        val (draft, outcome) = shot("water ball, drop, penalty stroke")
        assertEquals(LieType.HAZARD, draft.resultLie)
        assertEquals(1, draft.penaltyStrokes)
        assertNull(draft.club)
        assertFalse(outcome.canAutoCommit)
    }

    @Test fun outOfBoundsRequiresTapAndKeepsHittingNumber() {
        val (draft, outcome) = shot("out of bounds, hitting three")
        assertEquals(LieType.OUT_OF_BOUNDS, draft.resultLie)
        assertEquals(1, draft.penaltyStrokes)
        assertTrue(draft.requiresTapToCommit)
        assertEquals("hitting 3", draft.note)
        assertFalse(outcome.canAutoCommit)
    }

    @Test fun clubVariants() {
        val cases = listOf(
            "7 iron, fairway" to Club.IRON7, "seven-iron, fairway" to Club.IRON7, "7i fairway" to Club.IRON7,
            "sixth iron fairway" to Club.IRON6, "PW, green" to Club.PITCHING_WEDGE, "pitching wedge green" to Club.PITCHING_WEDGE,
            "sand wedge, green" to Club.SAND_WEDGE, "lob wedge, green" to Club.LOB_WEDGE, "gap wedge, green" to Club.GAP_WEDGE,
            "3 wood, fairway" to Club.WOOD3, "five wood fairway" to Club.WOOD5, "hybrid, fairway" to Club.HYBRID4,
            "four hybrid, fairway" to Club.HYBRID4, "56 degree, green" to Club.SAND_WEDGE, "60 degree green" to Club.LOB_WEDGE,
            "driver fairway" to Club.DRIVER, "one wood fairway" to Club.DRIVER, "pee dub, green" to Club.PITCHING_WEDGE,
            "three metal fairway" to Club.WOOD3,
        )
        for ((text, club) in cases) assertEquals(text, club, shot(text).first.club)
    }

    @Test fun missDirectionVariants() {
        val cases = listOf(
            "7 iron 150 out, short" to MissDirection.SHORT, "7 iron 150 out, long" to MissDirection.LONG,
            "7 iron 150 out, left" to MissDirection.LEFT, "7 iron 150 out, right" to MissDirection.RIGHT,
            "7 iron 150 out, short left" to MissDirection.SHORT_LEFT, "7 iron 150 out, long right" to MissDirection.LONG_RIGHT,
            "7 iron 150 out, long left" to MissDirection.LONG_LEFT, "7 iron 150 out, pin high right" to MissDirection.PIN_HIGH_RIGHT,
            "7 iron 150 out, pin high left" to MissDirection.PIN_HIGH_LEFT, "7 iron 150 out, pulled it" to MissDirection.LEFT,
            "7 iron 150 out, pushed it" to MissDirection.RIGHT, "7 iron 150 out, sliced it" to MissDirection.RIGHT,
        )
        for ((text, miss) in cases) assertEquals(text, miss, shot(text).first.miss)
    }

    @Test fun numberWordDistances() {
        val cases = listOf(
            "six iron one sixty five out, short" to 165, "six iron a hundred sixty five out short" to 165,
            "six iron one six five out short" to 165, "nine iron one twenty out" to 120, "pitching wedge ninety out short" to 90,
            "eight iron one fifty five to the pin" to 155, "seven iron one forty out" to 140,
        )
        for ((text, yards) in cases) assertEquals(text, yards, shot(text).first.yardsToPinBefore)
    }

    @Test fun implausibleDistanceLowersConfidenceAndWarns() {
        val (_, outcome) = shot("seven iron two sixty out")
        assertFalse(outcome.warnings.isEmpty())
        assertFalse(outcome.canAutoCommit)
        val (_, driver) = shot("driver, fairway, 40")
        assertFalse(driver.warnings.isEmpty())
    }

    @Test fun hitTheGreenButMissedIsContradiction() {
        val (_, outcome) = shot("pitching wedge, hit the green, short right")
        assertFalse(outcome.canAutoCommit)
        assertFalse(outcome.warnings.isEmpty())
    }

    @Test fun clubAloneIsMediumConfidence() {
        val (draft, outcome) = shot("seven iron")
        assertEquals(Club.IRON7, draft.club)
        assertEquals(0.5, outcome.confidence, 0.001)
        assertFalse(outcome.canAutoCommit)
    }

    @Test fun unmatchedWordsAreKeptAsNote() {
        assertEquals("wind helped", shot("driver, fairway, 265, wind helped").first.note)
    }

    @Test fun holeNumberPrefixSetsTheShotHole() {
        assertEquals(7, shot("hole seven, driver, fairway, 250", hole = 2).first.hole)
    }

    @Test fun garbageIsUnknownWithZeroConfidence() {
        val outcome = parser.parse("the quick brown fox", VoiceContext())
        assertEquals(ParsedVoiceCommand.Unknown("the quick brown fox"), outcome.command)
        assertEquals(0.0, outcome.confidence, 0.0)
        assertTrue(outcome.isLowConfidence)
        assertEquals(0.0, parser.parse("", VoiceContext()).confidence, 0.0)
        assertEquals(0.0, parser.parse("   ,, ", VoiceContext()).confidence, 0.0)
    }

    @Test fun wakeWordAndFillersAreIgnored() {
        val (draft, _) = shot("Hey Spokane, um, driver, fairway, 265")
        assertEquals(Club.DRIVER, draft.club)
        assertEquals(265, draft.shotLengthYards)
    }

    @Test fun shotDraftSummaryReadsLikeAChip() {
        assertEquals("6i · 165 out · short right", shot("6-iron, 165 out, came up short right").first.summary)
    }
}
