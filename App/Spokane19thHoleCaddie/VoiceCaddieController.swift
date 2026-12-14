import Foundation
import Observation
import SpokaneGolfCore

/// One parsed phrase waiting in the confirmation chip.
struct VoiceDraft: Equatable, Identifiable {
    let id = UUID()
    let transcript: String
    let outcome: ParseOutcome
    let autoCommits: Bool

    var command: ParsedVoiceCommand { outcome.command }

    /// Short readable line for the chip, for example "7i · 150 out · short right".
    var summary: String {
        switch outcome.command {
        case let .shot(shot): return shot.summary.isEmpty ? "Shot" : shot.summary
        case let .holeResult(hole): return hole.summary
        case let .note(text): return "Note: \(text)"
        case let .editLastClub(club): return "Change last club to \(club.displayName.lowercased())"
        default: return transcript
        }
    }
}

/// Runs the Voice Caddie loop: transcript in, parsed draft in the chip, commit on a tap or after five quiet seconds,
/// reply out (spoken only on a private audio route, otherwise text and a haptic). The parser and reply wording live in
/// Core; this class only sequences them. It never talks to the network.
@MainActor
@Observable
final class VoiceCaddieController {
    private(set) var draft: VoiceDraft?
    private(set) var lastReply: VoiceReply?
    private(set) var statusLine: String = "Hold to talk, or type below."
    private(set) var pendingQuestion: VoiceQuestion?
    /// Counts up each time a reply wants a haptic tap; views watch this with `sensoryFeedback`.
    private(set) var hapticTick = 0
    private(set) var hapticKind: ReplyHaptic = .none
    /// Most recent onboarding sentence, for the onboarding screens to read.
    private(set) var lastIntake: OnboardingIntake?
    var typedText = ""
    var intent: VoiceContext.Intent = .round
    /// Where the app is right now. The microphone is only ever open while this is `.active`.
    private(set) var phase: VoiceListeningPolicy.Phase = .active

    let engine: SpokaneVoiceEngine
    private let output: any VoiceReplyOutput
    private weak var session: GolferSession?
    private let parser = VoiceCaddieParser()
    private var pendingHole: HoleDraft?
    private var pendingShot: ShotDraft?
    private var autoCommitTask: Task<Void, Never>?

    static let autoCommitSeconds = 5

    init(session: GolferSession, engine: SpokaneVoiceEngine, output: any VoiceReplyOutput) {
        self.session = session
        self.engine = engine
        self.output = output
        engine.onFinalTranscript = { [weak self] text in
            self?.submit(text)
        }
    }

    // MARK: Input

    func submitTyped() {
        let text = typedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        typedText = ""
        submit(text)
    }

    func beginHoldToTalk() {
        autoCommitTask?.cancel()
        Task { [weak self] in
            guard let self else { return }
            if !self.engine.isAuthorized { _ = await self.engine.requestAuthorization() }
            self.engine.startPushToTalk()
            if case let .unavailable(message) = self.engine.state { self.statusLine = message }
        }
    }

    func endHoldToTalk() {
        engine.stopPushToTalk()
    }

    func refreshWake() {
        guard let session else { return }
        let enabled = VoiceListeningPolicy.shouldListenForWakePhrase(
            heySpokaneEnabled: session.profile.voice.heySpokaneEnabled, roundActive: session.isRoundActive, phase: phase
        )
        engine.setWakeWordEnabled(enabled)
        session.locationManager.setBackgroundUpdatesAllowed(session.isRoundActive)
    }

    /// The app moved to the foreground, inactive (Control Center, a call, the app switcher) or the background.
    /// Leaving the foreground closes the microphone at once; coming back restarts "Hey Spokane" only if the golfer
    /// turned it on and a round is active.
    func appPhaseChanged(_ newPhase: VoiceListeningPolicy.Phase) {
        phase = newPhase
        if VoiceListeningPolicy.mayHoldMicrophone(phase: newPhase) {
            refreshWake()
        } else {
            stopListening()
        }
    }

    /// Stops the "Hey Spokane" listener, hold to talk and the audio session immediately.
    func stopListening() {
        engine.stopEverything()
        statusLine = "Hold to talk, or type below."
    }

    func reset() {
        autoCommitTask?.cancel()
        draft = nil
        lastReply = nil
        pendingQuestion = nil
        pendingHole = nil
        pendingShot = nil
        typedText = ""
        statusLine = "Hold to talk, or type below."
        engine.stopEverything()
    }

    // MARK: Parsing

    var context: VoiceContext {
        guard let session else { return VoiceContext(intent: intent) }
        return VoiceContext(
            intent: intent, currentHole: session.currentHole, par: session.currentPar, bagClubs: session.profile.clubs,
            competitionMode: session.competitionMode, pendingQuestion: pendingQuestion, pendingHole: pendingHole, pendingShot: pendingShot
        )
    }

