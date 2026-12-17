package com.openscaffoldlabs.spokanegolf.ui

import com.openscaffoldlabs.spokanegolf.ui.screens.SetupVoiceGate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SetupVoiceGateTest {
    @Test fun nothingHappensUntilTheGolferAsksForVoice() {
        assertEquals(SetupVoiceGate.Decision.Wait, SetupVoiceGate.decide(requested = false, granted = false, denied = false))
        assertEquals(SetupVoiceGate.Decision.Wait, SetupVoiceGate.decide(requested = false, granted = true, denied = false))
    }

    @Test fun aGrantedMicrophoneOpensVoiceSetup() {
        assertEquals(SetupVoiceGate.Decision.Proceed, SetupVoiceGate.decide(requested = true, granted = true, denied = false))
    }

    @Test fun aPendingPromptWaits() {
        assertEquals(SetupVoiceGate.Decision.Wait, SetupVoiceGate.decide(requested = true, granted = false, denied = false))
    }

    @Test fun aDeniedMicrophoneFallsBackToTheManualFormWithAShortReason() {
        val decision = SetupVoiceGate.decide(requested = true, granted = false, denied = true)
        assertTrue(decision is SetupVoiceGate.Decision.Fallback)
        assertEquals(SetupVoiceGate.DENIED_NOTE, (decision as SetupVoiceGate.Decision.Fallback).note)
        assertTrue(decision.note.length < 200)
    }
}
