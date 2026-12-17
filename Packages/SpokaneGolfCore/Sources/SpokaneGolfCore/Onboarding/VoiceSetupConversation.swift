import Foundation

/// The voice setup conversation as a plain state machine: text or a tap goes in, a new state and one effect come out.
/// It never touches the microphone, the speaker or the profile, so the whole flow is unit tested. The screen speaks each
/// `.speak` line, listens afterwards when `listensAfterSpeaking` is true, and saves on `.finished`.
public struct VoiceSetupConversation: Equatable, Sendable {
    /// After this many misses in a row on one question, typing is offered and the microphone stops reopening by itself.
    public static let missesBeforeTypingOffer = 2

    public private(set) var phase: VoiceSetupPhase
    public private(set) var values: VoiceSetupValues
    public private(set) var misses = 0
    public private(set) var offerTyping = false
    private var started = false
    private var returnsToReview = false
    private var resumesAtFirstUnanswered = false

    public init(values: VoiceSetupValues = VoiceSetupValues()) {
        self.values = values
        self.phase = .question(.name)
    }

    /// The question being asked, or nil in the review and after the end.
    public var currentField: VoiceSetupField? {
        if case let .question(field) = phase { return field }
        return nil
    }

    public var isFinished: Bool { phase == .finished || phase == .switchedToManual }

    /// What "repeat" says: the plain question, or the review read out again.
    public var currentPrompt: String {
        switch phase {
        case let .question(field): return VoiceSetupPrompts.question(field)
        case .review: return VoiceSetupPrompts.reviewSpeech(values)
        case .finished, .switchedToManual: return ""
        }
    }

    /// False once typing has been offered, so the microphone waits for a tap instead of looping.
    public var listensAfterSpeaking: Bool { !offerTyping && !isFinished }

    public var canGoBack: Bool {
        switch phase {
        case let .question(field): return field.previous != nil || returnsToReview
        case .review: return true
        case .finished, .switchedToManual: return false
        }
    }

    public var canSkip: Bool {
        if case let .question(field) = phase { return !field.isRequired }
        return false
    }

    // MARK: Events

    public mutating func handle(_ event: VoiceSetupEvent) -> VoiceSetupEffect {
        if isFinished { return .idle }
        switch event {
        case .start:
            if !started {
                started = true
                return .speak("\(VoiceSetupPrompts.greeting) \(currentPrompt)")
            }
            return .speak(currentPrompt)
        case .switchToTyping:
            return switchToManual(focus: currentField)
        case let .editByHand(field):
            return switchToManual(focus: field)
        case .repeatPrompt:
            return .speak(currentPrompt)
        case .back:
            return goBack()
        case .skip:
            return skip()
        case .confirm:
            guard phase == .review else { return .listen }
            return finish()
        case let .heard(text):
            return hear(text)
        }
    }

    // MARK: Hearing

    private static let typingPhrases = [
        "switch to typing", "type instead", "type it in", "let me type", "ill type", "use the keyboard", "enter by hand",
        "switch to manual", "typing instead", "switch to keyboard", "switch to the keyboard", "i want to type", "type it",
    ]
    private static let repeatPhrases: Set<String> = [
        "repeat", "repeat that", "repeat it", "repeat the question", "say that again", "say it again", "say again", "again",
        "pardon", "come again", "what was that", "can you repeat that", "can you say that again",
    ]
    private static let backPhrases: Set<String> = [
        "back", "go back", "previous", "previous question", "go to previous", "go to the previous question", "last question",
        "back up", "take me back", "go back one",
    ]
    private static let changeVerbs: Set<String> = ["change", "edit", "fix", "redo", "update", "correct"]
    private static let leadIns: Set<String> = ["no", "nope", "actually", "wait", "um", "uh", "well", "yeah", "but", "hold", "on", "okay", "ok"]
    private static let fieldAliases: [(field: VoiceSetupField, aliases: [[String]])] = [
        (.passID, [["pass"], ["id"]]),
        (.name, [["name"]]),
        (.handicap, [["handicap"], ["index"]]),
        (.homeCourse, [["home"], ["course"]]),
        (.driver, [["driver"], ["drive"], ["distance"], ["yardage"], ["yards"]]),
        (.miss, [["miss"]]),
        (.games, [["games"], ["game"], ["favorite"], ["favorites"]]),
    ]
    private static let confirmExact: Set<String> = [
        "yes", "yeah", "yep", "yup", "sure", "correct", "right", "ok", "okay", "good", "perfect", "thats it", "go ahead", "do it",
        "thats right", "thats correct", "thats good", "all good", "all set", "save", "save it", "save that", "confirm", "finish",
        "finished", "done", "looks right", "looks good", "looks good to me", "sounds good", "yes save it", "yes that is right",
    ]

