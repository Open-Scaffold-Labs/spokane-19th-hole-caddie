package com.openscaffoldlabs.spokanegolf.voice

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupConversation
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupEffect
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupEvent
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupField
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupPhase
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupPrompts
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupValues

/**
 * What voice setup needs from the phone: the speaker and the microphone. The real one wraps [SpokaneSpeaker] and
 * [SpokaneVoiceEngine]; tests use a fake. Every call happens on the main thread.
 */
interface SetupVoiceIo {
    /** Says [text], then calls [onDone] exactly once: when it finishes, or at once when nothing can be spoken. */
    fun speak(text: String, onDone: () -> Unit)
    fun stopSpeaking()

    /** Opens the microphone for one answer. The final words arrive through [VoiceSetupController.heard]. */
    fun startListening()

    /** Ends the current answer early; whatever was heard is still delivered. */
    fun finishListening()

    /** Closes the microphone without delivering anything. */
    fun cancelListening()
    val isListening: Boolean
    val partialTranscript: String

    /** A plain sentence saying why the microphone cannot be used, or null. */
    val micProblem: String?
}

/** What voice setup decided: save everything, or carry on by hand with what was captured. */
sealed interface VoiceSetupOutcome {
    data class Finished(val values: VoiceSetupValues) : VoiceSetupOutcome
    data class Manual(val values: VoiceSetupValues, val focus: VoiceSetupField?) : VoiceSetupOutcome
}

/**
 * Runs voice setup: speaks each prompt, opens the microphone after it, and feeds both into the pure
 * [VoiceSetupConversation] from :core. It owns no profile data; the screen saves [outcome] through the app controller.
 * Main thread only.
 */
class VoiceSetupController(private val io: SetupVoiceIo) {
    private val conversation = VoiceSetupConversation()

    var values: VoiceSetupValues by mutableStateOf(VoiceSetupValues())
        private set
    var currentField: VoiceSetupField? by mutableStateOf(VoiceSetupField.NAME)
        private set
    var isReviewing: Boolean by mutableStateOf(false)
        private set
    var canGoBack: Boolean by mutableStateOf(false)
        private set
    var canSkip: Boolean by mutableStateOf(false)
        private set
    var question: String by mutableStateOf(VoiceSetupPrompts.question(VoiceSetupField.NAME))
        private set

    /** The last thing the app said, shown on screen whether or not it could be spoken. */
    var promptLine: String by mutableStateOf("")
        private set

    /** The last thing the golfer said or typed. */
    var heardLine: String by mutableStateOf("")
        private set
    var isSpeaking: Boolean by mutableStateOf(false)
        private set
    var problem: String? by mutableStateOf(null)
        private set
    var outcome: VoiceSetupOutcome? by mutableStateOf(null)
        private set
    var muted: Boolean by mutableStateOf(false)

    /** Counts up for each turn so a late "done speaking" from an earlier prompt is ignored. */
    private var turn = 0

    /** "Question 3 of 7", or "Review". */
    val progressText: String
        get() = currentField?.let { "Question ${it.number} of ${VoiceSetupField.count}" } ?: "Review"

    /** Asks the first question. A microphone problem is shown in one line; typed answers and the manual form still work. */
    fun begin() {
        problem = io.micProblem
        send(VoiceSetupEvent.Start)
    }

    fun send(event: VoiceSetupEvent) {
        stopCurrent()
        run(conversation.handle(event))
        sync()
    }

    fun repeatPrompt() = send(VoiceSetupEvent.RepeatPrompt)
    fun skip() = send(VoiceSetupEvent.Skip)
    fun back() = send(VoiceSetupEvent.Back)
    fun switchToTyping() = send(VoiceSetupEvent.SwitchToTyping)
    fun editByHand(field: VoiceSetupField) = send(VoiceSetupEvent.EditByHand(field))
    fun confirm() = send(VoiceSetupEvent.Confirm)

    /** The microphone (or the text box) produced an answer. */
    fun heard(text: String) {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return
        heardLine = trimmed
        send(VoiceSetupEvent.Heard(trimmed))
    }

    /** The mic button: ends the current answer, or opens the microphone for a new one. */
    fun toggleListening() {
        if (io.isListening) {
            io.finishListening()
        } else if (problem == null) {
            stopCurrent()
            io.startListening()
            if (!io.isListening) problem = io.micProblem
        }
    }

    /** The app left the foreground or the screen went away: stop talking and close the microphone. */
    fun pause() {
        stopCurrent()
    }

    private fun run(effect: VoiceSetupEffect) {
        when (effect) {
            is VoiceSetupEffect.Speak -> {
                promptLine = effect.text
                speakThenListen(effect.text)
            }
            VoiceSetupEffect.Listen -> listenNow()
            is VoiceSetupEffect.Finished -> outcome = VoiceSetupOutcome.Finished(effect.values)
            is VoiceSetupEffect.SwitchToManual -> outcome = VoiceSetupOutcome.Manual(effect.values, effect.focus)
            VoiceSetupEffect.Idle -> Unit
        }
    }

    private fun stopCurrent() {
        turn += 1
        io.stopSpeaking()
        io.cancelListening()
        isSpeaking = false
    }

    private fun speakThenListen(text: String) {
        val mine = turn
        if (muted) {
            listenNow()
            return
        }
        isSpeaking = true
        io.speak(text) {
            if (mine != turn) return@speak
            isSpeaking = false
            listenNow()
        }
    }

    private fun listenNow() {
        if (problem != null || !conversation.listensAfterSpeaking) return
        io.startListening()
        // The phone refused to open the microphone: say why once and stop trying.
        if (!io.isListening) problem = io.micProblem
    }

    private fun sync() {
        values = conversation.values
        currentField = conversation.currentField
        isReviewing = conversation.phase == VoiceSetupPhase.Review
        canGoBack = conversation.canGoBack
        canSkip = conversation.canSkip
        question = conversation.currentPrompt.ifEmpty { question }
    }
}
