import XCTest
@testable import SpokaneGolfCore

final class VoiceSetupConversationTests: XCTestCase {
    private func say(_ c: inout VoiceSetupConversation, _ text: String) -> VoiceSetupEffect { c.handle(.heard(text)) }

    private func spoken(_ effect: VoiceSetupEffect, file: StaticString = #filePath, line: UInt = #line) -> String {
        guard case let .speak(text) = effect else {
            XCTFail("expected speech, got \(effect)", file: file, line: line)
            return ""
        }
        return text
    }

    /// A conversation that has answered every question and sits in the review.
    private func reviewed() -> VoiceSetupConversation {
        var c = VoiceSetupConversation()
        _ = c.handle(.start)
        for answer in ["my name is dale", "one two three four", "twelve point four", "downriver", "two fifty", "I slice it", "nassau and skins"] {
            _ = say(&c, answer)
        }
        XCTAssertEqual(c.phase, .review)
        return c
    }

    func testHappyPathAsksEveryQuestionAndSaves() {
        var c = VoiceSetupConversation()
        XCTAssertEqual(spoken(c.handle(.start)), "\(VoiceSetupPrompts.greeting) What should I call you?")
        XCTAssertEqual(spoken(say(&c, "my name is dale")), "Got it, Dale. Do you have a Spokane Course Pass ID? Read it out, or say skip.")
        XCTAssertTrue(spoken(say(&c, "one two three four")).hasPrefix("Pass ID 1 2 3 4. What's your handicap index?"))
        XCTAssertTrue(spoken(say(&c, "twelve point four")).hasPrefix("Handicap 12.4, 11 to 15. Which Spokane course"))
        XCTAssertTrue(spoken(say(&c, "downriver")).hasPrefix("Home course, Downriver. About how far"))
        XCTAssertTrue(spoken(say(&c, "two fifty")).hasPrefix("Driver, 250 yards. What's your typical miss?"))
        XCTAssertTrue(spoken(say(&c, "I slice it")).hasPrefix("Typical miss, right. Which games"))
        let review = spoken(say(&c, "nassau and skins"))
        XCTAssertTrue(review.hasPrefix("Nassau and Skins. Here's what I have."))
        XCTAssertTrue(review.contains("Pass ID: 1 2 3 4."))
        XCTAssertTrue(review.contains("Handicap: 12.4, 11 to 15."))
        XCTAssertTrue(review.contains("Home course: Downriver."))
        XCTAssertTrue(review.contains("Driver: 250 yards."))
        XCTAssertTrue(review.contains("Typical miss: right."))
        XCTAssertTrue(review.contains("Favorite games: Nassau and Skins."))
        XCTAssertTrue(review.hasSuffix("Say save if that's right, or say change and a field name."))
        XCTAssertEqual(c.phase, .review)

        guard case let .finished(values) = say(&c, "looks good") else { return XCTFail("expected finished") }
        XCTAssertEqual(values.name, "Dale")
        XCTAssertEqual(values.coursePassID, "1234")
        XCTAssertEqual(values.handicap, VoiceHandicap(tenths: 124, range: .elevenToFifteen))
        XCTAssertEqual(values.homeCourse, .downriver)
        XCTAssertEqual(values.driverYards, 250)
        XCTAssertEqual(values.typicalMiss, .right)
        XCTAssertEqual(values.favoriteGames, [.nassau, .skins])
        XCTAssertEqual(c.phase, .finished)
        XCTAssertEqual(say(&c, "anything"), .idle)
    }

    func testStartingTwiceJustRepeatsTheQuestion() {
        var c = VoiceSetupConversation()
        _ = c.handle(.start)
        XCTAssertEqual(spoken(c.handle(.start)), "What should I call you?")
    }