    private mutating func hear(_ text: String) -> VoiceSetupEffect {
        let normalized = VoiceSetupParser.normalize(text)
        if normalized.isEmpty { return .listen }
        if Self.typingPhrases.contains(where: { normalized.contains($0) }) { return switchToManual(focus: currentField) }
        if Self.repeatPhrases.contains(normalized) { return .speak(currentPrompt) }
        if Self.backPhrases.contains(normalized) { return goBack() }
        let tokens = normalized.split(separator: " ").map(String.init)
        if let target = changeTarget(tokens, allowBareField: phase == .review) { return jump(to: target) }
        switch phase {
        case let .question(field): return answer(field, text)
        case .review: return hearReview(normalized, tokens)
        case .finished, .switchedToManual: return .idle
        }
    }

    /// "change handicap", "no, change the driver". In the review a bare field name ("handicap") also counts.
    private func changeTarget(_ tokens: [String], allowBareField: Bool) -> VoiceSetupField? {
        var rest = tokens[...]
        while let first = rest.first, Self.leadIns.contains(first), rest.count > 1 { rest = rest.dropFirst() }
        if let first = rest.first, Self.changeVerbs.contains(first) {
            return field(in: Array(rest.dropFirst()))
        }
        if allowBareField, rest.count <= 3 { return field(in: Array(rest)) }
        return nil
    }

    private func field(in tokens: [String]) -> VoiceSetupField? {
        for entry in Self.fieldAliases where entry.aliases.contains(where: { VoiceSetupParser.find($0, in: tokens) != nil }) {
            return entry.field
        }
        return nil
    }

    private mutating func hearReview(_ normalized: String, _ tokens: [String]) -> VoiceSetupEffect {
        if Self.confirmExact.contains(normalized) || normalized.contains("looks good") || normalized.contains("save it") {
            return finish()
        }
        if let first = tokens.first, first == "no" || first == "nope" {
            return .speak(VoiceSetupPrompts.changePrompt)
        }
        return miss(hint: VoiceSetupPrompts.reviewHint)
    }

    // MARK: Answers

    private mutating func answer(_ field: VoiceSetupField, _ text: String) -> VoiceSetupEffect {
        switch field {
        case .name:
            switch VoiceSetupParser.parseName(text) {
            case let .value(value): values.clear(.name); values.name = value
            case .skipped: return miss(hint: VoiceSetupPrompts.nameNeeded)
            case .notUnderstood: return miss(hint: VoiceSetupPrompts.hint(.name))
            }
        case .passID:
            switch VoiceSetupParser.parsePassID(text) {
            case let .value(value): values.clear(.passID); values.coursePassID = value
            case .skipped: values.skip(.passID)
            case .notUnderstood: return miss(hint: VoiceSetupPrompts.hint(.passID))
            }
        case .handicap:
            switch VoiceSetupParser.parseHandicap(text) {
            case let .value(value): values.clear(.handicap); values.handicap = value
            case .skipped: values.skip(.handicap)
            case .notUnderstood: return miss(hint: VoiceSetupPrompts.hint(.handicap))
            }
        case .homeCourse:
            switch VoiceSetupParser.parseHomeCourse(text) {
            case let .value(value): values.clear(.homeCourse); values.homeCourse = value
            case .skipped: values.skip(.homeCourse)
            case .notUnderstood: return miss(hint: VoiceSetupPrompts.hint(.homeCourse))
            }
        case .driver:
            switch VoiceSetupParser.parseDriver(text) {
            case let .value(value): values.clear(.driver); values.driverYards = value
            case .skipped: values.skip(.driver)
            case .notUnderstood: return miss(hint: VoiceSetupPrompts.hint(.driver))
            }
        case .miss:
            switch VoiceSetupParser.parseMiss(text) {
            case let .value(value): values.clear(.miss); values.typicalMiss = value
            case .skipped: values.skip(.miss)
            case .notUnderstood: return miss(hint: VoiceSetupPrompts.hint(.miss))
            }
        case .games:
            switch VoiceSetupParser.parseGames(text) {
            case let .value(value): values.clear(.games); values.favoriteGames = value
            case .skipped: values.skip(.games)
            case .notUnderstood: return miss(hint: VoiceSetupPrompts.hint(.games))
            }
        }
        return accepted(field)
    }

