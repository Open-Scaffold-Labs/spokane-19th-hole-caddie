import XCTest
import SpokaneGolfCore
@testable import Spokane19thHoleCaddie

@MainActor
final class FakeSetupSpeech: VoiceSetupSpeaking {
    private(set) var spoken: [String] = []
    private(set) var stopCount = 0

    func speak(_ text: String) async -> Bool {
        spoken.append(text)
        return true
    }

    func stop() { stopCount += 1 }
}

@MainActor
final class FakeSetupListener: VoiceSetupListening {
    var partialTranscript = ""
    var isListening = false
    var problem: String?
    var allowed = true
    private(set) var startCount = 0
    private(set) var releaseCount = 0
    private var onFinal: (@MainActor (String) -> Void)?

    func prepare() async -> Bool {
        if !allowed { problem = "Microphone access is off." }
        return allowed
    }

    func start(onFinal: @escaping @MainActor (String) -> Void) {
        startCount += 1
        self.onFinal = onFinal
        isListening = true
    }

    func finish() { isListening = false }
    func cancel() { isListening = false }

    func release() {
        releaseCount += 1
        isListening = false
    }

    /// The golfer said something and the engine delivered the final transcript.
    func deliver(_ text: String) {
        isListening = false
        onFinal?(text)
    }
}

@MainActor
final class VoiceSetupControllerTests: XCTestCase {
    private func makeController(allowed: Bool = true) -> (VoiceSetupController, FakeSetupSpeech, FakeSetupListener) {
        let speech = FakeSetupSpeech()
        let listener = FakeSetupListener()
        listener.allowed = allowed
        let controller = VoiceSetupController(
            speech: speech, listener: listener, silenceSeconds: 0.03, listenTimeoutSeconds: 0.05, pollSeconds: 0.01
        )
        return (controller, speech, listener)
    }