    func testOptionalQuestionsCanAllBeSkipped() {
        var c = VoiceSetupConversation()
        _ = c.handle(.start)
        _ = say(&c, "Dale")
        XCTAssertEqual(spoken(say(&c, "I don't have one")), "No pass ID, that's fine. What's your handicap index? Say a number, scratch, or just getting started. Or say skip.")
        XCTAssertTrue(spoken(say(&c, "skip")).hasPrefix("No problem, I'll use a typical handicap."))
        XCTAssertTrue(spoken(c.handle(.skip)).hasPrefix("No home course for now."))
        XCTAssertTrue(spoken(say(&c, "not sure")).hasPrefix("No problem, I'll estimate it from your handicap."))
        XCTAssertTrue(spoken(c.handle(.skip)).hasPrefix("Okay, I'll leave that for now."))
        let review = spoken(say(&c, "none"))
        XCTAssertTrue(review.hasPrefix("No favorites yet."))
        XCTAssertTrue(review.contains("Pass ID: none."))
        XCTAssertTrue(review.contains("Handicap: not set."))
        XCTAssertTrue(review.contains("Driver: estimated from your handicap."))
        XCTAssertTrue(review.contains("Favorite games: none."))
        guard case let .finished(values) = say(&c, "save") else { return XCTFail("expected finished") }
        XCTAssertNil(values.coursePassID)
        XCTAssertNil(values.handicap)
        XCTAssertEqual(values.favoriteGames, [])
        XCTAssertTrue(values.skipped.contains(.passID))
        XCTAssertFalse(values.skipped.contains(.games))
    }

    func testTheNameCannotBeSkipped() {
        var c = VoiceSetupConversation()
        _ = c.handle(.start)
        XCTAssertFalse(c.canSkip)
        XCTAssertEqual(spoken(c.handle(.skip)), VoiceSetupPrompts.nameNeeded)
        XCTAssertEqual(c.currentField, .name)
        XCTAssertEqual(spoken(say(&c, "skip")), VoiceSetupPrompts.offerTyping)
    }

    func testBackGoesToThePreviousQuestionAndKeepsAnswers() {
        var c = VoiceSetupConversation()
        _ = c.handle(.start)
        _ = say(&c, "Dale")
        _ = say(&c, "1234")
        XCTAssertEqual(c.currentField, .handicap)
        XCTAssertEqual(spoken(say(&c, "go back")), VoiceSetupPrompts.question(.passID))
        XCTAssertEqual(c.currentField, .passID)
        XCTAssertEqual(c.values.coursePassID, "1234")
        XCTAssertEqual(spoken(c.handle(.back)), VoiceSetupPrompts.question(.name))
        XCTAssertEqual(spoken(say(&c, "previous")), "\(VoiceSetupPrompts.firstQuestion) What should I call you?")
        XCTAssertFalse(c.canGoBack)
    }

    func testAnsweringAgainAfterBackReplacesTheValue() {
        var c = VoiceSetupConversation()
        _ = c.handle(.start)
        _ = say(&c, "Dale")
        _ = say(&c, "skip")
        _ = say(&c, "go back")
        XCTAssertTrue(c.values.skipped.contains(.passID))
        _ = say(&c, "9 8 7 6")
        XCTAssertEqual(c.values.coursePassID, "9876")
        XCTAssertFalse(c.values.skipped.contains(.passID))
    }

    func testRepeatSaysTheQuestionAgainWithoutChangingAnything() {
        var c = VoiceSetupConversation()
        _ = c.handle(.start)
        _ = say(&c, "Dale")
        let before = c.values
        XCTAssertEqual(spoken(say(&c, "say that again")), VoiceSetupPrompts.question(.passID))
        XCTAssertEqual(spoken(say(&c, "repeat")), VoiceSetupPrompts.question(.passID))
        XCTAssertEqual(spoken(c.handle(.repeatPrompt)), VoiceSetupPrompts.question(.passID))
        XCTAssertEqual(c.values, before)
        XCTAssertEqual(c.currentField, .passID)
    }

    func testTwoMissesOfferTypingAndStopTheMicrophoneFromReopening() {
        var c = VoiceSetupConversation()
        _ = c.handle(.start)
        _ = say(&c, "Dale")
        _ = say(&c, "skip")
        XCTAssertEqual(c.currentField, .handicap)
        XCTAssertEqual(spoken(say(&c, "banana")), VoiceSetupPrompts.hint(.handicap))
        XCTAssertTrue(c.listensAfterSpeaking)
        XCTAssertEqual(spoken(say(&c, "purple")), VoiceSetupPrompts.offerTyping)
        XCTAssertFalse(c.listensAfterSpeaking)
        XCTAssertTrue(c.offerTyping)
        XCTAssertEqual(c.misses, 2)
        // A good answer clears the counters and the microphone opens again.
        XCTAssertTrue(spoken(say(&c, "fourteen")).hasPrefix("Handicap 14.0, 11 to 15."))
        XCTAssertEqual(c.misses, 0)
        XCTAssertTrue(c.listensAfterSpeaking)
    }

