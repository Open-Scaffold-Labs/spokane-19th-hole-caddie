package com.openscaffoldlabs.spokanegolf.voice

import android.media.AudioDeviceInfo
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AudioRoutesTest {
    @Test fun earbudsAndHeadsetsArePrivate() {
        for (type in listOf(AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_HEARING_AID)) {
            assertTrue("type $type", AudioRoutes.isPrivateOutput(type))
        }
    }

    @Test fun thePhoneSpeakerIsNotPrivate() {
        assertFalse(AudioRoutes.isPrivateOutput(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER))
        assertFalse(AudioRoutes.isPrivateOutput(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE))
        assertFalse(AudioRoutes.isPrivateOutput(AudioDeviceInfo.TYPE_HDMI))
    }
}
