package com.openscaffoldlabs.spokanegolf.voice

import android.content.Context
import android.os.Handler
import android.os.Looper

/**
 * Voice setup's speaker and microphone on a real phone: the same text-to-speech wrapper and push-to-talk recognizer the
 * Voice Caddie uses, with on-device voices and recognition preferred. Prompts are spoken on the phone speaker or earbuds
 * because the golfer chose voice setup. Main thread only. Call [shutdown] when the screen goes away.
 */
class AndroidSetupVoiceIo(context: Context, private val engine: SpokaneVoiceEngine) : SetupVoiceIo {
    private val main = Handler(Looper.getMainLooper())
    private val speaker = SpokaneSpeaker(context) { onSpeaking(it) }
    private var pendingDone: (() -> Unit)? = null
    private var started = false
    private val startWatchdog = Runnable { finishSpeech() }

    /** Starts the speech engine early so the first prompt can be spoken. */
    fun warmUp() = speaker.warmUp()

    /** True once the voice is ready, or once it is known there is none (prompts then stay on screen only). */
    val speechSettled: Boolean get() = speaker.isReady || speaker.isUnavailable

    override fun speak(text: String, onDone: () -> Unit) {
        stopSpeaking()
        if (!speaker.speak(text)) {
            onDone()
            return
        }
        pendingDone = onDone
        started = false
        // If the engine never reports a start, do not wait forever.
        main.postDelayed(startWatchdog, START_WAIT_MS)
    }

    /** A stale "stopped" from an earlier prompt can arrive late, so only a stop that follows this prompt's start counts. */
    private fun onSpeaking(speaking: Boolean) {
        if (pendingDone == null) return
        if (speaking) {
            started = true
            main.removeCallbacks(startWatchdog)
        } else if (started) {
            finishSpeech()
        }
    }

    private fun finishSpeech() {
        main.removeCallbacks(startWatchdog)
        val done = pendingDone
        pendingDone = null
        started = false
        done?.invoke()
    }

    override fun stopSpeaking() {
        main.removeCallbacks(startWatchdog)
        pendingDone = null
        started = false
        speaker.stop()
    }

    override fun startListening() = engine.startPushToTalk()
    override fun finishListening() = engine.stopPushToTalk()
    override fun cancelListening() = engine.stopEverything()

    override val isListening: Boolean get() = engine.state == VoiceEngineState.Listening
    override val partialTranscript: String get() = engine.partialTranscript

    override val micProblem: String?
        get() = (engine.state as? VoiceEngineState.Unavailable)?.message
            ?: if (!engine.isAvailable) SpokaneVoiceEngine.UNAVAILABLE_MESSAGE else null

    fun shutdown() {
        stopSpeaking()
        speaker.shutdown()
    }

    private companion object {
        const val START_WAIT_MS = 3000L
    }
}