    func testANonSpokaneCourseIsReAskedNotSaved() {
        var c = VoiceSetupConversation()
        _ = c.handle(.start)
        _ = say(&c, "Dale"); _ = say(&c, "skip"); _ = say(&c, "skip")
        XCTAssertEqual(c.currentField, .homeCourse)
        XCTAssertEqual(spoken(say(&c, "Hangman Valley")), VoiceSetupPrompts.hint(.homeCourse))
        XCTAssertEqual(c.currentField, .homeCourse)
        XCTAssertNil(c.values.homeCourse)
        XCTAssertTrue(spoken(say(&c, "the creek")).hasPrefix("Home course, The Creek at Qualchan."))
        XCTAssertEqual(c.values.homeCourse, .creekAtQualchan)
    }

    func testEmptyTranscriptJustKeepsListening() {
        var c = VoiceSetupConversation()
        _ = c.handle(.start)
        XCTAssertEqual(say(&c, "   "), .listen)
        XCTAssertEqual(c.misses, 0)
    }

    func testChangeFromTheReviewJumpsBackAndReturnsToTheReview() {
        var c = reviewed()
        XCTAssertEqual(spoken(say(&c, "change handicap")), VoiceSetupPrompts.question(.handicap))
        XCTAssertEqual(c.currentField, .handicap)
        XCTAssertTrue(c.canGoBack)
        let review = spoken(say(&c, "eight"))
        XCTAssertEqual(c.phase, .review)
        XCTAssertTrue(review.hasPrefix("Handicap 8.0, 6 to 10. Here's what I have."))
        XCTAssertTrue(review.contains("Handicap: 8.0, 6 to 10."))
        XCTAssertEqual(c.values.name, "Dale")
    }

    func testChangeUnderstandsEveryFieldName() {
        let phrases: [(String, VoiceSetupField)] = [
            ("change my name", .name), ("change the pass id", .passID), ("change course pass", .passID),
            ("edit handicap", .handicap), ("change home course", .homeCourse), ("fix the course", .homeCourse),
            ("change driver", .driver), ("change driver distance", .driver), ("change my typical miss", .miss),
            ("change favorite games", .games), ("no, change the games", .games), ("handicap", .handicap),
        ]
        for (phrase, field) in phrases {
            var c = reviewed()
            _ = say(&c, phrase)
            XCTAssertEqual(c.currentField, field, "'\(phrase)'")
        }
    }

    func testBackOutOfAChangeReturnsToTheReviewUntouched() {
        var c = reviewed()
        let before = c.values
        _ = say(&c, "change driver")
        XCTAssertEqual(c.currentField, .driver)
        XCTAssertTrue(spoken(say(&c, "go back")).hasPrefix("Here's what I have."))
        XCTAssertEqual(c.phase, .review)
        XCTAssertEqual(c.values, before)
    }

    func testBackFromTheReviewReopensTheLastQuestion() {
        var c = reviewed()
        XCTAssertEqual(spoken(c.handle(.back)), VoiceSetupPrompts.question(.games))
        XCTAssertEqual(c.currentField, .games)
    }

    func testReviewAcceptsEveryWayOfSayingYes() {
        for yes in ["yes", "looks good", "that's right", "save", "save it", "sounds good", "Yeah, looks good to me"] {
            var c = reviewed()
            guard case .finished = say(&c, yes) else { return XCTFail("'\(yes)' should save") }
        }
    }

    func testTheConfirmButtonOnlyWorksInTheReview() {
        var c = VoiceSetupConversation()
        _ = c.handle(.start)
        XCTAssertEqual(c.handle(.confirm), .listen)
        XCTAssertEqual(c.currentField, .name)
        var r = reviewed()
        guard case .finished = r.handle(.confirm) else { return XCTFail("expected finished") }
    }