    /// Counts a miss. The first one gets a rephrased hint; from the second on, typing is offered.
    private mutating func miss(hint: String) -> VoiceSetupEffect {
        misses += 1
        if misses >= Self.missesBeforeTypingOffer {
            offerTyping = true
            return .speak(VoiceSetupPrompts.offerTyping)
        }
        return .speak(hint)
    }

    private mutating func accepted(_ field: VoiceSetupField) -> VoiceSetupEffect {
        let ack = VoiceSetupPrompts.acknowledgement(field, values)
        misses = 0
        offerTyping = false
        if returnsToReview {
            returnsToReview = false
            phase = .review
            return .speak("\(ack) \(VoiceSetupPrompts.reviewSpeech(values))")
        }
        if resumesAtFirstUnanswered {
            resumesAtFirstUnanswered = false
            if let open = VoiceSetupField.allCases.first(where: { !values.isAnswered($0) }) {
                phase = .question(open)
                return .speak("\(ack) \(VoiceSetupPrompts.question(open))")
            }
            phase = .review
            return .speak("\(ack) \(VoiceSetupPrompts.reviewSpeech(values))")
        }
        if let next = field.next {
            phase = .question(next)
            return .speak("\(ack) \(VoiceSetupPrompts.question(next))")
        }
        phase = .review
        return .speak("\(ack) \(VoiceSetupPrompts.reviewSpeech(values))")
    }

    // MARK: Navigation

    private mutating func skip() -> VoiceSetupEffect {
        guard case let .question(field) = phase else { return .speak(VoiceSetupPrompts.reviewHint) }
        if field.isRequired { return miss(hint: VoiceSetupPrompts.nameNeeded) }
        values.skip(field)
        return accepted(field)
    }

    private mutating func goBack() -> VoiceSetupEffect {
        misses = 0
        offerTyping = false
        resumesAtFirstUnanswered = false
        switch phase {
        case let .question(field):
            if returnsToReview {
                returnsToReview = false
                phase = .review
                return .speak(currentPrompt)
            }
            guard let previous = field.previous else {
                return .speak("\(VoiceSetupPrompts.firstQuestion) \(VoiceSetupPrompts.question(field))")
            }
            phase = .question(previous)
            return .speak(VoiceSetupPrompts.question(previous))
        case .review:
            phase = .question(.games)
            return .speak(VoiceSetupPrompts.question(.games))
        case .finished, .switchedToManual:
            return .idle
        }
    }

    private mutating func jump(to field: VoiceSetupField) -> VoiceSetupEffect {
        misses = 0
        offerTyping = false
        if phase == .review {
            returnsToReview = true
        } else if currentField != field {
            resumesAtFirstUnanswered = true
        }
        phase = .question(field)
        return .speak(VoiceSetupPrompts.question(field))
    }

    private mutating func finish() -> VoiceSetupEffect {
        phase = .finished
        return .finished(values)
    }

    private mutating func switchToManual(focus: VoiceSetupField?) -> VoiceSetupEffect {
        phase = .switchedToManual
        return .switchToManual(values, focus: focus)
    }
}