    private func type(_ controller: VoiceSetupController, _ text: String) async {
        controller.typedText = text
        controller.submitTyped()
        await controller.settled()
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    func testBeginSpeaksTheGreetingAndFirstQuestionThenListens() async {
        let (controller, speech, listener) = makeController()
        await controller.begin()
        await controller.settled()
        XCTAssertEqual(speech.spoken, ["\(VoiceSetupPrompts.greeting) What should I call you?"])
        XCTAssertEqual(listener.startCount, 1)
        XCTAssertEqual(controller.progressText, "Question 1 of 7")
        XCTAssertNil(controller.problem)
    }

    func testTypedAnswersWalkToTheReviewAndSave() async {
        let (controller, speech, _) = makeController()
        await controller.begin()
        await controller.settled()
        for answer in ["my name is dale", "skip", "twelve point four", "downriver", "two fifty", "I slice it", "nassau and skins"] {
            await type(controller, answer)
        }
        XCTAssertTrue(controller.isReviewing)
        XCTAssertEqual(controller.progressText, "Review")
        XCTAssertEqual(speech.spoken[1], "Got it, Dale. Do you have a Spokane Course Pass ID? Read it out, or say skip.")
        XCTAssertTrue(speech.spoken.last?.contains("Here's what I have.") == true)
        XCTAssertNil(controller.outcome)
        controller.confirm()
        guard case let .finished(values) = controller.outcome else { return XCTFail("expected a finished outcome") }
        XCTAssertEqual(values.name, "Dale")
        XCTAssertEqual(values.homeCourse, .downriver)
        XCTAssertEqual(values.driverYards, 250)
        XCTAssertEqual(values.favoriteGames, [.nassau, .skins])
    }

    func testASpokenAnswerArrivesThroughTheListener() async {
        let (controller, _, listener) = makeController()
        await controller.begin()
        await controller.settled()
        controller.toggleListening()
        await waitUntil { listener.startCount == 2 }
        listener.deliver("my name is dale")
        await controller.settled()
        XCTAssertEqual(controller.conversation.values.name, "Dale")
        XCTAssertEqual(controller.conversation.currentField, .passID)
        XCTAssertEqual(controller.heardLine, "my name is dale")
    }

    func testSilenceEndsTheTurnWithoutReopeningTheMicrophone() async {
        let (controller, _, listener) = makeController()
        await controller.begin()
        await controller.settled()
        XCTAssertEqual(listener.startCount, 1, "a quiet turn must not loop")
        XCTAssertFalse(controller.isListening)
    }

    func testMutedPromptsStayOnScreenAndTheMicrophoneOpensAtOnce() async {
        let (controller, speech, listener) = makeController()
        controller.isMuted = true
        await controller.begin()
        await controller.settled()
        XCTAssertTrue(speech.spoken.isEmpty)
        XCTAssertEqual(listener.startCount, 1)
        XCTAssertTrue(controller.promptLine.hasSuffix("What should I call you?"))
    }

    func testDeniedMicrophoneShowsOneLineAndStillAcceptsTypedAnswers() async {
        let (controller, speech, listener) = makeController(allowed: false)
        await controller.begin()
        await controller.settled()
        XCTAssertEqual(controller.problem, "Microphone access is off.")
        XCTAssertEqual(controller.statusText, "Microphone access is off.")
        XCTAssertEqual(listener.startCount, 0)
        XCTAssertEqual(speech.spoken.count, 1)
        await type(controller, "Dale")
        XCTAssertEqual(controller.conversation.currentField, .passID)
        controller.switchToTyping()
        XCTAssertEqual(controller.outcome, .manual(controller.conversation.values, focus: .passID))
    }

    func testTwoMissesStopTheMicrophoneFromReopening() async {
        let (controller, speech, listener) = makeController()
        await controller.begin()
        await controller.settled()
        await type(controller, "123")
        XCTAssertEqual(speech.spoken.last, VoiceSetupPrompts.hint(.name))
        XCTAssertEqual(listener.startCount, 2)
        await type(controller, "456")
        XCTAssertEqual(speech.spoken.last, VoiceSetupPrompts.offerTyping)
        XCTAssertEqual(listener.startCount, 2, "typing was offered, so the microphone waits for a tap")
    }

    func testSkipAndBackButtonsMoveThroughTheQuestions() async {
        let (controller, _, _) = makeController()
        await controller.begin()
        await controller.settled()
        await type(controller, "Dale")
        controller.skip()
        await controller.settled()
        XCTAssertEqual(controller.conversation.currentField, .handicap)
        XCTAssertTrue(controller.conversation.values.skipped.contains(.passID))
        controller.back()
        await controller.settled()
        XCTAssertEqual(controller.conversation.currentField, .passID)
    }

    func testTappingACapturedRowHandsItToTheManualForm() async {
        let (controller, _, _) = makeController()
        await controller.begin()
        await controller.settled()
        await type(controller, "Dale")
        controller.editByHand(.name)
        XCTAssertEqual(controller.outcome, .manual(controller.conversation.values, focus: .name))
    }

    func testRepeatSpeaksTheQuestionAgain() async {
        let (controller, speech, _) = makeController()
        await controller.begin()
        await controller.settled()
        controller.repeatPrompt()
        await controller.settled()
        XCTAssertEqual(speech.spoken.last, "What should I call you?")
    }

    func testShutdownClosesTheMicrophoneAndHandsTheEngineBack() async {
        let (controller, speech, listener) = makeController()
        await controller.begin()
        await controller.settled()
        let stops = speech.stopCount
        controller.shutdown()
        XCTAssertEqual(listener.releaseCount, 1)
        XCTAssertGreaterThan(speech.stopCount, stops)
        XCTAssertFalse(listener.isListening)
    }

    // MARK: Saving into the session

    private let suite = "spokane-voice-setup-tests-\(UUID().uuidString)"

    deinit {
        let name = suite
        UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name))
    }

    private func makeSession() -> GolferSession {
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(suite)
        return GolferSession(
            app: AppSessionModel(), arguments: [],
            profileStore: UserDefaultsProfileStore(defaults: defaults),
            journalStore: JSONFileJournalStore(url: directory.appendingPathComponent("journal.json")),
            defaults: defaults, speaker: FakeVoiceOutput(isRoutePrivate: false)
        )
    }

    private var captured: VoiceSetupValues {
        VoiceSetupValues(
            name: "Dale", coursePassID: "1234", handicap: VoiceHandicap(tenths: 124, range: .elevenToFifteen),
            homeCourse: .downriver, driverYards: 250, typicalMiss: .right, favoriteGames: [.nassau, .skins]
        )
    }

    func testCompletingVoiceSetupSavesTheSameProfileTheManualFormFills() {
        let session = makeSession()
        XCTAssertTrue(session.showsOnboarding)
        session.completeVoiceSetup(captured)
        XCTAssertFalse(session.showsOnboarding)
        XCTAssertTrue(session.profile.onboarding.isComplete)
        XCTAssertFalse(session.profile.onboarding.wasSkipped)
        XCTAssertEqual(session.profile.name, "Dale")
        XCTAssertEqual(session.profile.coursePassID, "1234")
        XCTAssertEqual(session.profile.handicapRange, .elevenToFifteen)
        XCTAssertEqual(session.profile.homeCourse, .downriver)
        XCTAssertEqual(session.profile.driverYards, 250)
        XCTAssertEqual(session.profile.typicalMiss, .right)
        XCTAssertEqual(session.profile.favoriteGames.map(\.kind), [.nassau, .skins])
    }

    func testSwitchingToTypingKeepsWhatWasCapturedAndOpensTheFocusedStep() {
        let session = makeSession()
        session.continueSetupByHand(captured, focus: .driver)
        XCTAssertTrue(session.showsOnboarding)
        XCTAssertEqual(session.onboardingStage, .step)
        XCTAssertEqual(session.profile.onboarding.currentStep, .bagAndMiss)
        XCTAssertEqual(session.profile.name, "Dale")
        XCTAssertEqual(session.profile.driverYards, 250)
    }

    func testSwitchingToTypingFromTheReviewOpensTheManualSummary() {
        let session = makeSession()
        session.continueSetupByHand(captured, focus: nil)
        XCTAssertTrue(session.showsOnboarding)
        XCTAssertEqual(session.onboardingStage, .summary)
        session.finishOnboarding()
        XCTAssertFalse(session.showsOnboarding)
    }
}
