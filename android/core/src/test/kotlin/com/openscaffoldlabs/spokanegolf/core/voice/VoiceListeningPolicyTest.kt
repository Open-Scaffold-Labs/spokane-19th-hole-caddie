package com.openscaffoldlabs.spokanegolf.core.voice

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceListeningPolicyTest {
    @Test fun wakePhraseListensOnlyWhenEnabledInARoundAndOnScreen() {
        assertTrue(VoiceListeningPolicy.shouldListenForWakePhrase(true, true, VoiceListeningPolicy.Phase.ACTIVE))
        assertFalse("off by default", VoiceListeningPolicy.shouldListenForWakePhrase(false, true, VoiceListeningPolicy.Phase.ACTIVE))
        assertFalse("needs an active round", VoiceListeningPolicy.shouldListenForWakePhrase(true, false, VoiceListeningPolicy.Phase.ACTIVE))
    }

    @Test fun neverListensWhenTheAppIsNotActive() {
        for (phase in listOf(VoiceListeningPolicy.Phase.INACTIVE, VoiceListeningPolicy.Phase.BACKGROUND)) {
            assertFalse(VoiceListeningPolicy.shouldListenForWakePhrase(true, true, phase))
            assertFalse(VoiceListeningPolicy.mayHoldMicrophone(phase))
        }
        assertTrue(VoiceListeningPolicy.mayHoldMicrophone(VoiceListeningPolicy.Phase.ACTIVE))
    }

    @Test fun heySpokaneIsOffByDefault() {
        assertFalse(VoiceCaddieDefaults.HEY_SPOKANE_ENABLED)
    }
}
