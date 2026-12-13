import Foundation

/// What the phone should do with a reply when no earbuds are connected.
public enum ReplyHaptic: String, Codable, Sendable {
    case none, shortTap, longTap
}

public struct VoiceReply: Equatable, Sendable {
    /// Full text shown on screen.
    public let text: String
    /// Short version for earbuds: at most 12 words.
    public let spoken: String
    public let haptic: ReplyHaptic

    public init(text: String, haptic: ReplyHaptic = .shortTap) {
        self.text = text
        self.spoken = VoiceReply.truncateToWords(text, limit: VoiceReply.maxSpokenWords)
        self.haptic = haptic
    }

    public static let maxSpokenWords = 12

    static func truncateToWords(_ text: String, limit: Int) -> String {
        let words = text.split(separator: " ")
        guard words.count > limit else { return text }
        return words.prefix(limit).joined(separator: " ")
    }
}

/// What the app knows when the golfer asks "how far".
public struct DistanceReading: Equatable, Sendable {
    public var distances: GreenDistances?
    /// Weak GPS: no number is given.
    public var isWeakGPS: Bool
    /// Estimated elevation change to the green in feet (positive = uphill). Ignored in Competition Mode.
    public var elevationDeltaFeet: Double?
    /// Club the golfer's own distances point to. Ignored in Competition Mode.
    public var suggestedClub: Club?

    public init(distances: GreenDistances?, isWeakGPS: Bool = false, elevationDeltaFeet: Double? = nil, suggestedClub: Club? = nil) {
        self.distances = distances
        self.isWeakGPS = isWeakGPS
        self.elevationDeltaFeet = elevationDeltaFeet
        self.suggestedClub = suggestedClub
    }
}

/// Builds every spoken or shown Voice Caddie reply from fixed templates. Competition Mode is enforced here, in Core, not in
/// a view: when it is on, only flat GPS distances can come out. No elevation, plays-like, club advice or tendencies.
public enum VoiceCaddieReplyBuilder {
    public static let competitionClubRefusal = "Competition mode is on. I can't suggest a club."
    public static let weakGPS = "GPS is weak. Try again in the open."
    public static let noFix = "I can't find you on the course yet."
    public static let noMappedGreen = "I don't have a mapped green for this hole."
    public static let didNotCatch = "Didn't catch that. Try again or type it."

    public static func distanceReply(_ reading: DistanceReading, competitionMode: Bool) -> VoiceReply {
        if reading.isWeakGPS { return VoiceReply(text: weakGPS, haptic: .shortTap) }
        guard let d = reading.distances else { return VoiceReply(text: noMappedGreen, haptic: .shortTap) }
        let flat = "Front \(d.front), center \(d.center), back \(d.back)."
        if competitionMode {
            // Flat distances only. Elevation, plays-like and club inputs are not even read.
            return VoiceReply(text: flat, haptic: .longTap)
        }
        var text = "\(d.center) to the center"
        if let delta = reading.elevationDeltaFeet, abs(delta) >= 3 {
            let plays = PlaysLikeCalculator(competitionMode: false).playsLikeYards(yards: d.center, elevationDeltaFeet: delta)
            if plays != d.center { text += ", plays \(plays) \(delta > 0 ? "uphill" : "downhill")" }
        }
        text += ". " + flat
        if let club = reading.suggestedClub { text += " Smooth \(club.displayName.lowercased())." }
        return VoiceReply(text: text, haptic: .longTap)
    }

    /// "What club?" in either mode.
    public static func clubReply(club: Club?, competitionMode: Bool) -> VoiceReply {
        if competitionMode { return VoiceReply(text: competitionClubRefusal, haptic: .shortTap) }
        guard let club else { return VoiceReply(text: "I need a few more logged shots before I suggest a club.", haptic: .shortTap) }
        return VoiceReply(text: "Smooth \(club.displayName.lowercased()).", haptic: .shortTap)
    }

    public static func holeReply(hole: Int) -> VoiceReply {
        VoiceReply(text: "You're on hole \(hole).", haptic: .shortTap)
    }

    /// Confirmation after a parsed command is committed. Never gives advice, so it is the same in both modes.
    public static func loggedReply(for command: ParsedVoiceCommand) -> VoiceReply {
        switch command {
        case let .shot(shot):
            let summary = shot.summary
            return VoiceReply(text: summary.isEmpty ? "Shot logged." : "Logged \(summary).", haptic: .shortTap)
        case let .holeResult(hole):
            if let strokes = hole.strokes { return VoiceReply(text: "Hole \(hole.hole): \(strokes) logged.", haptic: .shortTap) }
            return VoiceReply(text: "Hole \(hole.hole) noted.", haptic: .shortTap)
        case let .setHole(hole): return holeReply(hole: hole)
        case .nextHole: return VoiceReply(text: "Next hole.", haptic: .shortTap)
        case .undo: return VoiceReply(text: "Undone.", haptic: .shortTap)
        case .redo: return VoiceReply(text: "Restored.", haptic: .shortTap)
        case let .editLastClub(club): return VoiceReply(text: "Changed to \(club.displayName.lowercased()).", haptic: .shortTap)
        case .note: return VoiceReply(text: "Note saved.", haptic: .shortTap)
        case .query: return VoiceReply(text: "", haptic: .none)
        case let .setCompetitionMode(on): return VoiceReply(text: on ? "Competition mode on." : "Competition mode off.", haptic: .shortTap)
        case .onboarding: return VoiceReply(text: "Got it. Check the details below.", haptic: .shortTap)
        case .unknown: return VoiceReply(text: didNotCatch, haptic: .shortTap)
        }
    }

    /// Question the app asks instead of guessing.
    public static func questionReply(_ question: VoiceQuestion) -> VoiceReply {
        VoiceReply(text: question.text, haptic: .shortTap)
    }

    /// Words that must never appear in a Competition Mode distance reply.
    public static let competitionForbiddenWords: [String] = [
        "plays", "elevation", "uphill", "downhill", "smooth", "tendency", "tendencies", "iron", "wood", "wedge", "driver", "hybrid", "club",
    ]
}
