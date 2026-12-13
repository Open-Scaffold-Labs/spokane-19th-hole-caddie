import Foundation
import Observation
@preconcurrency import Speech
@preconcurrency import AVFAudio

/// Forwards audio-thread buffers to whichever recognition request is current. Locked because the tap runs off the main thread.
private final class AudioRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func setRequest(_ newRequest: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        defer { lock.unlock() }
        request = newRequest
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        request?.append(buffer)
    }
}

/// On-device speech to text for the Voice Caddie: hold-to-talk and the "Hey Spokane" active-round listener.
/// Recognition never falls back to a server; if the phone cannot do it on device, the engine says so and stops.
@MainActor
@Observable
final class SpokaneVoiceEngine {
    enum State: Equatable {
        case idle, listening, wakeListening, unavailable(String)
    }

    private enum Mode {
        case none, pushToTalk, finishing, wake
    }

    private enum EngineError: Error {
        case onDeviceUnavailable, noInput
    }

    static let wakePhrase = "hey spokane"
    static let deniedMessage = "Speech or microphone access is off. Turn both on in Settings to talk to your caddie."
    static let onDeviceMessage = "On-device speech is not available on this iPhone. Type it instead."
    static let micMessage = "Couldn't start the microphone. Try again."

    private(set) var state: State = .idle
    private(set) var partialTranscript: String = ""
    private(set) var isAuthorized = false
    /// Called on the main actor with the final transcript of one utterance (push-to-talk release, or wake phrase followed by about 1.2 s of silence).
    var onFinalTranscript: ((String) -> Void)?

    private let engine = AVAudioEngine()
    private let box = AudioRequestBox()
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var mode: Mode = .none
    @ObservationIgnored private var wakeEnabled = false
    @ObservationIgnored private var tapInstalled = false
    @ObservationIgnored private var sessionActive = false
    @ObservationIgnored private var latestTranscript = ""
    @ObservationIgnored private var wakeCommand = ""
    @ObservationIgnored private var consecutiveFailures = 0
    @ObservationIgnored private var silenceTask: Task<Void, Never>?
    @ObservationIgnored private var restartTask: Task<Void, Never>?
    @ObservationIgnored private var finishTask: Task<Void, Never>?

    init() {
        isAuthorized = SFSpeechRecognizer.authorizationStatus() == .authorized
            && AVAudioApplication.shared.recordPermission == .granted
    }

    /// True while the "Hey Spokane" listener is asked to run (it may still be waiting on permission).
    var isWakeEnabled: Bool { wakeEnabled }

    var isOnDeviceAvailable: Bool {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en_US")) else { return false }
        return recognizer.isAvailable && recognizer.supportsOnDeviceRecognition
    }

    func requestAuthorization() async -> Bool {
        let speechStatus = await Self.requestSpeechStatus()
        let micGranted = await Self.requestMicrophone()
        isAuthorized = speechStatus == .authorized && micGranted
        if !isAuthorized { state = .unavailable(Self.deniedMessage) }
        return isAuthorized
    }

    // MARK: Push to talk

    /// Hold-to-talk begin.
    func startPushToTalk() {
        guard isAuthorized else {
            state = .unavailable(Self.deniedMessage)
            return
        }
        guard isOnDeviceAvailable else {
            state = .unavailable(Self.onDeviceMessage)
            return
        }
        guard mode != .pushToTalk, mode != .finishing else { return }
        stopPipeline()
        partialTranscript = ""
        latestTranscript = ""
        do {
            try activateSession()
            try startRecognitionTask()
            try startEngine()
            mode = .pushToTalk
            state = .listening
        } catch {
            stopPipeline()
            fail(error)
        }
    }

