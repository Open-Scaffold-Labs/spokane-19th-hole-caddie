package com.openscaffoldlabs.spokanegolf.core.voice

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class VoiceParserHoleTest {
    private val parser = VoiceCaddieParser()

    private fun hole(transcript: String, hole: Int = 6, par: Int? = 4): Pair<HoleDraft, ParseOutcome> {
        val outcome = parser.parse(transcript, VoiceContext(currentHole = hole, par = par))
        val command = outcome.command
        if (command !is ParsedVoiceCommand.HoleResult) fail("expected a hole result for '$transcript', got $command")
        return (command as ParsedVoiceCommand.HoleResult).draft to outcome
    }

    @Test fun doubleBogeyThreePuttMissedGreenLeftWithPar() {
        val (draft, outcome) = hole("double bogey, three-putt, missed the green left")
        assertEquals(6, draft.strokes)
        assertEquals(2, draft.relativeToPar)
        assertEquals(3, draft.putts)
        assertEquals(GirValue.NO, draft.greenInRegulation)
        assertEquals(MissDirection.LEFT, draft.missDirection)
        assertNull(outcome.needsQuestion)
        assertTrue(outcome.canAutoCommit)
    }

    @Test fun parTwoPutts() {
        val (draft, _) = hole("par, two putts")
        assertEquals(4, draft.strokes)
        assertEquals(2, draft.putts)
        // 4 strokes - 2 putts = 2 <= par - 2: green in regulation, inferred, not stated.
        assertEquals(GirValue.INFERRED_YES, draft.greenInRegulation)
    }

    @Test fun birdieOnAParFive() {
        assertEquals(4, hole("birdie", par = 5).first.strokes)
    }

    @Test fun explicitMadeAFiveNeedsNoPar() {
        val (draft, outcome) = hole("made a five", par = null)
        assertEquals(5, draft.strokes)
        assertNull(outcome.needsQuestion)
        assertTrue(outcome.canAutoCommit)
    }

    @Test fun unknownParNeverGuessesAndAsks() {
        for (text in listOf("double bogey, three-putt, missed the green left", "par, two putts", "birdie", "bogey", "triple bogey")) {
            val (draft, outcome) = hole(text, hole = 7, par = null)
            assertNull(text, draft.strokes)
            assertNotNull(text, draft.relativeToPar)
            assertEquals(text, VoiceQuestion.NeedsPar(7), outcome.needsQuestion)
            assertFalse(text, outcome.canAutoCommit)
        }
        assertEquals("I don't have par for hole 7 yet. How many strokes?", VoiceQuestion.NeedsPar(7).text)
    }

    @Test fun answeringTheParQuestionWithAnExplicitNumber() {
        val first = parser.parse("double bogey, three putt", VoiceContext(currentHole = 7, par = null))
        val pending = (first.command as ParsedVoiceCommand.HoleResult).draft
        val question = first.needsQuestion
        assertNotNull(question)
        val context = VoiceContext(currentHole = 7, par = null, pendingQuestion = question, pendingHole = pending)
        for (answer in listOf("five", "made a five", "5")) {
            val outcome = parser.parse(answer, context)
            val draft = (outcome.command as ParsedVoiceCommand.HoleResult).draft
            assertEquals(answer, 5, draft.strokes)
            assertEquals(answer, 3, draft.putts)
            assertEquals(answer, 7, draft.hole)
            assertNull(outcome.needsQuestion)
            assertTrue(answer, outcome.canAutoCommit)
        }
    }

    @Test fun aceAndHoleInOne() {
        for (text in listOf("ace", "hole in one", "I made a hole in one")) {
            assertEquals(text, 1, hole(text, par = 3).first.strokes)
        }
    }

    @Test fun eagleBogeyTriple() {
        assertEquals(3, hole("eagle", par = 5).first.strokes)
        assertEquals(5, hole("bogey", par = 4).first.strokes)
        assertEquals(7, hole("triple bogey", par = 4).first.strokes)
        assertEquals(2, hole("albatross", par = 5).first.strokes)
    }

    @Test fun madeParAndTwoOverStylePhrases() {
        assertEquals(3, hole("made par", par = 3).first.strokes)
        assertEquals(6, hole("two over", par = 4).first.strokes)
        assertEquals(3, hole("one under par", par = 4).first.strokes)
    }

    @Test fun strokeCountPhrasings() {
        for (text in listOf("I took a six", "scored a six", "shot a six", "got a six", "had a six")) {
            assertEquals(text, 6, hole(text, par = null).first.strokes)
        }
    }

    @Test fun puttsOnlyDoesNotInventStrokes() {
        val (draft, outcome) = hole("three-putt", par = 4)
        assertEquals(3, draft.putts)
        assertNull(draft.strokes)
        assertFalse(outcome.canAutoCommit)
    }

    @Test fun onePuttAndChipIn() {
        assertEquals(1, hole("birdie, one putt", par = 4).first.putts)
        assertEquals(0, hole("birdie, chip in", par = 4).first.putts)
    }

    @Test fun hitTheGreenIsStatedGirAndWinsOverInference() {
        val (draft, _) = hole("bogey, hit the green, three putts", par = 4)
        assertEquals(GirValue.YES, draft.greenInRegulation)
        assertEquals(5, draft.strokes)
    }

    @Test fun girInferenceNeedsStrokesPuttsAndPar() {
        assertEquals(GirValue.INFERRED_YES, HoleDraft(hole = 1, strokes = 4, putts = 2).inferringGir(4).greenInRegulation)
        assertEquals(GirValue.INFERRED_NO, HoleDraft(hole = 1, strokes = 5, putts = 2).inferringGir(4).greenInRegulation)
        assertEquals(GirValue.UNKNOWN, HoleDraft(hole = 1, strokes = 4, putts = 2).inferringGir(null).greenInRegulation)
        assertEquals(GirValue.UNKNOWN, HoleDraft(hole = 1, strokes = 4, putts = null).inferringGir(4).greenInRegulation)
        assertEquals(GirValue.YES, HoleDraft(hole = 1, strokes = 6, putts = 1, greenInRegulation = GirValue.YES).inferringGir(4).greenInRegulation)
    }

    @Test fun outOfRangeStrokesAreRejected() {
        val (draft, outcome) = hole("made a twenty", par = 4)
        assertNull(draft.strokes)
        assertEquals(VoiceQuestion.CheckStrokes(6), outcome.needsQuestion)
        assertFalse(outcome.canAutoCommit)
    }

    @Test fun puttsCannotExceedStrokes() {
        val (_, outcome) = hole("made a three, four putts", par = 4)
        assertFalse(outcome.warnings.isEmpty())
        assertFalse(outcome.canAutoCommit)
    }

    @Test fun bigScoreNeedsATap() {
        val (draft, outcome) = hole("made an eight", par = 4)
        assertEquals(8, draft.strokes)
        assertFalse(outcome.canAutoCommit)
    }

    @Test fun parDescribingTheHoleIsNotAScore() {
        val outcome = parser.parse("par four, driver, fairway, 250", VoiceContext(currentHole = 2, par = 4))
        val draft = (outcome.command as ParsedVoiceCommand.Shot).draft
        assertEquals(com.openscaffoldlabs.spokanegolf.core.Club.DRIVER, draft.club)
    }
}
