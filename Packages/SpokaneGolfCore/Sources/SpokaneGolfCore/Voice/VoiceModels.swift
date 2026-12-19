import Foundation

/// Which side of the green a golfer usually misses on. Stored in the profile and used by the caddie.
public enum TypicalMiss: String, CaseIterable, Codable, Sendable, Identifiable {
    case left, right, short, long, straight

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .left: return "Left"
        case .right: return "Right"
        case .short: return "Short"
        case .long: return "Long"
        case .straight: return "Pretty straight"
        }
    }

    public init?(missDirection: MissDirection) {
        switch missDirection {
        case .left, .shortLeft, .longLeft, .pinHighLeft: self = .left
        case .right, .shortRight, .longRight, .pinHighRight: self = .right
        case .short: self = .short
        case .long: self = .long
        }
    }
}

public enum GIRValue: String, Codable, Sendable {
    case yes, no, inferredYes, inferredNo, unknown
}

/// One shot spoken by the golfer. Every field is optional except the hole; the parser fills what it heard.
public struct ShotDraft: Codable, Equatable, Sendable {
    public var hole: Int
    public var club: Club?
    /// Yards to the pin before the shot ("165 out").
    public var yardsToPinBefore: Int?
    /// How far the shot went ("driver, fairway, 265").
    public var shotLengthYards: Int?
    public var resultLie: LieType?
    /// Lie the ball was in when hit ("sand wedge from the bunker").
    public var startLie: LieType?
    public var miss: MissDirection?
    public var penaltyStrokes: Int
    /// Putt length in feet, only for the putter.
    public var puttLengthFeet: Int?
    /// Feet left to the hole after a non-putt shot ("sand wedge, 12 feet").
    public var leaveFeet: Int?
    /// True when the result changes the stroke count in a way that needs a tap, not just silence (out of bounds).
    public var requiresTapToCommit: Bool
    /// True when a bare number could not be placed with certainty (yards to the pin or shot length).
    public var distanceIsGuess: Bool
    public var note: String?

    public init(
        hole: Int, club: Club? = nil, yardsToPinBefore: Int? = nil, shotLengthYards: Int? = nil,
        resultLie: LieType? = nil, startLie: LieType? = nil, miss: MissDirection? = nil, penaltyStrokes: Int = 0,
        puttLengthFeet: Int? = nil, leaveFeet: Int? = nil, requiresTapToCommit: Bool = false,
        distanceIsGuess: Bool = false, note: String? = nil
    ) {
        self.hole = hole
        self.club = club
        self.yardsToPinBefore = yardsToPinBefore
        self.shotLengthYards = shotLengthYards
        self.resultLie = resultLie
        self.startLie = startLie
        self.miss = miss
        self.penaltyStrokes = penaltyStrokes
        self.puttLengthFeet = puttLengthFeet
        self.leaveFeet = leaveFeet
        self.requiresTapToCommit = requiresTapToCommit
        self.distanceIsGuess = distanceIsGuess
        self.note = note
    }

    /// Short spoken-style summary used by the confirmation chip, for example "7i · 150 out · short right".
    public var summary: String {
        var parts: [String] = []
        if let club { parts.append(club.shortName) }
        if let yardsToPinBefore { parts.append("\(yardsToPinBefore) out") }
        if let shotLengthYards { parts.append("\(shotLengthYards) yd") }
        if let puttLengthFeet { parts.append("\(puttLengthFeet) ft putt") }
        if let leaveFeet { parts.append("\(leaveFeet) ft left") }
        if let startLie { parts.append("from \(startLie.displayName)") }
        if let resultLie { parts.append(resultLie.displayName) }
        if let miss { parts.append(miss.displayName) }
        if penaltyStrokes > 0 { parts.append("+\(penaltyStrokes) penalty") }
        return parts.joined(separator: " · ")
    }
}

