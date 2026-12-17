import Foundation
import Observation
import SpokaneGolfCore

/// Speaks voice setup prompts. `speak` returns when the sentence has been said, so the app never listens to itself.
@MainActor
protocol VoiceSetupSpeaking: AnyObject {
    /// True when the text was spoken, false when nothing could be spoken (the line stays on screen).
    func speak(_ text: String) async -> Bool
    func stop()
}

/// Listens for one spoken answer at a time.
@MainActor
protocol VoiceSetupListening: AnyObject {
    var partialTranscript: String { get }
    var isListening: Bool { get }
    /// A plain sentence saying why listening cannot work, or nil.
    var problem: String? { get }
    /// Asks for microphone and speech permission if needed. False when listening cannot run.
    func prepare() async -> Bool
    /// Starts one answer. `onFinal` gets the final transcript.
    func start(onFinal: @escaping @MainActor (String) -> Void)
    /// Ends the current answer and delivers what was heard.
    func finish()
    /// Closes the microphone without delivering anything.
    func cancel()
    /// Closes the microphone and gives the engine back to the Voice Caddie.
    func release()
}

/// Phone speaker or earbuds: the golfer chose voice setup, so prompts are spoken either way.
@MainActor
final class SpokaneSetupSpeech: VoiceSetupSpeaking {
    private let speaker = SpokaneSpeaker()

    func speak(_ text: String) async -> Bool {
        guard speaker.speak(text, allowPhoneSpeaker: true) else { return false }
        try? await Task.sleep(for: .milliseconds(250))
        while speaker.isSpeaking, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(120))
        }
        return true
    }

    func stop() { speaker.stop() }
}

/// The on-device speech engine the Voice Caddie already uses, lent to voice setup for the length of the setup.
@MainActor
final class EngineVoiceSetupListener: VoiceSetupListening {
    private let engine: SpokaneVoiceEngine
    private var previousHandler: ((String) -> Void)?
    private var capturedPrevious = false
    private var notice: String?

    init(engine: SpokaneVoiceEngine) {
        self.engine = engine
    }

    var partialTranscript: String { engine.partialTranscript }
    var isListening: Bool { engine.state == .listening }

    var problem: String? {
        if let notice { return notice }
        if case let .unavailable(message) = engine.state { return message }
        return nil
    }

    /// UI tests pass this so no system permission alert opens; setup then runs on typed answers.
    static let uiTestNoMicArgument = "-uiTestVoiceSetupNoMic"

    func prepare() async -> Bool {
        if ProcessInfo.processInfo.arguments.contains(Self.uiTestNoMicArgument) {
            notice = SpokaneVoiceEngine.deniedMessage
            return false
        }
        if !engine.isAuthorized { _ = await engine.requestAuthorization() }
        guard engine.isAuthorized else {
            notice = SpokaneVoiceEngine.deniedMessage
            return false
        }
        guard engine.isOnDeviceAvailable else {
            notice = SpokaneVoiceEngine.onDeviceMessage
            return false
        }
        return true
    }

    func start(onFinal: @escaping @MainActor (String) -> Void) {
        if !capturedPrevious {
            previousHandler = engine.onFinalTranscript
            capturedPrevious = true
        }
        engine.onFinalTranscript = { text in onFinal(text) }
        engine.startPushToTalk()
    }

    func finish() { engine.stopPushToTalk() }

    func cancel() { engine.stopEverything() }

    func release() {
        if capturedPrevious {
            engine.onFinalTranscript = previousHandler
            capturedPrevious = false
            previousHandler = nil
        }
        engine.stopEverything()
    }
}

/// Runs voice setup on this phone: speaks each prompt, listens for the answer, and feeds both into the pure
/// `VoiceSetupConversation` from SpokaneGolfCore. It owns no profile data; the screen saves `outcome` through the session.
@MainActor
@Observable
final class VoiceSetupController {
    enum Outcome: Equatable {
        case finished(VoiceSetupValues)
        case manual(VoiceSetupValues, focus: VoiceSetupField?)
    }

    private(set) var conversation = VoiceSetupConversation()
    private(set) var isSpeaking = false
    private(set) var isListening = false
    /// The last thing the app said, shown on screen whether or not it could be spoken.
    private(set) var promptLine = ""
    /// The last thing the golfer said or typed.
    private(set) var heardLine = ""
    private(set) var problem: String?
    private(set) var outcome: Outcome?
    var isMuted = false
    var typedText = ""

    /// Live words while the golfer is talking.
    var liveTranscript: String { isListening ? listener.partialTranscript : "" }

