package com.openscaffoldlabs.spokanegolf.core.swing

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SwingCoachAccessTest {
    @Test
    fun swingCoachIsLockedWhileCompetitionModeIsOn() {
        assertTrue(SwingCoachAccess.isLocked(competitionMode = true))
        assertFalse(SwingCoachAccess.isLocked(competitionMode = false))
    }

    @Test
    fun lockedModeFallsBackToTheHoleCard() {
        assertEquals(CaddieMode.HOLE_CARD, SwingCoachAccess.effectiveMode(CaddieMode.SWING_COACH, competitionMode = true))
        assertEquals(CaddieMode.SWING_COACH, SwingCoachAccess.effectiveMode(CaddieMode.SWING_COACH, competitionMode = false))
        assertEquals(CaddieMode.HOLE_CARD, SwingCoachAccess.effectiveMode(CaddieMode.HOLE_CARD, competitionMode = true))
    }

    @Test
    fun lockedMessageNamesTheRuleInPlainLanguage() {
        assertEquals(
            "Swing Coach is locked during Competition Mode. Reviewing video of your own swings during a round is not permitted under USGA Rule 4.3a.",
            SwingCoachAccess.lockedMessage,
        )
        assertEquals("Swing Coach is locked", SwingCoachAccess.lockedTitle)
        assertFalse(SwingCoachAccess.unlockHint.isEmpty())
    }
}
