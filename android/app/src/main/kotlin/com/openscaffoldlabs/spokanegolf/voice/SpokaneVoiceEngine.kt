package com.openscaffoldlabs.spokanegolf.voice

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.openscaffoldlabs.spokanegolf.core.voice.WakePhrase

/** What the microphone side of the Voice Caddie is doing, for the screen. */
sealed interface VoiceEngineState {
    data object Idle : VoiceEngineState
    data object Listening : VoiceEngineState
    data object WakeListening : VoiceEngineState

    /** Speech cannot run right now; [message] says why in plain words. */
    data class Unavailable(val message: String) : VoiceEngineState
}

/**
 * Speech to text for the Voice Caddie through the phone's own speech service: hold to talk, and the "Hey Spokane"
 * listener for an active round. It prefers the on-device recognizer (Android 12 and up) and otherwise asks the phone's
 * recognizer to work offline. The app has no speech server of its own and no network code here.
 *
 * Everything runs on the main thread. The microphone is closed by [stopEverything], which the screen calls when the app
 * leaves the foreground, and the recognizer is destroyed with it.
 */
class SpokaneVoiceEngine(
    private val context: Context,
    private val hasPermission: () -> Boolean,
) {
    private enum class Mode { NONE, PUSH_TO_TALK, FINISHING, WAKE }

    var state: VoiceEngineState by mutableStateOf(VoiceEngineState.Idle)
        private set
    var partialTranscript: String by mutableStateOf("")
        private set

    /** Called on the main thread with the final transcript of one utterance. */
    var onFinalTranscript: ((String) -> Unit)? = null

    private val main = Handler(Looper.getMainLooper())
    private var recognizer: SpeechRecognizer? = null
    private var mode = Mode.NONE
    private var wakeEnabled = false
    private var latestTranscript = ""
    private var wakeCommand = ""
    private var failures = 0
    private var generation = 0
    private var speaking = false

    /** True when an on-device recognizer is present. When false the phone's own recognizer is asked to stay offline. */
    val isOnDevice: Boolean
        get() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && SpeechRecognizer.isOnDeviceRecognitionAvailable(context)

    val isAvailable: Boolean get() = isOnDevice || SpeechRecognizer.isRecognitionAvailable(context)

    val isWakeEnabled: Boolean get() = wakeEnabled

    // ---- Push to talk ---------------------------------------------------------------------------------------------

    fun startPushToTalk() {
        if (!checkReady()) return
        if (mode == Mode.PUSH_TO_TALK || mode == Mode.FINISHING) return
        endSession()
        latestTranscript = ""
        partialTranscript = ""
        if (begin()) {
            mode = Mode.PUSH_TO_TALK
            state = VoiceEngineState.Listening
        }
    }

    /** Release of hold to talk. Asks the recognizer to finish, then delivers the best transcript. */
    fun stopPushToTalk() {
        if (mode != Mode.PUSH_TO_TALK) return
        mode = Mode.FINISHING
        recognizer?.stopListening()
        val g = generation
        main.postDelayed({ if (g == generation && mode == Mode.FINISHING) deliverPushToTalk() }, FINISH_WAIT_MS)
    }

    private fun deliverPushToTalk() {
        val text = latestTranscript.trim()
        endSession()
        partialTranscript = ""
        state = VoiceEngineState.Idle
        if (text.isNotEmpty()) onFinalTranscript?.invoke(text)
        if (wakeEnabled && !speaking) startWake()
    }

    // ---- Wake phrase ----------------------------------------------------------------------------------------------

    fun setWakeWordEnabled(enabled: Boolean) {
        if (enabled) {
            if (!checkReady()) return
            wakeEnabled = true
            if (mode == Mode.NONE && !speaking) startWake()
        } else {
            wakeEnabled = false
            if (mode == Mode.WAKE) {
                endSession()
                partialTranscript = ""
            }
            if (state == VoiceEngineState.WakeListening) state = VoiceEngineState.Idle
        }
    }

    /** The reply is being spoken: the wake listener pauses so the phone does not hear its own voice. */
    fun setSpeaking(isSpeaking: Boolean) {
        speaking = isSpeaking
        if (isSpeaking) {
            if (mode == Mode.WAKE) {
                endSession()
                state = VoiceEngineState.Idle
            }
        } else if (wakeEnabled && mode == Mode.NONE) {
            startWake()
        }
    }

    private fun startWake() {
        failures = 0
        wakeCommand = ""
        partialTranscript = ""
        if (begin()) {
            mode = Mode.WAKE
            state = VoiceEngineState.WakeListening
        } else {
            wakeEnabled = false
        }
    }

    private fun processWake(text: String) {
        val command = WakePhrase.strip(text)
        if (command == null) {
            partialTranscript = ""
            return
        }
        partialTranscript = command
        if (command == wakeCommand) return
        wakeCommand = command
        main.removeCallbacks(deliverWake)
        if (command.isNotEmpty()) main.postDelayed(deliverWake, WAKE_SILENCE_MS)
    }

    private val deliverWake = Runnable { deliverWakeCommand() }

    private fun deliverWakeCommand() {
        if (mode != Mode.WAKE) return
        val text = wakeCommand.trim()
        if (text.isEmpty()) return
        wakeCommand = ""
        partialTranscript = ""
        endSession()
        state = VoiceEngineState.Idle
        onFinalTranscript?.invoke(text)
        if (wakeEnabled && !speaking) restartWakeSoon(WAKE_RESTART_MS)
    }

    private fun restartWakeSoon(delayMs: Long) {
        val g = generation
        main.postDelayed({ if (g == generation && wakeEnabled && mode == Mode.NONE && !speaking) startWake() }, delayMs)
    }

    // ---- Recognizer -----------------------------------------------------------------------------------------------

    private fun checkReady(): Boolean {
        if (!hasPermission()) {
            state = VoiceEngineState.Unavailable(DENIED_MESSAGE)
            return false
        }
        if (!isAvailable) {
            state = VoiceEngineState.Unavailable(UNAVAILABLE_MESSAGE)
            return false
        }
        return true
    }

    private fun begin(): Boolean {
        val created = createRecognizer()
        if (created == null) {
            state = VoiceEngineState.Unavailable(UNAVAILABLE_MESSAGE)
            return false
        }
        generation += 1
        val mine = generation
        created.setRecognitionListener(Listener(mine))
        recognizer = created
        return try {
            created.startListening(recognizerIntent())
            true
        } catch (_: RuntimeException) {
            endSession()
            state = VoiceEngineState.Unavailable(MIC_MESSAGE)
            false
        }
    }

    private fun createRecognizer(): SpeechRecognizer? = when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && SpeechRecognizer.isOnDeviceRecognitionAvailable(context) ->
            SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        SpeechRecognizer.isRecognitionAvailable(context) -> SpeechRecognizer.createSpeechRecognizer(context)
        else -> null
    }

    private fun recognizerIntent(): Intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
        putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        putExtra(RecognizerIntent.EXTRA_LANGUAGE, "en-US")
        putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
        putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
        putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, context.packageName)
    }

    /** Cancels and destroys the current recognizer and drops every pending timer. The microphone is closed afterwards. */
    private fun endSession() {
        generation += 1
        main.removeCallbacksAndMessages(null)
        recognizer?.let {
            it.setRecognitionListener(null)
            it.cancel()
            it.destroy()
        }
        recognizer = null
        mode = Mode.NONE
    }

    /** Closes the microphone now: hold to talk, the wake listener, every timer, and the recognizer itself. */
    fun stopEverything() {
        wakeEnabled = false
        endSession()
        partialTranscript = ""
        latestTranscript = ""
        state = VoiceEngineState.Idle
    }

    fun destroy() = stopEverything()

    private fun handle(text: String, isFinal: Boolean, failed: Boolean, errorCode: Int) {
        if (text.isNotEmpty()) {
            latestTranscript = text
            failures = 0
        }
        when (mode) {
            Mode.NONE -> Unit
            Mode.PUSH_TO_TALK -> {
                partialTranscript = text
                if (failed) {
                    // The service ended the clip by itself (long silence). Deliver what was heard so far.
                    when (RecognitionErrors.classify(errorCode)) {
                        RecognitionErrors.Action.DENIED -> {
                            endSession(); state = VoiceEngineState.Unavailable(DENIED_MESSAGE)
                        }
                        RecognitionErrors.Action.FAILURE -> {
                            if (latestTranscript.isEmpty()) {
                                endSession(); state = VoiceEngineState.Unavailable(UNAVAILABLE_MESSAGE)
                            } else {
                                deliverPushToTalk()
                            }
                        }
                        else -> deliverPushToTalk()
                    }
                } else if (isFinal) {
                    deliverPushToTalk()
                }
            }
            Mode.FINISHING -> {
                partialTranscript = text
                if (isFinal || failed) deliverPushToTalk()
            }
            Mode.WAKE -> {
                if (text.isNotEmpty()) processWake(text)
                if (isFinal || failed) onWakeSessionEnded(failed, errorCode, hadText = text.isNotEmpty())
            }
        }
    }

    private fun onWakeSessionEnded(failed: Boolean, errorCode: Int, hadText: Boolean) {
        if (wakeCommand.isNotEmpty()) {
            deliverWakeCommand()
            return
        }
        val action = if (failed) RecognitionErrors.classify(errorCode) else RecognitionErrors.Action.RESTART
        when (action) {
            RecognitionErrors.Action.DENIED -> {
                wakeEnabled = false
                endSession()
                state = VoiceEngineState.Unavailable(DENIED_MESSAGE)
            }
            RecognitionErrors.Action.RETRY_LATER -> {
                endSession()
                state = VoiceEngineState.Idle
                restartWakeSoon(BUSY_RETRY_MS)
            }
            RecognitionErrors.Action.FAILURE -> {
                if (!hadText) failures += 1
                endSession()
                if (RecognitionErrors.shouldGiveUp(failures)) {
                    wakeEnabled = false
                    state = VoiceEngineState.Unavailable(MIC_MESSAGE)
                } else {
                    state = VoiceEngineState.Idle
                    val keep = failures
                    main.postDelayed({
                        if (wakeEnabled && mode == Mode.NONE && !speaking) { startWake(); failures = keep }
                    }, WAKE_RESTART_MS)
                }
            }
            RecognitionErrors.Action.RESTART -> {
                endSession()
                state = VoiceEngineState.Idle
                restartWakeSoon(WAKE_RESTART_MS)
            }
        }
    }

    private inner class Listener(private val mine: Int) : RecognitionListener {
        private fun live() = mine == generation

        override fun onPartialResults(partialResults: Bundle?) {
            if (!live()) return
            val text = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
            if (text.isNotEmpty()) handle(text, isFinal = false, failed = false, errorCode = 0)
        }

        override fun onResults(results: Bundle?) {
            if (!live()) return
            val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
            handle(text, isFinal = true, failed = false, errorCode = 0)
        }

        override fun onError(error: Int) {
            if (!live()) return
            handle("", isFinal = true, failed = true, errorCode = error)
        }

        override fun onReadyForSpeech(params: Bundle?) = Unit
        override fun onBeginningOfSpeech() = Unit
        override fun onRmsChanged(rmsdB: Float) = Unit
        override fun onBufferReceived(buffer: ByteArray?) = Unit
        override fun onEndOfSpeech() = Unit
        override fun onEvent(eventType: Int, params: Bundle?) = Unit
    }

    companion object {
        const val DENIED_MESSAGE = "Microphone access is off. Allow it in Settings to talk to your caddie, or type instead."
        const val UNAVAILABLE_MESSAGE = "Speech recognition is not available on this phone. Type it instead."
        const val MIC_MESSAGE = "Couldn't start the microphone. Try again, or type it instead."
        const val WAKE_PHRASE_SAYS = "Say \"Hey Spokane\" then your shot or score."
        private const val FINISH_WAIT_MS = 1500L
        private const val WAKE_SILENCE_MS = 1200L
        private const val WAKE_RESTART_MS = 400L
        private const val BUSY_RETRY_MS = 1000L
    }
}