/// One hole result spoken by the golfer.
public struct HoleDraft: Codable, Equatable, Sendable {
    public var hole: Int
    /// Final strokes for the hole. Nil while the par is unknown and only a relative score ("double bogey") was heard.
    public var strokes: Int?
    /// Strokes relative to par as spoken ("birdie" = -1). Nil when the golfer gave an explicit count.
    public var relativeToPar: Int?
    public var putts: Int?
    public var greenInRegulation: GIRValue
    public var missDirection: MissDirection?
    public var penaltyStrokes: Int
    /// Length of the first putt on this hole, in feet. Optional; added for Strokes Gained & Putting.
    public var firstPuttFeet: Int?
    /// Where the tee shot finished on a par 4 or 5. Optional; added for Strokes Gained & Putting.
    public var fairwayResult: FairwayResult?

    public init(
        hole: Int, strokes: Int? = nil, relativeToPar: Int? = nil, putts: Int? = nil,
        greenInRegulation: GIRValue = .unknown, missDirection: MissDirection? = nil, penaltyStrokes: Int = 0,
        firstPuttFeet: Int? = nil, fairwayResult: FairwayResult? = nil
    ) {
        self.hole = hole
        self.strokes = strokes
        self.relativeToPar = relativeToPar
        self.putts = putts
        self.greenInRegulation = greenInRegulation
        self.missDirection = missDirection
        self.penaltyStrokes = penaltyStrokes
        self.firstPuttFeet = firstPuttFeet
        self.fairwayResult = fairwayResult
    }

    /// Fills `greenInRegulation` from strokes, putts and par when the golfer did not say it. A stated value always wins.
    public func inferringGIR(par: Int?) -> HoleDraft {
        var copy = self
        switch greenInRegulation {
        case .yes, .no, .inferredYes, .inferredNo: return copy
        case .unknown: break
        }
        guard let strokes, let putts, let par else { return copy }
        copy.greenInRegulation = (strokes - putts) <= (par - 2) ? .inferredYes : .inferredNo
        return copy
    }

    public var summary: String {
        var parts: [String] = []
        if let strokes { parts.append("Hole \(hole): \(strokes)") } else if let relativeToPar {
            parts.append("Hole \(hole): \(HoleDraft.relativeName(relativeToPar))")
        } else { parts.append("Hole \(hole)") }
        if let putts { parts.append("\(putts) \(putts == 1 ? "putt" : "putts")") }
        switch greenInRegulation {
        case .yes: parts.append("hit the green")
        case .no: parts.append("missed the green" + (missDirection.map { " \($0.displayName)" } ?? ""))
        case .inferredYes: parts.append("green in regulation (inferred)")
        case .inferredNo: parts.append("no green in regulation (inferred)")
        case .unknown: break
        }
        return parts.joined(separator: " · ")
    }

    public static func relativeName(_ relative: Int) -> String {
        switch relative {
        case ..<(-3): return "\(-relative) under"
        case -3: return "albatross"
        case -2: return "eagle"
        case -1: return "birdie"
        case 0: return "par"
        case 1: return "bogey"
        case 2: return "double bogey"
        case 3: return "triple bogey"
        default: return "\(relative) over"
        }
    }
}

public enum VoiceQuery: String, Codable, Sendable {
    case distanceToPin, whichHole, clubSuggestion, repeatLast
}

/// What an onboarding sentence told us ("I'm a 14 handicap, play Downriver, hit my driver 240, miss right").
public struct OnboardingIntake: Codable, Equatable, Sendable {
    public var handicap: Int?
    public var handicapRange: HandicapRange?
    public var course: SpokaneCourse?
    public var driverYards: Int?
    public var typicalMiss: TypicalMiss?

    public init(handicap: Int? = nil, handicapRange: HandicapRange? = nil, course: SpokaneCourse? = nil,
                driverYards: Int? = nil, typicalMiss: TypicalMiss? = nil) {
        self.handicap = handicap
        self.handicapRange = handicapRange
        self.course = course
        self.driverYards = driverYards
        self.typicalMiss = typicalMiss
    }

    public var filledSlotCount: Int {
        [handicapRange != nil, course != nil, driverYards != nil, typicalMiss != nil].filter { $0 }.count
    }
}

