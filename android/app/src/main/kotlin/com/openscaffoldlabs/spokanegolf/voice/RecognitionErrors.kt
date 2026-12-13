package com.openscaffoldlabs.spokanegolf.voice

import android.speech.SpeechRecognizer

/**
 * What to do after the phone's speech service reports an error. Kept apart from the engine so the rule is unit tested
 * without a microphone. Silence is normal for a listener that waits for "Hey Spokane", so it is never a failure.
 */
object RecognitionErrors {
    enum class Action {
        /** Nothing was heard or understood. Start listening again. */
        RESTART,

        /** The service was busy. Cancel and try again after a short wait. */
        RETRY_LATER,

        /** A real failure. Counts toward giving up. */
        FAILURE,

        /** Microphone permission is missing. Stop and say so. */
        DENIED,
    }

    const val MAX_FAILURES = 3

    fun classify(code: Int): Action = when (code) {
        SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> Action.RESTART
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> Action.RETRY_LATER
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> Action.DENIED
        else -> Action.FAILURE
    }

    fun shouldGiveUp(consecutiveFailures: Int): Boolean = consecutiveFailures > MAX_FAILURES
}
