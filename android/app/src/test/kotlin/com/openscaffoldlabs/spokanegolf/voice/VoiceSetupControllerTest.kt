package com.openscaffoldlabs.spokanegolf.voice

import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupField
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupPrompts
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** A phone-less speaker and microphone for the setup controller tests. */
internal class FakeSetupVoiceIo : SetupVoiceIo {
    val spoken = mutableListOf<String>()
    val pendingDone = mutableListOf<() -> Unit>()

    /** When true, a prompt is "finished" the moment it is spoken. When false a test calls [finishSpeaking]. */
    var speakImmediately = true
    var listenStarts = 0
    var finishes = 0
    var cancels = 0
    var stops = 0
    var refuseMic = false
    override var isListening = false
    override var partialTranscript = ""
    override var micProblem: String? = null

    override fun speak(text: String, onDone: () -> Unit) {
        spoken += text
        if (speakImmediately) onDone() else pendingDone += onDone
    }

    override fun stopSpeaking() { stops += 1 }

    override fun startListening() {
        listenStarts += 1
        if (refuseMic) { micProblem = "The microphone is busy."; isListening = false } else isListening = true
    }

    override fun finishListening() { finishes += 1; isListening = false }
    override fun cancelListening() { cancels += 1; isListening = false }

    fun finishSpeaking(index: Int) = pendingDone[index]()
}

class VoiceSetupControllerTest {
    private val io = FakeSetupVoiceIo()
    private val c = VoiceSetupController(io)

    private fun answer(vararg texts: String) = texts.forEach { c.heard(it) }

    @Test fun beginSpeaksTheGreetingAndFirstQuestionThenOpensTheMicrophone() {
        c.begin()
        assertEquals(listOf("${VoiceSetupPrompts.GREETING} What should I call you?"), io.spoken)
        assertEquals(1, io.listenStarts)
        assertEquals("Question 1 of 7", c.progressText)
        assertNull(c.problem)
    }

    @Test fun theMicrophoneOpensOnlyAfterThePromptFinishes() {
        io.speakImmediately = false
        c.begin()
        assertTrue(c.isSpeaking)
        assertEquals(0, io.listenStarts)
        io.finishSpeaking(0)
        assertFalse(c.isSpeaking)
        assertEquals(1, io.listenStarts)
    }

    @Test fun aLateDoneFromAnEarlierPromptIsIgnored() {
        io.speakImmediately = false
        c.begin()
        c.heard("Dale")
        assertEquals(2, io.pendingDone.size)
        io.finishSpeaking(0)
        assertEquals("the first prompt was replaced, so its end must not open the microphone", 0, io.listenStarts)
        io.finishSpeaking(1)
        assertEquals(1, io.listenStarts)
    }

    @Test fun typedAnswersWalkToTheReviewAndSave() {
        c.begin()
        answer("my name is dale", "skip", "twelve point four", "downriver", "two fifty", "I slice it", "nassau and skins")
        assertTrue(c.isReviewing)
        assertEquals("Review", c.progressText)
        assertNull(c.outcome)
        c.confirm()
        val done = c.outcome as VoiceSetupOutcome.Finished
        assertEquals("Dale", done.values.name)
        assertEquals("downriver", done.values.homeCourse)
        assertEquals(250, done.values.driverYards)
        assertEquals(listOf(GameKind.NASSAU, GameKind.SKINS), done.values.favoriteGames)
    }

    @Test fun mutedPromptsStayOnScreenAndTheMicrophoneOpensAtOnce() {
        c.muted = true
        c.begin()
        assertTrue(io.spoken.isEmpty())
        assertEquals(1, io.listenStarts)
        assertTrue(c.promptLine.endsWith("What should I call you?"))
    }

    @Test fun aMicrophoneProblemAtTheStartIsShownAndTypedAnswersStillWork() {
        io.micProblem = "Speech recognition is not available on this phone. Type it instead."
        c.begin()
        assertEquals(io.micProblem, c.problem)
        assertEquals(0, io.listenStarts)
        assertEquals(1, io.spoken.size)
        c.heard("Dale")
        assertEquals(VoiceSetupField.PASS_ID, c.currentField)
        assertEquals(0, io.listenStarts)
        c.switchToTyping()
        val manual = c.outcome as VoiceSetupOutcome.Manual
        assertEquals("Dale", manual.values.name)
        assertEquals(VoiceSetupField.PASS_ID, manual.focus)
    }

    @Test fun aMicrophoneThePhoneRefusesToOpenIsReportedOnceAndNotRetried() {
        io.refuseMic = true
        c.begin()
        assertEquals("The microphone is busy.", c.problem)
        c.heard("Dale")
        assertEquals("no second attempt once there is a problem", 1, io.listenStarts)
    }

    @Test fun theMicButtonEndsAnAnswerOrStartsOne() {
        c.begin()
        assertTrue(io.isListening)
        c.toggleListening()
        assertEquals(1, io.finishes)
        assertFalse(io.isListening)
        c.toggleListening()
        assertEquals(2, io.listenStarts)
    }

    @Test fun twoMissesOfferTypingAndStopReopeningTheMicrophone() {
        c.begin()
        c.heard("123")
        assertEquals(VoiceSetupPrompts.hint(VoiceSetupField.NAME), io.spoken.last())
        assertEquals(2, io.listenStarts)
        c.heard("456")
        assertEquals(VoiceSetupPrompts.OFFER_TYPING, io.spoken.last())
        assertEquals(2, io.listenStarts)
    }

    @Test fun skipBackAndRepeatButtonsMoveThroughTheQuestions() {
        c.begin()
        assertFalse(c.canSkip)
        assertFalse(c.canGoBack)
        c.heard("Dale")
        assertTrue(c.canSkip)
        c.skip()
        assertEquals(VoiceSetupField.HANDICAP, c.currentField)
        assertTrue(VoiceSetupField.PASS_ID in c.values.skipped)
        c.back()
        assertEquals(VoiceSetupField.PASS_ID, c.currentField)
        c.repeatPrompt()
        assertEquals(VoiceSetupPrompts.question(VoiceSetupField.PASS_ID), io.spoken.last())
    }

    @Test fun tappingACapturedRowHandsItToTheManualForm() {
        c.begin()
        c.heard("Dale")
        c.editByHand(VoiceSetupField.NAME)
        val manual = c.outcome as VoiceSetupOutcome.Manual
        assertEquals(VoiceSetupField.NAME, manual.focus)
        assertEquals("Dale", manual.values.name)
    }

    @Test fun pauseStopsTalkingAndClosesTheMicrophone() {
        c.begin()
        val stops = io.stops
        c.pause()
        assertTrue(io.stops > stops)
        assertFalse(io.isListening)
        assertFalse(c.isSpeaking)
    }

    @Test fun emptyAnswersAreIgnored() {
        c.begin()
        c.heard("   ")
        assertEquals(VoiceSetupField.NAME, c.currentField)
        assertEquals("", c.heardLine)
    }
}
