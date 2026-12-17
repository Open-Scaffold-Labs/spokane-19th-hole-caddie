import Foundation

/// One question in voice setup, in the order they are asked.
public enum VoiceSetupField: String, CaseIterable, Codable, Sendable, Identifiable {
    case name, passID, handicap, homeCourse, driver, miss, games

    public var id: String { rawValue }

    /// Label for the summary rows.
    public var label: String {
        switch self {
        case .name: return "Name"
        case .passID: return "Pass ID"
        case .handicap: return "Handicap"
        case .homeCourse: return "Home course"
        case .driver: return "Driver"
        case .miss: return "Typical miss"
        case .games: return "Favorite games"
        }
    }

    /// Only the name has no "skip": every scorecard needs something to call the golfer.
    public var isRequired: Bool { self == .name }

    public var next: VoiceSetupField? {
        let all = VoiceSetupField.allCases
        guard let index = all.firstIndex(of: self), index + 1 < all.count else { return nil }
        return all[index + 1]
    }

    public var previous: VoiceSetupField? {
        let all = VoiceSetupField.allCases
        guard let index = all.firstIndex(of: self), index > 0 else { return nil }
        return all[index - 1]
    }

    /// 1-based position, for "Question 3 of 7".
    public var number: Int { (VoiceSetupField.allCases.firstIndex(of: self) ?? 0) + 1 }
    public static var count: Int { allCases.count }
}

/// A spoken handicap. The index is kept in tenths so 12.4 stays exact; only the range is saved to the profile.
public struct VoiceHandicap: Equatable, Sendable {
    /// Index in tenths of a stroke. Nil when the golfer gave only a range ("single digit") or is just getting started.
    public var tenths: Int?
    public var range: HandicapRange

    public init(tenths: Int?, range: HandicapRange) {
        self.tenths = tenths
        self.range = range
    }

    /// A spoken index mapped to the existing range buckets. Plus handicaps (below zero) land in 0 to 5.
    public init(tenths: Int) {
        self.tenths = tenths
        self.range = tenths < 0 ? .zeroToFive : HandicapRange(handicap: (tenths + 5) / 10)
    }

    public var index: Double? { tenths.map { Double($0) / 10 } }

    /// "12.4", "+2.0" or "0.0".
    public var indexText: String? {
        guard let tenths else { return nil }
        let magnitude = abs(tenths)
        return "\(tenths < 0 ? "+" : "")\(magnitude / 10).\(magnitude % 10)"
    }

    /// Shown in the summary: "12.4 (11–15)", "Just getting started", or the bare range.
    public var summary: String {
        if range == .justGettingStarted { return range.displayName }
        guard let text = indexText else { return range.displayName }
        return "\(text) (\(range.displayName))"
    }

    /// Said aloud: "12.4, 11 to 15".
    public var spoken: String {
        if range == .justGettingStarted { return "just getting started" }
        guard let text = indexText else { return VoiceSetupPrompts.spokenRange(range) }
        return "\(text.replacingOccurrences(of: "+", with: "plus ")), \(VoiceSetupPrompts.spokenRange(range))"
    }
}

/// What voice setup has captured so far. A field is "answered" when it has a value or was skipped.
public struct VoiceSetupValues: Equatable, Sendable {
    public var name: String?
    public var coursePassID: String?
    public var handicap: VoiceHandicap?
    public var homeCourse: SpokaneCourse?
    public var driverYards: Int?
    public var typicalMiss: TypicalMiss?
    /// Nil until asked. An empty list means "none".
    public var favoriteGames: [GameKind]?
    public var skipped: Set<VoiceSetupField>

    public init(
        name: String? = nil, coursePassID: String? = nil, handicap: VoiceHandicap? = nil, homeCourse: SpokaneCourse? = nil,
        driverYards: Int? = nil, typicalMiss: TypicalMiss? = nil, favoriteGames: [GameKind]? = nil,
        skipped: Set<VoiceSetupField> = []
    ) {
        self.name = name
        self.coursePassID = coursePassID
        self.handicap = handicap
        self.homeCourse = homeCourse
        self.driverYards = driverYards
        self.typicalMiss = typicalMiss
        self.favoriteGames = favoriteGames
        self.skipped = skipped
    }

