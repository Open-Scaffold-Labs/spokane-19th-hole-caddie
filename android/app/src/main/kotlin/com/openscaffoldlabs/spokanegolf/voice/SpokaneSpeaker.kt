package com.openscaffoldlabs.spokanegolf.voice

import android.content.Context
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale

/**
 * Speaks short Voice Caddie replies with the phone's own text-to-speech engine, using an on-device voice only. If every
 * installed voice needs the network, nothing is spoken and the reply stays on screen. Call [shutdown] when done.
 */
class SpokaneSpeaker(
    private val context: Context,
    /** Called with true when speech starts and false when it ends or is stopped, so the microphone can pause. */
    private val onSpeaking: (Boolean) -> Unit = {},
) {
    private val main = Handler(Looper.getMainLooper())
    private var tts: TextToSpeech? = null
    private var ready = false
    private var failed = false
    private var nextId = 0

    private fun notify(speaking: Boolean) { main.post { onSpeaking(speaking) } }

    /** True once an on-device voice is chosen and [speak] can talk. */
    val isReady: Boolean get() = ready

    /** True when this phone has no usable on-device voice, so nothing will ever be spoken. */
    val isUnavailable: Boolean get() = failed

    /** Starts the engine early so the first reply can be spoken. */
    fun warmUp() = ensure()

    /** Starts the engine the first time it is needed. */
    private fun ensure() {
        if (tts != null || failed) return
        tts = TextToSpeech(context.applicationContext) { status ->
            val engine = tts
            if (status != TextToSpeech.SUCCESS || engine == null) {
                failed = true
                return@TextToSpeech
            }
            ready = selectOnDeviceVoice(engine)
            if (!ready) failed = true
            engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(utteranceId: String?) = notify(true)
                override fun onDone(utteranceId: String?) = notify(false)

                @Deprecated("Deprecated in the framework", ReplaceWith("onError(utteranceId, -1)"))
                override fun onError(utteranceId: String?) = notify(false)
                override fun onStop(utteranceId: String?, interrupted: Boolean) = notify(false)
            })
        }
    }

    private fun selectOnDeviceVoice(engine: TextToSpeech): Boolean {
        engine.language = Locale.US
        val voices = runCatching { engine.voices }.getOrNull().orEmpty()
        val local = voices.filter { !it.isNetworkConnectionRequired && it.locale.language == "en" }
        val pick = local.firstOrNull { it.locale == Locale.US } ?: local.firstOrNull() ?: return false
        return engine.setVoice(pick) == TextToSpeech.SUCCESS
    }

    /** Returns true if the reply was handed to the speech engine. A false return means the caller shows a haptic tap instead. */
    fun speak(text: String): Boolean {
        if (text.isBlank()) return false
        ensure()
        val engine = tts ?: return false
        if (!ready) return false
        nextId += 1
        return engine.speak(text, TextToSpeech.QUEUE_FLUSH, Bundle(), "spokane-$nextId") == TextToSpeech.SUCCESS
    }

    fun stop() {
        tts?.stop()
        notify(false)
    }

    fun shutdown() {
        tts?.stop()
        tts?.shutdown()
        tts = null
        ready = false
    }
}
