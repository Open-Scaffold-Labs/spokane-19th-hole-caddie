package com.openscaffoldlabs.spokanegolf.voice

import android.speech.SpeechRecognizer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RecognitionErrorsTest {
    @Test fun silenceIsNotAFailure() {
        assertEquals(RecognitionErrors.Action.RESTART, RecognitionErrors.classify(SpeechRecognizer.ERROR_NO_MATCH))
        assertEquals(RecognitionErrors.Action.RESTART, RecognitionErrors.classify(SpeechRecognizer.ERROR_SPEECH_TIMEOUT))
    }

    @Test fun aBusyServiceIsRetriedLater() {
        assertEquals(RecognitionErrors.Action.RETRY_LATER, RecognitionErrors.classify(SpeechRecognizer.ERROR_RECOGNIZER_BUSY))
    }

    @Test fun missingPermissionStopsListening() {
        assertEquals(RecognitionErrors.Action.DENIED, RecognitionErrors.classify(SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS))
    }

    @Test fun everythingElseCountsAsAFailure() {
        for (code in listOf(SpeechRecognizer.ERROR_NETWORK, SpeechRecognizer.ERROR_NETWORK_TIMEOUT, SpeechRecognizer.ERROR_AUDIO, SpeechRecognizer.ERROR_SERVER, SpeechRecognizer.ERROR_CLIENT)) {
            assertEquals(RecognitionErrors.Action.FAILURE, RecognitionErrors.classify(code))
        }
    }

    @Test fun givesUpAfterThreeFailuresInARow() {
        assertFalse(RecognitionErrors.shouldGiveUp(3))
        assertTrue(RecognitionErrors.shouldGiveUp(4))
    }
}