public enum ParsedVoiceCommand: Codable, Equatable, Sendable {
    case shot(ShotDraft)
    case holeResult(HoleDraft)
    case setHole(Int)
    case nextHole
    case undo
    case redo
    case editLastClub(Club)
    case note(String)
    case query(VoiceQuery)
    case setCompetitionMode(Bool)
    case onboarding(OnboardingIntake)
    case unknown(transcript: String)
}

/// A single short question the app asks instead of guessing.
public enum VoiceQuestion: Codable, Equatable, Sendable {
    /// The hole's par is not published, so a relative score ("double bogey") cannot become strokes.
    case needsPar(hole: Int)
    /// A bare number that could be yards to the pin or shot length.
    case distanceMeaning(Int)
    /// Strokes were out of range or contradicted the putts.
    case checkStrokes(hole: Int)

    public var text: String {
        switch self {
        case let .needsPar(hole): return "I don't have par for hole \(hole) yet. How many strokes?"
        case let .distanceMeaning(n): return "\(n) to the pin, or \(n) hit?"
        case let .checkStrokes(hole): return "That score for hole \(hole) looks off. How many strokes?"
        }
    }
}

public enum ParserStage: String, Codable, Sendable {
    case lexicon
}

public struct ParseOutcome: Equatable, Sendable {
    public var command: ParsedVoiceCommand
    /// 0...1. At least 0.85 with all required slots may auto-commit; 0.5 to 0.85 waits for a tap; below 0.5 is "didn't catch that".
    public var confidence: Double
    public var stage: ParserStage
    public var needsQuestion: VoiceQuestion?
    /// Plain notes for the chip ("260 is long for a 7 iron").
    public var warnings: [String]
    public var normalizedTranscript: String

    public init(command: ParsedVoiceCommand, confidence: Double, stage: ParserStage = .lexicon,
                needsQuestion: VoiceQuestion? = nil, warnings: [String] = [], normalizedTranscript: String = "") {
        self.command = command
        self.confidence = max(0, min(1, confidence))
        self.stage = stage
        self.needsQuestion = needsQuestion
        self.warnings = warnings
        self.normalizedTranscript = normalizedTranscript
    }

    public static let autoCommitThreshold = 0.85
    public static let lowConfidenceThreshold = 0.5

    public var canAutoCommit: Bool {
        guard needsQuestion == nil else { return false }
        if confidence < Self.autoCommitThreshold { return false }
        switch command {
        case .shot(let shot): return !shot.requiresTapToCommit && !shot.distanceIsGuess
        case .holeResult(let hole): return (hole.strokes ?? 0) < 8 && hole.strokes != nil
        case .unknown, .onboarding, .setCompetitionMode: return false
        default: return true
        }
    }

    public var isLowConfidence: Bool { confidence < Self.lowConfidenceThreshold }
}

public struct VoiceContext: Equatable, Sendable {
    public enum Intent: Sendable { case round, onboarding }

    public var intent: Intent
    public var currentHole: Int
    public var par: Int?
    public var bagClubs: [Club]
    public var competitionMode: Bool
    /// Set when the app asked a question and the next utterance is the answer.
    public var pendingQuestion: VoiceQuestion?
    /// Hole draft carried over while waiting for the strokes answer.
    public var pendingHole: HoleDraft?
    /// Shot draft carried over while waiting for "to the pin, or hit?".
    public var pendingShot: ShotDraft?

    public init(intent: Intent = .round, currentHole: Int = 1, par: Int? = nil, bagClubs: [Club] = [],
                competitionMode: Bool = false, pendingQuestion: VoiceQuestion? = nil, pendingHole: HoleDraft? = nil,
                pendingShot: ShotDraft? = nil) {
        self.intent = intent
        self.currentHole = min(max(currentHole, ScoreRules.holeRange.lowerBound), ScoreRules.holeRange.upperBound)
        self.par = par
        self.bagClubs = bagClubs
        self.competitionMode = competitionMode
        self.pendingQuestion = pendingQuestion
        self.pendingHole = pendingHole
        self.pendingShot = pendingShot
    }
}