    private let speech: any VoiceSetupSpeaking
    private let listener: any VoiceSetupListening
    private let silenceSeconds: Double
    private let listenTimeoutSeconds: Double
    private let pollSeconds: Double
    @ObservationIgnored private var flow: Task<Void, Never>?

    init(
        speech: any VoiceSetupSpeaking, listener: any VoiceSetupListening,
        silenceSeconds: Double = 1.4, listenTimeoutSeconds: Double = 10, pollSeconds: Double = 0.2
    ) {
        self.speech = speech
        self.listener = listener
        self.silenceSeconds = silenceSeconds
        self.listenTimeoutSeconds = listenTimeoutSeconds
        self.pollSeconds = pollSeconds
    }

    // MARK: Screen state

    /// "Question 3 of 7", or "Review".
    var progressText: String {
        if let field = conversation.currentField { return "Question \(field.number) of \(VoiceSetupField.count)" }
        return "Review"
    }

    var statusText: String {
        if let problem { return problem }
        if isSpeaking { return "Speaking" }
        if isListening { return "Listening" }
        return "Tap the mic to answer"
    }

    var isReviewing: Bool { conversation.phase == .review }
    var question: String { conversation.currentPrompt }

    // MARK: Lifecycle

    /// Checks permission, then asks the first question. A problem is shown in one line and the golfer can still type
    /// answers or switch to the manual form.
    func begin() async {
        if !(await listener.prepare()) {
            problem = listener.problem ?? SpokaneVoiceEngine.deniedMessage
        }
        send(.start)
    }

    /// The app left the foreground or the screen went away: stop talking and close the microphone.
    func pause() {
        stopCurrent()
        isSpeaking = false
        isListening = false
    }

    func shutdown() {
        pause()
        listener.release()
    }

    /// Waits for the current prompt and listening turn to settle. For tests.
    func settled() async {
        await flow?.value
    }

    // MARK: Events

    func send(_ event: VoiceSetupEvent) {
        stopCurrent()
        run(conversation.handle(event))
    }

    func repeatPrompt() { send(.repeatPrompt) }
    func skip() { send(.skip) }
    func back() { send(.back) }
    func switchToTyping() { send(.switchToTyping) }
    func editByHand(_ field: VoiceSetupField) { send(.editByHand(field)) }
    func confirm() { send(.confirm) }

    func submitTyped() {
        let text = typedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        typedText = ""
        heard(text)
    }

    /// The mic button: ends the current answer, or opens the microphone for a new one.
    func toggleListening() {
        if isListening {
            listener.finish()
        } else if problem == nil {
            stopCurrent()
            startFlow(speaking: nil)
        }
    }

    // MARK: Running

    private func heard(_ text: String) {
        heardLine = text
        send(.heard(text))
    }

    private func run(_ effect: VoiceSetupEffect) {
        switch effect {
        case let .speak(text):
            promptLine = text
            startFlow(speaking: text)
        case .listen:
            startFlow(speaking: nil)
        case let .finished(values):
            outcome = .finished(values)
        case let .switchToManual(values, focus):
            outcome = .manual(values, focus: focus)
        case .idle:
            break
        }
    }

    private func stopCurrent() {
        flow?.cancel()
        flow = nil
        speech.stop()
        listener.cancel()
        isSpeaking = false
        isListening = false
    }

    private func startFlow(speaking text: String?) {
        flow = Task { [weak self] in
            guard let self else { return }
            if let text, !self.isMuted {
                self.isSpeaking = true
                _ = await self.speech.speak(text)
                self.isSpeaking = false
            }
            guard !Task.isCancelled, self.conversation.listensAfterSpeaking, self.problem == nil else { return }
            await self.listenOnce()
        }
    }

    /// Opens the microphone for one answer and closes it after a pause in speech, or when nothing is said for a while.
    private func listenOnce() async {
        listener.start { [weak self] text in self?.heard(text) }
        isListening = listener.isListening
        if !isListening {
            problem = listener.problem
            return
        }
        var lastPartial = ""
        var quiet = 0.0
        var waited = 0.0
        while !Task.isCancelled, listener.isListening {
            try? await Task.sleep(for: .seconds(pollSeconds))
            let partial = listener.partialTranscript
            if partial != lastPartial {
                lastPartial = partial
                quiet = 0
            } else {
                quiet += pollSeconds
            }
            waited += pollSeconds
            if !partial.isEmpty, quiet >= silenceSeconds {
                listener.finish()
                break
            }
            if partial.isEmpty, waited >= listenTimeoutSeconds {
                listener.finish()
                break
            }
        }
        if !Task.isCancelled { isListening = false }
    }
}
