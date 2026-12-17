package com.openscaffoldlabs.spokanegolf.voice

import org.robolectric.shadows.ShadowSpeechRecognizer

/** Tells the Robolectric phone it has an on-device recognizer. Kept here because speech APIs live only in the voice package. */
internal fun enableOnDeviceRecognizerForTest() {
    ShadowSpeechRecognizer.setIsOnDeviceRecognitionAvailable(true)
}
