package com.openscaffoldlabs.spokanegolf.core.onboarding

import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.voice.TypicalMiss
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceSetupConversationTest {
    private fun VoiceSetupConversation.say(text: String): VoiceSetupEffect = handle(VoiceSetupEvent.Heard(text))
    private fun spoken(effect: VoiceSetupEffect): String = (effect as VoiceSetupEffect.Speak).text

    /** A conversation that has answered every question and sits in the review. */
    private fun reviewed(): VoiceSetupConversation {
        val c = VoiceSetupConversation()
        c.handle(VoiceSetupEvent.Start)
        for (answer in listOf("my name is dale", "one two three four", "twelve point four", "downriver", "two fifty", "I slice it", "nassau and skins")) {
            c.say(answer)
        }
        assertEquals(VoiceSetupPhase.Review, c.phase)
        return c
    }

    @Test fun happyPathAsksEveryQuestionAndSaves() {
        val c = VoiceSetupConversation()
        assertEquals(
            "${VoiceSetupPrompts.GREETING} What should I call you?",
            spoken(c.handle(VoiceSetupEvent.Start)),
        )
        assertEquals(
            "Got it, Dale. Do you have a Spokane Course Pass ID? Read it out, or say skip.",
            spoken(c.say("my name is dale")),
        )
        assertTrue(spoken(c.say("one two three four")).startsWith("Pass ID 1 2 3 4. What's your handicap index?"))
        assertTrue(spoken(c.say("twelve point four")).startsWith("Handicap 12.4, 11 to 15. Which Spokane course"))
        assertTrue(spoken(c.say("downriver")).startsWith("Home course, Downriver. About how far"))
        assertTrue(spoken(c.say("two fifty")).startsWith("Driver, 250 yards. What's your typical miss?"))
        assertTrue(spoken(c.say("I slice it")).startsWith("Typical miss, right. Which games"))
        val review = spoken(c.say("nassau and skins"))
        assertTrue(review.startsWith("Nassau and Skins. Here's what I have."))
        assertTrue(review.contains("Pass ID: 1 2 3 4."))
        assertTrue(review.contains("Handicap: 12.4, 11 to 15."))
        assertTrue(review.contains("Home course: Downriver."))
        assertTrue(review.contains("Driver: 250 yards."))
        assertTrue(review.contains("Typical miss: right."))
        assertTrue(review.contains("Favorite games: Nassau and Skins."))
        assertTrue(review.endsWith("Say save if that's right, or say change and a field name."))
        assertEquals(VoiceSetupPhase.Review, c.phase)

        val done = c.say("looks good") as VoiceSetupEffect.Finished
        assertEquals("Dale", done.values.name)
        assertEquals("1234", done.values.coursePassID)
        assertEquals(VoiceHandicap(124, HandicapRange.ELEVEN_TO_FIFTEEN), done.values.handicap)
        assertEquals("downriver", done.values.homeCourse)
        assertEquals(250, done.values.driverYards)
        assertEquals(TypicalMiss.RIGHT, done.values.typicalMiss)
        assertEquals(listOf(GameKind.NASSAU, GameKind.SKINS), done.values.favoriteGames)
        assertEquals(VoiceSetupPhase.Finished, c.phase)
        assertEquals(VoiceSetupEffect.Idle, c.say("anything"))
    }

    @Test fun startingTwiceJustRepeatsTheQuestion() {
        val c = VoiceSetupConversation()
        c.handle(VoiceSetupEvent.Start)
        assertEquals("What should I call you?", spoken(c.handle(VoiceSetupEvent.Start)))
    }

    @Test fun optionalQuestionsCanAllBeSkipped() {
        val c = VoiceSetupConversation()
        c.handle(VoiceSetupEvent.Start)
        c.say("Dale")
        assertEquals("No pass ID, that's fine. What's your handicap index? Say a number, scratch, or just getting started. Or say skip.", spoken(c.say("I don't have one")))
        assertTrue(spoken(c.say("skip")).startsWith("No problem, I'll use a typical handicap."))
        assertTrue(spoken(c.handle(VoiceSetupEvent.Skip)).startsWith("No home course for now."))
        assertTrue(spoken(c.say("not sure")).startsWith("No problem, I'll estimate it from your handicap."))
        assertTrue(spoken(c.handle(VoiceSetupEvent.Skip)).startsWith("Okay, I'll leave that for now."))
        val review = spoken(c.say("none"))
        assertTrue(review.startsWith("No favorites yet."))
        assertTrue(review.contains("Pass ID: none."))
        assertTrue(review.contains("Handicap: not set."))
        assertTrue(review.contains("Driver: estimated from your handicap."))
        assertTrue(review.contains("Favorite games: none."))
        val values = (c.say("save") as VoiceSetupEffect.Finished).values
        assertNull(values.coursePassID)
        assertNull(values.handicap)
        assertEquals(emptyList<GameKind>(), values.favoriteGames)
        assertTrue(VoiceSetupField.PASS_ID in values.skipped)
        assertTrue(VoiceSetupField.GAMES !in values.skipped)
    }

    @Test fun theNameCannotBeSkipped() {
        val c = VoiceSetupConversation()
        c.handle(VoiceSetupEvent.Start)
        assertFalse(c.canSkip)
        assertEquals(VoiceSetupPrompts.NAME_NEEDED, spoken(c.handle(VoiceSetupEvent.Skip)))
        assertEquals(VoiceSetupField.NAME, c.currentField)
        assertEquals(VoiceSetupPrompts.OFFER_TYPING, spoken(c.say("skip")))
    }

    @Test fun backGoesToThePreviousQuestionAndKeepsAnswers() {
        val c = VoiceSetupConversation()
        c.handle(VoiceSetupEvent.Start)
        c.say("Dale")
        c.say("1234")
        assertEquals(VoiceSetupField.HANDICAP, c.currentField)
        assertEquals(VoiceSetupPrompts.question(VoiceSetupField.PASS_ID), spoken(c.say("go back")))
        assertEquals(VoiceSetupField.PASS_ID, c.currentField)
        assertEquals("1234", c.values.coursePassID)
        assertEquals(VoiceSetupPrompts.question(VoiceSetupField.NAME), spoken(c.handle(VoiceSetupEvent.Back)))
        assertEquals("${VoiceSetupPrompts.FIRST_QUESTION} What should I call you?", spoken(c.say("previous")))
        assertFalse(c.canGoBack)
    }

    @Test fun answeringAgainAfterBackReplacesTheValue() {
        val c = VoiceSetupConversation()
        c.handle(VoiceSetupEvent.Start)
        c.say("Dale")
        c.say("skip")
        c.say("go back")
        assertTrue(VoiceSetupField.PASS_ID in c.values.skipped)
        c.say("9 8 7 6")
        assertEquals("9876", c.values.coursePassID)
        assertTrue(VoiceSetupField.PASS_ID !in c.values.skipped)
    }

    @Test fun repeatSaysTheQuestionAgainWithoutChangingAnything() {
        val c = VoiceSetupConversation()
        c.handle(VoiceSetupEvent.Start)
        c.say("Dale")
        val before = c.values
        assertEquals(VoiceSetupPrompts.question(VoiceSetupField.PASS_ID), spoken(c.say("say that again")))
        assertEquals(VoiceSetupPrompts.question(VoiceSetupField.PASS_ID), spoken(c.say("repeat")))
        assertEquals(VoiceSetupPrompts.question(VoiceSetupField.PASS_ID), spoken(c.handle(VoiceSetupEvent.RepeatPrompt)))
        assertEquals(before, c.values)
        assertEquals(VoiceSetupField.PASS_ID, c.currentField)
    }

    @Test fun twoMissesOfferTypingAndStopTheMicrophoneFromReopening() {
        val c = VoiceSetupConversation()
        c.handle(VoiceSetupEvent.Start)
        c.say("Dale")
        c.say("skip")
        assertEquals(VoiceSetupField.HANDICAP, c.currentField)
        assertEquals(VoiceSetupPrompts.hint(VoiceSetupField.HANDICAP), spoken(c.say("banana")))
        assertTrue(c.listensAfterSpeaking)
        assertEquals(VoiceSetupPrompts.OFFER_TYPING, spoken(c.say("purple")))
        assertFalse(c.listensAfterSpeaking)
        assertTrue(c.offerTyping)
        assertEquals(2, c.misses)
        // A good answer clears the counters and the microphone opens again.
        assertTrue(spoken(c.say("fourteen")).startsWith("Handicap 14.0, 11 to 15."))
        assertEquals(0, c.misses)
        assertTrue(c.listensAfterSpeaking)
    }

    @Test fun aNonSpokaneCourseIsReAskedNotSaved() {
        val c = VoiceSetupConversation()
        c.handle(VoiceSetupEvent.Start)
        c.say("Dale"); c.say("skip"); c.say("skip")
        assertEquals(VoiceSetupField.HOME_COURSE, c.currentField)
        assertEquals(VoiceSetupPrompts.hint(VoiceSetupField.HOME_COURSE), spoken(c.say("Hangman Valley")))
        assertEquals(VoiceSetupField.HOME_COURSE, c.currentField)
        assertNull(c.values.homeCourse)
        assertTrue(spoken(c.say("the creek")).startsWith("Home course, The Creek at Qualchan."))
        assertEquals("creek-at-qualchan", c.values.homeCourse)
    }

    @Test fun emptyTranscriptJustKeepsListening() {
        val c = VoiceSetupConversation()
        c.handle(VoiceSetupEvent.Start)
        assertEquals(VoiceSetupEffect.Listen, c.say("   "))
        assertEquals(0, c.misses)
    }

    @Test fun changeFromTheReviewJumpsBackAndReturnsToTheReview() {
        val c = reviewed()
        assertEquals(VoiceSetupPrompts.question(VoiceSetupField.HANDICAP), spoken(c.say("change handicap")))
        assertEquals(VoiceSetupField.HANDICAP, c.currentField)
        assertTrue(c.canGoBack)
        val review = spoken(c.say("eight"))
        assertEquals(VoiceSetupPhase.Review, c.phase)
        assertTrue(review.startsWith("Handicap 8.0, 6 to 10. Here's what I have."))
        assertTrue(review.contains("Handicap: 8.0, 6 to 10."))
        assertEquals("Dale", c.values.name)
    }

    @Test fun changeUnderstandsEveryFieldName() {
        val phrases = mapOf(
            "change my name" to VoiceSetupField.NAME,
            "change the pass id" to VoiceSetupField.PASS_ID,
            "change course pass" to VoiceSetupField.PASS_ID,
            "edit handicap" to VoiceSetupField.HANDICAP,
            "change home course" to VoiceSetupField.HOME_COURSE,
            "fix the course" to VoiceSetupField.HOME_COURSE,
            "change driver" to VoiceSetupField.DRIVER,
            "change driver distance" to VoiceSetupField.DRIVER,
            "change my typical miss" to VoiceSetupField.MISS,
            "change favorite games" to VoiceSetupField.GAMES,
            "no, change the games" to VoiceSetupField.GAMES,
            "handicap" to VoiceSetupField.HANDICAP,
        )
        for ((phrase, field) in phrases) {
            val c = reviewed()
            c.say(phrase)
            assertEquals("'$phrase'", field, c.currentField)
        }
    }

    @Test fun backOutOfAChangeReturnsToTheReviewUntouched() {
        val c = reviewed()
        val before = c.values
        c.say("change driver")
        assertEquals(VoiceSetupField.DRIVER, c.currentField)
        assertTrue(spoken(c.say("go back")).startsWith("Here's what I have."))
        assertEquals(VoiceSetupPhase.Review, c.phase)
        assertEquals(before, c.values)
    }

    @Test fun backFromTheReviewReopensTheLastQuestion() {
        val c = reviewed()
        assertEquals(VoiceSetupPrompts.question(VoiceSetupField.GAMES), spoken(c.handle(VoiceSetupEvent.Back)))
        assertEquals(VoiceSetupField.GAMES, c.currentField)
    }

    @Test fun reviewAcceptsEveryWayOfSayingYes() {
        for (yes in listOf("yes", "looks good", "that's right", "save", "save it", "sounds good", "Yeah, looks good to me")) {
            val c = reviewed()
            assertTrue("'$yes'", c.say(yes) is VoiceSetupEffect.Finished)
        }
    }

    @Test fun theConfirmButtonOnlyWorksInTheReview() {
        val c = VoiceSetupConversation()
        c.handle(VoiceSetupEvent.Start)
        assertEquals(VoiceSetupEffect.Listen, c.handle(VoiceSetupEvent.Confirm))
        assertEquals(VoiceSetupField.NAME, c.currentField)
        val r = reviewed()
        assertTrue(r.handle(VoiceSetupEvent.Confirm) is VoiceSetupEffect.Finished)
    }

    @Test fun noInTheReviewAsksWhatToChange() {
        val c = reviewed()
        assertEquals(VoiceSetupPrompts.CHANGE_PROMPT, spoken(c.say("no")))
        assertEquals(VoiceSetupPhase.Review, c.phase)
        assertEquals(VoiceSetupPrompts.REVIEW_HINT, spoken(c.say("blah blah")))
        assertEquals(VoiceSetupPrompts.OFFER_TYPING, spoken(c.say("what")))
    }

    @Test fun jumpingBackMidFlowResumesAtTheFirstOpenQuestion() {
        val c = VoiceSetupConversation()
        c.handle(VoiceSetupEvent.Start)
        c.say("Dale"); c.say("1234"); c.say("fourteen")
        assertEquals(VoiceSetupField.HOME_COURSE, c.currentField)
        assertEquals(VoiceSetupPrompts.question(VoiceSetupField.NAME), spoken(c.say("change name")))
        assertTrue(spoken(c.say("Sam")).startsWith("Got it, Sam. Which Spokane course"))
        assertEquals(VoiceSetupField.HOME_COURSE, c.currentField)
        assertEquals("Sam", c.values.name)
    }

    @Test fun switchToTypingCarriesWhatWasCaptured() {
        val c = VoiceSetupConversation()
        c.handle(VoiceSetupEvent.Start)
        c.say("Dale"); c.say("1234")
        val effect = c.say("switch to typing") as VoiceSetupEffect.SwitchToManual
        assertEquals("Dale", effect.values.name)
        assertEquals("1234", effect.values.coursePassID)
        assertEquals(VoiceSetupField.HANDICAP, effect.focus)
        assertEquals(VoiceSetupPhase.SwitchedToManual, c.phase)
        assertEquals(VoiceSetupEffect.Idle, c.say("fourteen"))
    }

    @Test fun everyTypingPhraseSwitches() {
        for (phrase in listOf("type instead", "let me type", "use the keyboard", "enter by hand", "I'll type it in")) {
            val c = VoiceSetupConversation()
            c.handle(VoiceSetupEvent.Start)
            assertTrue("'$phrase'", c.say(phrase) is VoiceSetupEffect.SwitchToManual)
        }
        val button = VoiceSetupConversation()
        button.handle(VoiceSetupEvent.Start)
        assertTrue(button.handle(VoiceSetupEvent.SwitchToTyping) is VoiceSetupEffect.SwitchToManual)
    }

    @Test fun tappingACapturedFieldHandsItToTheManualForm() {
        val c = reviewed()
        val effect = c.handle(VoiceSetupEvent.EditByHand(VoiceSetupField.DRIVER)) as VoiceSetupEffect.SwitchToManual
        assertEquals(VoiceSetupField.DRIVER, effect.focus)
        assertEquals(250, effect.values.driverYards)
        assertEquals(ManualSetupPage.BAG_AND_MISS, effect.focus!!.manualPage)
    }

    @Test fun switchingFromTheReviewHasNoFocus() {
        val c = reviewed()
        val effect = c.handle(VoiceSetupEvent.SwitchToTyping) as VoiceSetupEffect.SwitchToManual
        assertNull(effect.focus)
    }

    @Test fun summaryRowsShowWhatWasCaptured() {
        val values = reviewed().values
        assertEquals("Dale", values.displayValue(VoiceSetupField.NAME))
        assertEquals("1234", values.displayValue(VoiceSetupField.PASS_ID))
        assertEquals("12.4 (11 to 15)", values.displayValue(VoiceSetupField.HANDICAP))
        assertEquals("Downriver", values.displayValue(VoiceSetupField.HOME_COURSE))
        assertEquals("250 yd", values.displayValue(VoiceSetupField.DRIVER))
        assertEquals("Right", values.displayValue(VoiceSetupField.MISS))
        assertEquals("Nassau, Skins", values.displayValue(VoiceSetupField.GAMES))
        assertEquals("Not asked yet", VoiceSetupValues().displayValue(VoiceSetupField.HANDICAP))
    }

    @Test fun everyFieldHasAQuestionAndAHint() {
        for (field in VoiceSetupField.entries) {
            assertTrue(VoiceSetupPrompts.question(field).isNotBlank())
            assertTrue(VoiceSetupPrompts.hint(field).isNotBlank())
        }
        assertEquals(7, VoiceSetupField.count)
        assertEquals(VoiceSetupField.PASS_ID, VoiceSetupField.NAME.next)
        assertNull(VoiceSetupField.GAMES.next)
    }
}
