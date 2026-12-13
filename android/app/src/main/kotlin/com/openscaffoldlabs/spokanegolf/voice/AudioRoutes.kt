package com.openscaffoldlabs.spokanegolf.voice

import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build

/**
 * Replies are spoken only through earbuds or a headset, as on the iPhone. On the phone speaker they stay as text and a
 * small vibration, unless the golfer allows the speaker. [isPrivateOutput] is pure, so it is unit tested.
 */
object AudioRoutes {
    fun isPrivateOutput(deviceType: Int): Boolean = when (deviceType) {
        AudioDeviceInfo.TYPE_WIRED_HEADSET,
        AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
        AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
        AudioDeviceInfo.TYPE_USB_HEADSET,
        AudioDeviceInfo.TYPE_HEARING_AID,
        -> true
        else -> Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && deviceType == AudioDeviceInfo.TYPE_BLE_HEADSET
    }

    fun privateOutputConnected(context: Context): Boolean {
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return false
        return audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { isPrivateOutput(it.type) }
    }
}
