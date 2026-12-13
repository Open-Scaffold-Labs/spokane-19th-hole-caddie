import XCTest
@testable import SpokaneGolfCore

final class VoiceParserCommandTests: XCTestCase {
    private let parser = VoiceCaddieParser()

    private func command(_ transcript: String, context: VoiceContext = VoiceContext(currentHole: 4, par: 4)) -> ParsedVoiceCommand {
        parser.parse(transcript, context: context).command
    }

    func testDistanceQueries() {
        for text in ["I'm at my ball", "Im at my ball", "how far to the pin", "how far", "yardage", "what's the distance", "how many yards"] {
            XCTAssertEqual(command(text), .query(.distanceToPin), text)
        }
        XCTAssertEqual(parser.parse("I'm at my ball", context: VoiceContext()).confidence, 0.95, accuracy: 0.001)
    }

    func testUndoPhrases() {
        for text in ["undo", "undo last shot", "undo that", "scratch that", "take that back", "Undo."] {
            XCTAssertEqual(command(text), .undo, text)
        }
        XCTAssertTrue(parser.parse("undo", context: VoiceContext()).canAutoCommit)
    }

    func testRedo() {
        XCTAssertEqual(command("redo"), .redo)
    }

    func testSetHoleAndNextHole() {
        XCTAssertEqual(command("hole four"), .setHole(4))
        XCTAssertEqual(command("hole 12"), .setHole(12))
        XCTAssertEqual(command("on hole seven"), .setHole(7))
        XCTAssertEqual(command("next hole"), .nextHole)
        XCTAssertEqual(command("hole twenty"), .unknown(transcript: "hole twenty"))
    }

    func testNotePreservesOriginalCase() {
        XCTAssertEqual(command("Note, pin was tucked behind the Bunker"), .note("pin was tucked behind the Bunker"))
    }

    func testChangeClub() {
        XCTAssertEqual(command("change club to eight iron"), .editLastClub(.iron8))
        XCTAssertEqual(command("make that a nine iron"), .editLastClub(.iron9))
    }

    func testClubAndOtherQuestions() {
        XCTAssertEqual(command("what club"), .query(.clubSuggestion))
        XCTAssertEqual(command("which club should I hit"), .query(.clubSuggestion))
        XCTAssertEqual(command("what hole am I on"), .query(.whichHole))
        XCTAssertEqual(command("repeat that"), .query(.repeatLast))
    }

    func testCompetitionModeCommands() {
        XCTAssertEqual(command("competition mode on"), .setCompetitionMode(true))
        XCTAssertEqual(command("turn competition mode off"), .setCompetitionMode(false))
        XCTAssertFalse(parser.parse("competition mode off", context: VoiceContext()).canAutoCommit, "turning it off is never silent")
    }

    // MARK: Onboarding intake

    func testOnboardingSentence() {
        let outcome = parser.parse("I'm a 14 handicap, play Downriver, hit my driver 240, miss right", context: VoiceContext())
        guard case let .onboarding(intake) = outcome.command else { return XCTFail("expected onboarding") }
        XCTAssertEqual(intake.handicap, 14)
        XCTAssertEqual(intake.handicapRange, .elevenToFifteen)
        XCTAssertEqual(intake.course, .downriver)
        XCTAssertEqual(intake.driverYards, 240)
        XCTAssertEqual(intake.typicalMiss, .right)
        XCTAssertGreaterThanOrEqual(outcome.confidence, 0.9)
    }

    func testOnboardingWithNumberWords() {
        let outcome = parser.parse("I'm a fourteen handicap, I play Indian Canyon, I hit my driver two forty, I miss left", context: VoiceContext(intent: .onboarding))
        guard case let .onboarding(intake) = outcome.command else { return XCTFail("expected onboarding") }
        XCTAssertEqual(intake.handicap, 14)
        XCTAssertEqual(intake.course, .indianCanyon)
        XCTAssertEqual(intake.driverYards, 240)
        XCTAssertEqual(intake.typicalMiss, .left)
    }

    func testOnboardingPartialAndDifferentPhrasings() {
        func intake(_ text: String) -> OnboardingIntake? {
            if case let .onboarding(i) = parser.parse(text, context: VoiceContext(intent: .onboarding)).command { return i }
            return nil
        }
        XCTAssertEqual(intake("scratch golfer")?.handicapRange, .zeroToFive)
        XCTAssertEqual(intake("single digit handicap")?.handicapRange, .sixToTen)
        XCTAssertEqual(intake("I'm just getting started")?.handicapRange, .justGettingStarted)
        XCTAssertEqual(intake("handicap of 22")?.handicapRange, .twentyOnePlus)
        XCTAssertEqual(intake("my home course is Esmeralda")?.course, .esmeralda)
        XCTAssertEqual(intake("I play the Creek at Qualchan")?.course, .creekAtQualchan)
        XCTAssertEqual(intake("I slice it")?.typicalMiss, .right)
        XCTAssertEqual(intake("I usually miss short")?.typicalMiss, .short)
        XCTAssertEqual(intake("I drive it about 255")?.driverYards, 255)
        XCTAssertNil(intake("blah blah"))
    }

    func testOnboardingIgnoresImplausibleDriverAndHandicap() {
        let outcome = parser.parse("I'm a 90 handicap, driver 20", context: VoiceContext(intent: .onboarding))
        XCTAssertEqual(outcome.command, .unknown(transcript: "I'm a 90 handicap, driver 20"))
    }

    func testShotWithDriverIsNotMistakenForOnboarding() {
        guard case .shot = command("driver, fairway, 265") else { return XCTFail("a driver shot is a shot") }
    }

    // MARK: Pending shot question

    func testAnsweringDistanceMeaningQuestion() {
        let first = parser.parse("hybrid 190", context: VoiceContext(currentHole: 3, par: 4))
        guard case let .shot(draft) = first.command, let question = first.needsQuestion else { return XCTFail("expected shot and question") }
        let context = VoiceContext(currentHole: 3, par: 4, pendingQuestion: question, pendingShot: draft)
        guard case let .shot(toPin) = parser.parse("190 to the pin", context: context).command else { return XCTFail("expected shot") }
        XCTAssertEqual(toPin.yardsToPinBefore, 190)
        XCTAssertNil(toPin.shotLengthYards)
        XCTAssertFalse(toPin.distanceIsGuess)
        guard case let .shot(hit) = parser.parse("190 hit", context: context).command else { return XCTFail("expected shot") }
        XCTAssertEqual(hit.shotLengthYards, 190)
        XCTAssertNil(hit.yardsToPinBefore)
    }
}