    public func hasValue(_ field: VoiceSetupField) -> Bool {
        switch field {
        case .name: return name != nil
        case .passID: return coursePassID != nil
        case .handicap: return handicap != nil
        case .homeCourse: return homeCourse != nil
        case .driver: return driverYards != nil
        case .miss: return typicalMiss != nil
        case .games: return favoriteGames != nil
        }
    }

    public func isAnswered(_ field: VoiceSetupField) -> Bool { hasValue(field) || skipped.contains(field) }

    /// Forgets the answer to one field, so it can be asked again.
    public mutating func clear(_ field: VoiceSetupField) {
        skipped.remove(field)
        switch field {
        case .name: name = nil
        case .passID: coursePassID = nil
        case .handicap: handicap = nil
        case .homeCourse: homeCourse = nil
        case .driver: driverYards = nil
        case .miss: typicalMiss = nil
        case .games: favoriteGames = nil
        }
    }

    /// Marks a field as skipped. Whatever it held is dropped.
    public mutating func skip(_ field: VoiceSetupField) {
        clear(field)
        skipped.insert(field)
    }

    /// The value as shown in a summary row.
    public func displayValue(_ field: VoiceSetupField) -> String {
        switch field {
        case .name: return name ?? "Not set"
        case .passID: return coursePassID ?? (skipped.contains(.passID) ? "None" : "Not set")
        case .handicap: return handicap?.summary ?? (skipped.contains(.handicap) ? "Not set" : "Not asked yet")
        case .homeCourse: return homeCourse?.displayName ?? (skipped.contains(.homeCourse) ? "Not set" : "Not asked yet")
        case .driver: return driverYards.map { "\($0) yd" } ?? (skipped.contains(.driver) ? "Estimated from handicap" : "Not asked yet")
        case .miss: return typicalMiss?.displayName ?? (skipped.contains(.miss) ? "Not set" : "Not asked yet")
        case .games:
            guard let games = favoriteGames else { return skipped.contains(.games) ? "Keep the usual" : "Not asked yet" }
            return games.isEmpty ? "None" : games.map(\.displayName).joined(separator: ", ")
        }
    }

    /// The value as read aloud in the final review.
    public func spokenValue(_ field: VoiceSetupField) -> String {
        switch field {
        case .name: return name ?? "not set"
        case .passID: return coursePassID.map(VoiceSetupPrompts.spelledOut) ?? "none"
        case .handicap: return handicap?.spoken ?? "not set"
        case .homeCourse: return homeCourse?.displayName ?? "not set"
        case .driver: return driverYards.map { "\($0) yards" } ?? "estimated from your handicap"
        case .miss: return typicalMiss.map { VoiceSetupPrompts.spokenMiss($0) } ?? "not set"
        case .games:
            guard let games = favoriteGames, !games.isEmpty else { return "none" }
            return VoiceSetupPrompts.joinList(games.map(\.displayName))
        }
    }
}

/// Where the conversation is.
public enum VoiceSetupPhase: Equatable, Sendable {
    case question(VoiceSetupField)
    case review
    case finished
    case switchedToManual
}

/// Everything that can happen to the conversation: speech or a tap.
public enum VoiceSetupEvent: Equatable, Sendable {
    case start
    case heard(String)
    case skip
    case back
    case repeatPrompt
    /// A tap on a captured row: hand the field to the manual form.
    case editByHand(VoiceSetupField)
    case switchToTyping
    /// The Save button in the review.
    case confirm
}

/// What the screen should do next.
public enum VoiceSetupEffect: Equatable, Sendable {
    /// Say this, then listen for the answer (unless `VoiceSetupConversation.listensAfterSpeaking` is false).
    case speak(String)
    /// Nothing to say; just keep listening.
    case listen
    /// The conversation is over; nothing to do.
    case idle
    /// Voice setup is done. Save these values.
    case finished(VoiceSetupValues)
    /// Leave voice and continue in the manual form with what was captured. `focus` is the field to open.
    case switchToManual(VoiceSetupValues, focus: VoiceSetupField?)
}