    func testNoInTheReviewAsksWhatToChange() {
        var c = reviewed()
        XCTAssertEqual(spoken(say(&c, "no")), VoiceSetupPrompts.changePrompt)
        XCTAssertEqual(c.phase, .review)
        XCTAssertEqual(spoken(say(&c, "blah blah")), VoiceSetupPrompts.reviewHint)
        XCTAssertEqual(spoken(say(&c, "what")), VoiceSetupPrompts.offerTyping)
    }

    func testJumpingBackMidFlowResumesAtTheFirstOpenQuestion() {
        var c = VoiceSetupConversation()
        _ = c.handle(.start)
        _ = say(&c, "Dale"); _ = say(&c, "1234"); _ = say(&c, "fourteen")
        XCTAssertEqual(c.currentField, .homeCourse)
        XCTAssertEqual(spoken(say(&c, "change name")), VoiceSetupPrompts.question(.name))
        XCTAssertTrue(spoken(say(&c, "Sam")).hasPrefix("Got it, Sam. Which Spokane course"))
        XCTAssertEqual(c.currentField, .homeCourse)
        XCTAssertEqual(c.values.name, "Sam")
    }

    func testSwitchToTypingCarriesWhatWasCaptured() {
        var c = VoiceSetupConversation()
        _ = c.handle(.start)
        _ = say(&c, "Dale"); _ = say(&c, "1234")
        guard case let .switchToManual(values, focus) = say(&c, "switch to typing") else { return XCTFail("expected a switch") }
        XCTAssertEqual(values.name, "Dale")
        XCTAssertEqual(values.coursePassID, "1234")
        XCTAssertEqual(focus, .handicap)
        XCTAssertEqual(c.phase, .switchedToManual)
        XCTAssertEqual(say(&c, "fourteen"), .idle)
    }

    func testEveryTypingPhraseSwitches() {
        for phrase in ["type instead", "let me type", "use the keyboard", "enter by hand", "I'll type it in"] {
            var c = VoiceSetupConversation()
            _ = c.handle(.start)
            guard case .switchToManual = say(&c, phrase) else { return XCTFail("'\(phrase)' should switch") }
        }
        var button = VoiceSetupConversation()
        _ = button.handle(.start)
        guard case .switchToManual = button.handle(.switchToTyping) else { return XCTFail("button should switch") }
    }

    func testTappingACapturedFieldHandsItToTheManualForm() {
        var c = reviewed()
        guard case let .switchToManual(values, focus) = c.handle(.editByHand(.driver)) else { return XCTFail("expected a switch") }
        XCTAssertEqual(focus, .driver)
        XCTAssertEqual(values.driverYards, 250)
        XCTAssertEqual(VoiceSetupField.driver.manualStep, .bagAndMiss)
    }

    func testSwitchingFromTheReviewHasNoFocus() {
        var c = reviewed()
        guard case let .switchToManual(_, focus) = c.handle(.switchToTyping) else { return XCTFail("expected a switch") }
        XCTAssertNil(focus)
    }

    func testSummaryRowsShowWhatWasCaptured() {
        let values = reviewed().values
        XCTAssertEqual(values.displayValue(.name), "Dale")
        XCTAssertEqual(values.displayValue(.passID), "1234")
        XCTAssertEqual(values.displayValue(.handicap), "12.4 (11–15)")
        XCTAssertEqual(values.displayValue(.homeCourse), "Downriver")
        XCTAssertEqual(values.displayValue(.driver), "250 yd")
        XCTAssertEqual(values.displayValue(.miss), "Right")
        XCTAssertEqual(values.displayValue(.games), "Nassau, Skins")
        XCTAssertEqual(VoiceSetupValues().displayValue(.handicap), "Not asked yet")
    }

    func testEveryFieldHasAQuestionAndAHint() {
        for field in VoiceSetupField.allCases {
            XCTAssertFalse(VoiceSetupPrompts.question(field).isEmpty)
            XCTAssertFalse(VoiceSetupPrompts.hint(field).isEmpty)
        }
        XCTAssertEqual(VoiceSetupField.count, 7)
        XCTAssertEqual(VoiceSetupField.name.next, .passID)
        XCTAssertNil(VoiceSetupField.games.next)
    }
}
