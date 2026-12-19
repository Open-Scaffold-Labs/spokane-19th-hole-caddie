package com.openscaffoldlabs.spokanegolf.core.voice

import com.openscaffoldlabs.spokanegolf.core.Club
import org.junit.Test
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue

class VoiceNoteInterpreterTest {
    @Test
    fun multiClauseVoiceNoteBecomesShotsPuttsAndScore() {
        val result = VoiceNoteInterpreter.interpret(
            "driver in the fairway, 7 iron on the green, two putts, par",
            VoiceContext(currentHole = 7, par = 5),
        )
        assertTrue(result.hasStats)
        assertEquals(2, result.shots.size)
        assertEquals(Club.DRIVER, result.shots.first().club)
        assertEquals(LieType.FAIRWAY, result.shots.first().resultLie)
        assertEquals(Club.IRON7, result.shots.last().club)
        assertEquals(LieType.GREEN, result.shots.last().resultLie)
        assertEquals(2, result.holeResult?.putts)
        assertEquals(5, result.holeResult?.strokes)
        assertEquals(7, result.holeResult?.hole)
        assertTrue(result.summaryLines.isNotEmpty())
        assertEquals("driver in the fairway, 7 iron on the green, two putts, par", result.transcript)
    }

    @Test
    fun plainSpeechStaysAPlainNote() {
        val result = VoiceNoteInterpreter.interpret("nice day out here", VoiceContext(currentHole = 2, par = 3))
        assertFalse(result.hasStats)
        assertTrue(result.summaryLines.isEmpty())
    }

    @Test
    fun singleShotNoteIsUnderstood() {
        val result = VoiceNoteInterpreter.interpret("7 iron on the green", VoiceContext(currentHole = 3, par = 4))
        assertEquals(1, result.shots.size)
        assertEquals(3, result.shots.first().hole)
        assertNull(result.holeResult)
    }
}