    func submit(_ transcript: String) {
        guard let session else { return }
        autoCommitTask?.cancel()
        let outcome = parser.parse(transcript, context: context)
        session.logUtterance(transcript, confidence: outcome.confidence)
        session.updateProfile { $0.onboarding.triedVoiceCaddie = true }

        if outcome.isLowConfidence, case .unknown = outcome.command {
            present(reply: VoiceReply(text: VoiceCaddieReplyBuilder.didNotCatch, haptic: .shortTap))
            statusLine = "Heard: \"\(transcript)\""
            return
        }
        switch outcome.command {
        case .shot, .holeResult, .note, .editLastClub:
            stage(outcome, transcript: transcript)
        case .undo:
            clearPending()
            draft = nil
            _ = session.undoLast()
            present(reply: VoiceCaddieReplyBuilder.loggedReply(for: .undo))
        case .redo:
            _ = session.redoLast()
            present(reply: VoiceCaddieReplyBuilder.loggedReply(for: .redo))
        case let .setHole(hole):
            session.selectHole(hole)
            present(reply: VoiceCaddieReplyBuilder.holeReply(hole: hole))
        case .nextHole:
            session.selectHole(min(session.currentHole + 1, ScoreRules.holeRange.upperBound))
            present(reply: VoiceCaddieReplyBuilder.holeReply(hole: session.currentHole))
        case let .query(query):
            answer(query)
        case let .setCompetitionMode(on):
            session.requestCompetitionMode(on)
            present(reply: on ? VoiceCaddieReplyBuilder.loggedReply(for: .setCompetitionMode(true)) : VoiceReply(text: "Tap to confirm turning competition mode off.", haptic: .shortTap))
        case let .onboarding(intake):
            lastIntake = intake
            present(reply: VoiceCaddieReplyBuilder.loggedReply(for: .onboarding(intake)))
        case .unknown:
            present(reply: VoiceReply(text: VoiceCaddieReplyBuilder.didNotCatch, haptic: .shortTap))
        }
    }

    private func answer(_ query: VoiceQuery) {
        guard let session else { return }
        switch query {
        case .distanceToPin:
            Task { [weak self] in
                guard let self else { return }
                let reply = await session.measureDistance()
                self.present(reply: reply)
            }
        case .whichHole:
            present(reply: VoiceCaddieReplyBuilder.holeReply(hole: session.currentHole))
        case .clubSuggestion:
            // Core refuses in Competition Mode; the club is not even looked up in that case.
            let club = session.competitionMode ? nil : session.suggestedClub
            present(reply: VoiceCaddieReplyBuilder.clubReply(club: club, competitionMode: session.competitionMode))
        case .repeatLast:
            if let lastReply { present(reply: lastReply) }
        }
    }

    private func stage(_ outcome: ParseOutcome, transcript: String) {
        let draft = VoiceDraft(transcript: transcript, outcome: outcome, autoCommits: outcome.canAutoCommit)
        self.draft = draft
        if let question = outcome.needsQuestion {
            pendingQuestion = question
            if case let .holeResult(hole) = outcome.command { pendingHole = hole }
            if case let .shot(shot) = outcome.command { pendingShot = shot }
            statusLine = question.text
            present(reply: VoiceCaddieReplyBuilder.questionReply(question))
            return
        }
        clearPending()
        let seconds = session?.profile.voice.autoCommitSeconds ?? Self.autoCommitSeconds
        statusLine = draft.autoCommits ? "Logging in \(seconds) seconds. Edit or Undo to stop it." : "Tap Log to save it, or Edit to fix it."
        if draft.autoCommits { startAutoCommit(for: draft.id) }
    }

    private func startAutoCommit(for id: UUID) {
        autoCommitTask?.cancel()
        let seconds = session?.profile.voice.autoCommitSeconds ?? Self.autoCommitSeconds
        autoCommitTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.draft?.id == id else { return }
            // The timer pauses while the golfer is speaking.
            if self.engine.state == .listening { self.startAutoCommit(for: id); return }
            self.commitDraft()
        }
    }

    private func clearPending() {
        pendingQuestion = nil
        pendingHole = nil
        pendingShot = nil
    }

    // MARK: Chip actions

    func commitDraft() {
        guard let session, let draft else { return }
        autoCommitTask?.cancel()
        // A hole score still waiting on its par has nothing to commit yet.
        if draft.outcome.needsQuestion != nil { return }
        switch draft.command {
        case let .editLastClub(club):
            _ = session.editLastShotClub(club)
        case let .shot(shot):
            session.commit(.shot(shot))
        case let .holeResult(hole):
            session.commit(.holeResult(hole))
        case let .note(text):
            session.commit(.note(text))
        default:
            break
        }
        self.draft = nil
        clearPending()
        statusLine = "Logged."
        present(reply: VoiceCaddieReplyBuilder.loggedReply(for: draft.command))
    }

    /// Edit puts the phrase back in the text box and drops the draft, so nothing is logged until it is sent again.
    func editDraft() {
        autoCommitTask?.cancel()
        guard let draft else { return }
        typedText = draft.transcript
        self.draft = nil
        clearPending()
        statusLine = "Fix the text, then send it again."
    }

    /// Undo on the chip drops an uncommitted draft; with no draft it takes back the last logged entry.
    func undo() {
        autoCommitTask?.cancel()
        if draft != nil {
            draft = nil
            clearPending()
            statusLine = "Dropped. Nothing was logged."
            present(reply: VoiceReply(text: "Dropped.", haptic: .shortTap))
        } else if session?.undoLast() == true {
            statusLine = "Undone."
            present(reply: VoiceCaddieReplyBuilder.loggedReply(for: .undo))
        } else {
            statusLine = "Nothing to undo."
        }
    }

    // MARK: Output

    func present(reply: VoiceReply) {
        lastReply = reply
        guard !reply.text.isEmpty else { return }
        let allowSpeaker = session?.profile.voice.speakOnPhoneSpeaker ?? false
        let spoke = output.speak(reply.spoken, allowPhoneSpeaker: allowSpeaker)
        if !spoke, reply.haptic != .none {
            hapticKind = reply.haptic
            hapticTick += 1
        }
    }

    func consumeIntake() -> OnboardingIntake? {
        defer { lastIntake = nil }
        return lastIntake
    }
}
