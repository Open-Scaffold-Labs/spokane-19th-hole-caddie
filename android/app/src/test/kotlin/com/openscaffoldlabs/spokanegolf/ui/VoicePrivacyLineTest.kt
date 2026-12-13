package com.openscaffoldlabs.spokanegolf.ui

import com.openscaffoldlabs.spokanegolf.ui.screens.MicUi
import com.openscaffoldlabs.spokanegolf.ui.screens.voiceHeaderLabel
import com.openscaffoldlabs.spokanegolf.ui.screens.voicePrivacyLine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VoicePrivacyLineTest {
    @Test fun f2_onDevicePhonesAreToldTheVoiceStaysOnThePhone() {
        val line = voicePrivacyLine(MicUi(onDevice = true))
        assertTrue(line.contains("turned into text on your phone"))
        assertFalse(line.contains("server"))
    }

    @Test fun f2_phonesWithoutOnDeviceRecognitionAreToldTheSpeechServiceMayUseServers() {
        val line = voicePrivacyLine(MicUi(onDevice = false))
        assertTrue(line.contains("may send your voice to its maker's servers"))
        assertFalse(line.contains("turned into text on your phone"))
    }

    @Test fun f2_noRecognizerMakesNoClaimAboutWhereVoiceGoes() {
        assertFalse(voicePrivacyLine(MicUi(available = false)).contains("on your phone"))
    }

    @Test fun s33_headerFollowsWhetherTheRecognizerIsOnDevice() {
        assertEquals("On your phone", voiceHeaderLabel(MicUi(onDevice = true)))
        assertEquals("Phone's speech service", voiceHeaderLabel(MicUi(onDevice = false)))
        assertEquals("Typing only", voiceHeaderLabel(MicUi(available = false)))
        assertFalse(voiceHeaderLabel(MicUi(onDevice = false)).contains("your phone"))
    }
}