    /// Hold-to-talk release. Waits briefly for the final result, then delivers the best transcript.
    func stopPushToTalk() {
        guard mode == .pushToTalk else { return }
        mode = .finishing
        box.setRequest(nil)
        request?.endAudio()
        stopEngine()
        finishTask?.cancel()
        finishTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            self?.deliverPushToTalk()
        }
    }

    private func deliverPushToTalk() {
        guard mode == .finishing else { return }
        let text = latestTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        stopPipeline()
        partialTranscript = ""
        state = .idle
        if !text.isEmpty { onFinalTranscript?(text) }
        if wakeEnabled { startWakePipeline() }
    }

    // MARK: Wake word

    /// "Hey Spokane" listening for an active round.
    func setWakeWordEnabled(_ enabled: Bool) {
        if enabled {
            guard isAuthorized else {
                state = .unavailable(Self.deniedMessage)
                return
            }
            guard isOnDeviceAvailable else {
                state = .unavailable(Self.onDeviceMessage)
                return
            }
            wakeEnabled = true
            if mode == .none { startWakePipeline() }
        } else {
            wakeEnabled = false
            if mode == .wake {
                stopPipeline()
                partialTranscript = ""
            }
            if state == .wakeListening { state = .idle }
        }
    }

    /// Closes the microphone and the audio session now: push to talk, the wake listener, every timer and task.
    func stopEverything() {
        wakeEnabled = false
        stopPipeline()
        partialTranscript = ""
        latestTranscript = ""
        state = .idle
    }

    private func startWakePipeline() {
        consecutiveFailures = 0
        wakeCommand = ""
        do {
            try activateSession()
            try startRecognitionTask()
            try startEngine()
            mode = .wake
            state = .wakeListening
            scheduleWakeRestart()
        } catch {
            wakeEnabled = false
            stopPipeline()
            fail(error)
        }
    }

    private func scheduleWakeRestart() {
        restartTask?.cancel()
        restartTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(50))
            guard !Task.isCancelled else { return }
            self?.restartWakeRecognition()
        }
    }

    /// Recognition tasks time out after about a minute, so the wake listener swaps in a fresh one. The microphone stays open.
    private func restartWakeRecognition() {
        guard mode == .wake else { return }
        silenceTask?.cancel()
        silenceTask = nil
        wakeCommand = ""
        partialTranscript = ""
        do {
            try startRecognitionTask()
            scheduleWakeRestart()
        } catch {
            wakeEnabled = false
            stopPipeline()
            fail(error)
        }
    }

    private func processWake(_ text: String) {
        guard let range = text.range(of: Self.wakePhrase, options: [.caseInsensitive, .backwards]) else {
            partialTranscript = ""
            return
        }
        let separators = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let command = String(text[range.upperBound...]).trimmingCharacters(in: separators)
        partialTranscript = command
        guard command != wakeCommand else { return }
        wakeCommand = command
        silenceTask?.cancel()
        guard !command.isEmpty else { return }
        silenceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            self?.deliverWakeCommand()
        }
    }

    private func deliverWakeCommand() {
        guard mode == .wake else { return }
        let text = wakeCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        wakeCommand = ""
        partialTranscript = ""
        onFinalTranscript?(text)
        restartWakeRecognition()
    }

    // MARK: Recognition results

    private func handleResult(text: String, isFinal: Bool, failed: Bool, generation resultGeneration: Int) {
        guard resultGeneration == generation else { return }
        if !text.isEmpty {
            latestTranscript = text
            consecutiveFailures = 0
        }
        switch mode {
        case .none:
            break
        case .pushToTalk:
            partialTranscript = text
        case .finishing:
            partialTranscript = text
            if isFinal || failed { deliverPushToTalk() }
        case .wake:
            if !text.isEmpty { processWake(text) }
            if isFinal || failed {
                if failed && text.isEmpty { consecutiveFailures += 1 }
                if consecutiveFailures > 3 {
                    wakeEnabled = false
                    stopPipeline()
                    state = .unavailable(Self.micMessage)
                } else if !wakeCommand.isEmpty {
                    deliverWakeCommand()
                } else {
                    restartWakeRecognition()
                }
            }
        }
    }

    // MARK: Pipeline

    private func activateSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetooth, .allowBluetoothA2DP, .duckOthers])
        try session.setActive(true)
        sessionActive = true
    }

    private func startRecognitionTask() throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en_US")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw EngineError.onDeviceUnavailable
        }
        cancelCurrentTask()
        let newRequest = SFSpeechAudioBufferRecognitionRequest()
        newRequest.requiresOnDeviceRecognition = true
        newRequest.shouldReportPartialResults = true
        newRequest.taskHint = .dictation
        generation += 1
        let currentGeneration = generation
        self.recognizer = recognizer
        request = newRequest
        task = Self.makeTask(recognizer: recognizer, request: newRequest) { [weak self] text, isFinal, failed in
            Task { @MainActor [weak self] in
                self?.handleResult(text: text, isFinal: isFinal, failed: failed, generation: currentGeneration)
            }
        }
        box.setRequest(newRequest)
    }

    private func cancelCurrentTask() {
        generation += 1
        box.setRequest(nil)
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
    }

    private func startEngine() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw EngineError.noInput }
        input.removeTap(onBus: 0)
        Self.installTap(on: input, format: format, box: box)
        tapInstalled = true
        engine.prepare()
        try engine.start()
    }

    private func stopEngine() {
        if engine.isRunning { engine.stop() }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
    }

    /// Removes the tap, stops the engine, cancels the task and timers, and releases the audio session.
    private func stopPipeline() {
        silenceTask?.cancel()
        restartTask?.cancel()
        finishTask?.cancel()
        silenceTask = nil
        restartTask = nil
        finishTask = nil
        cancelCurrentTask()
        stopEngine()
        mode = .none
        wakeCommand = ""
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionActive = false
        }
    }

    private func fail(_ error: Error) {
        if let engineError = error as? EngineError, engineError == .onDeviceUnavailable {
            state = .unavailable(Self.onDeviceMessage)
        } else {
            state = .unavailable(Self.micMessage)
        }
    }

    // MARK: Off-main bridges

    /// Built in a nonisolated context so the closures are not tied to the main actor; Apple calls them on other queues.
    private nonisolated static func installTap(on node: AVAudioInputNode, format: AVAudioFormat, box: AudioRequestBox) {
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            box.append(buffer)
        }
    }

    private nonisolated static func makeTask(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        handler: @escaping @Sendable (String, Bool, Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let isFinal = result?.isFinal ?? false
            handler(text, isFinal, error != nil)
        }
    }

    private nonisolated static func requestSpeechStatus() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    private nonisolated static func requestMicrophone() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}
