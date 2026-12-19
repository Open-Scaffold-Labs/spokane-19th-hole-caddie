import Foundation

public enum HandicapRange: String, CaseIterable, Codable, Sendable, Identifiable {
    case zeroToFive, sixToTen, elevenToFifteen, sixteenToTwenty, twentyOnePlus, justGettingStarted

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .zeroToFive: return "0–5"
        case .sixToTen: return "6–10"
        case .elevenToFifteen: return "11–15"
        case .sixteenToTwenty: return "16–20"
        case .twentyOnePlus: return "21+"
        case .justGettingStarted: return "Just getting started"
        }
    }

    /// A whole-stroke handicap to start from. "Just getting started" has no real handicap yet, so it uses a beginner's 24.
    public var representativeHandicap: Int {
        switch self {
        case .zeroToFive: return 3
        case .sixToTen: return 8
        case .elevenToFifteen: return 13
        case .sixteenToTwenty: return 18
        case .twentyOnePlus: return 24
        case .justGettingStarted: return 24
        }
    }

    public init(handicap: Int) {
        switch handicap {
        case ..<6: self = .zeroToFive
        case 6...10: self = .sixToTen
        case 11...15: self = .elevenToFifteen
        case 16...20: self = .sixteenToTwenty
        default: self = .twentyOnePlus
        }
    }

    /// Typical driver carry in yards for the range, used when the golfer does not give one.
    public var typicalDriverYards: Int {
        switch self {
        case .zeroToFive: return 265
        case .sixToTen: return 250
        case .elevenToFifteen: return 235
        case .sixteenToTwenty: return 220
        case .twentyOnePlus: return 200
        case .justGettingStarted: return 190
        }
    }

    /// Typical 7 iron carry in yards for the range, worked out from the typical driver carry.
    public var typicalSevenIronYards: Int {
        DefaultBagBuilder.suggestedSevenIron(driverYards: typicalDriverYards)
    }
}

/// One club in the bag with how far it carries.
public struct ClubEntry: Codable, Equatable, Sendable, Identifiable {
    public var club: Club
    /// Carry yards the golfer enters. Nil for the putter.
    public var carryYards: Int?
    public var brandModel: String?
    /// True while the carry is a default the app worked out from the handicap range and driver, not a number the golfer
    /// entered. Editing the carry makes it the golfer's own number.
    public var isEstimate: Bool

    public var id: String { club.rawValue }

    public static let carryRange = 5...400

    public init(club: Club, carryYards: Int?, brandModel: String? = nil, isEstimate: Bool = false) {
        self.club = club
        self.carryYards = club.isPutter ? nil : carryYards.map { min(max($0, Self.carryRange.lowerBound), Self.carryRange.upperBound) }
        self.brandModel = brandModel
        self.isEstimate = club.isPutter ? false : isEstimate
    }

    private enum CodingKeys: String, CodingKey { case club, carryYards, brandModel, isEstimate }

    /// Saved bags from before the estimate flag read as estimates, the honest default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let club = try c.decode(Club.self, forKey: .club)
        self.init(
            club: club, carryYards: try c.decodeIfPresent(Int.self, forKey: .carryYards),
            brandModel: try c.decodeIfPresent(String.self, forKey: .brandModel),
            isEstimate: try c.decodeIfPresent(Bool.self, forKey: .isEstimate) ?? true
        )
    }
}

/// A game the golfer likes to play, with the stake used when a game starts. Whole cents only.
public struct GamePreference: Codable, Equatable, Sendable, Identifiable {
    public var kind: GameKind
    public var stakeCents: Cents

    public var id: String { kind.rawValue }

    public init(kind: GameKind, stakeCents: Cents? = nil) {
        self.kind = kind
        let raw = stakeCents ?? GamePreference.defaultStakeCents(for: kind)
        self.stakeCents = min(max(raw, 0), StakeRules.maxCents)
    }

    public static func defaultStakeCents(for kind: GameKind) -> Cents {
        switch kind {
        case .nassau: return 500
        case .skins: return 200
        case .matchPlay: return 500
        case .stableford: return 500
        case .bestBall: return 500
        case .wolf: return 100
        }
    }
}

public enum OnboardingStep: Int, CaseIterable, Codable, Sendable {
    case nameAndPass = 0, handicap, homeCourse, bagAndMiss, favoriteGames

    public var title: String {
        switch self {
        case .nameAndPass: return "Name and Pass ID"
        case .handicap: return "Handicap"
        case .homeCourse: return "Home course"
        case .bagAndMiss: return "Bag and typical miss"
        case .favoriteGames: return "Favorite games"
        }
    }
}

/// Where the golfer is in "Tell me about your game". Skipping keeps defaults and can be re-run from Profile.
public struct OnboardingState: Codable, Equatable, Sendable {
    public var isComplete: Bool
    public var wasSkipped: Bool
    public var currentStep: OnboardingStep
    public var loggedFirstRound: Bool
    public var triedVoiceCaddie: Bool

    public init(isComplete: Bool = false, wasSkipped: Bool = false, currentStep: OnboardingStep = .nameAndPass,
                loggedFirstRound: Bool = false, triedVoiceCaddie: Bool = false) {
        self.isComplete = isComplete
        self.wasSkipped = wasSkipped
        self.currentStep = currentStep
        self.loggedFirstRound = loggedFirstRound
        self.triedVoiceCaddie = triedVoiceCaddie
    }

    public var stepNumber: Int { currentStep.rawValue + 1 }
    public static let stepCount = OnboardingStep.allCases.count

    public mutating func advance() {
        if let next = OnboardingStep(rawValue: currentStep.rawValue + 1) {
            currentStep = next
        } else {
            isComplete = true
            wasSkipped = false
        }
    }

    public mutating func goBack() {
        if let previous = OnboardingStep(rawValue: currentStep.rawValue - 1) { currentStep = previous }
    }

    /// Finishing the summary screen after the last step.
    public mutating func finish() {
        isComplete = true
        wasSkipped = false
    }

    public mutating func skip() {
        isComplete = true
        wasSkipped = true
    }

    /// "Re-run Onboarding" from Profile.
    public mutating func restart() {
        isComplete = false
        wasSkipped = false
        currentStep = .nameAndPass
    }
}

/// Where a bag distance came from.
public enum CarrySource: String, Codable, Equatable, Sendable {
    case enteredByGolfer
    case estimatedForHandicap

    /// "Estimated for your handicap" for defaults; nil for the golfer's own numbers.
    public var estimateLabel: String? {
        self == .estimatedForHandicap ? "Estimated for your handicap" : nil
    }
}

public struct VoiceCaddieSettings: Codable, Equatable, Sendable {
    /// Speak replies on the phone speaker when no earbuds are connected. Off by default.
    public var speakOnPhoneSpeaker: Bool
    /// "Hey Spokane" listening during an active round.
    public var heySpokaneEnabled: Bool
    public var autoCommitSeconds: Int

    public static let autoCommitRange = 3...10

    public init(speakOnPhoneSpeaker: Bool = false, heySpokaneEnabled: Bool = false, autoCommitSeconds: Int = 5) {
        self.speakOnPhoneSpeaker = speakOnPhoneSpeaker
        self.heySpokaneEnabled = heySpokaneEnabled
        self.autoCommitSeconds = min(max(autoCommitSeconds, Self.autoCommitRange.lowerBound), Self.autoCommitRange.upperBound)
    }
}

/// Everything the app knows about the golfer. Stored on the device only.
public struct GolferProfile: Codable, Equatable, Sendable {
    public static let nameLimit = 40
    public static let passIDLimit = 24

    public var name: String
    /// Optional Spokane Course Pass ID. Stored locally and never validated online.
    public var coursePassID: String?
    public var handicapRange: HandicapRange
    public var homeCourse: SpokaneCourse?
    public var bag: [ClubEntry]
    public var typicalMiss: TypicalMiss
    public var favoriteGames: [GamePreference]
    public var competitionModeDefault: Bool
    public var voice: VoiceCaddieSettings
    public var onboarding: OnboardingState

    public init(
        name: String = "", coursePassID: String? = nil, handicapRange: HandicapRange = .elevenToFifteen,
        homeCourse: SpokaneCourse? = nil, bag: [ClubEntry]? = nil, typicalMiss: TypicalMiss = .right,
        favoriteGames: [GamePreference] = [GamePreference(kind: .nassau), GamePreference(kind: .skins)],
        competitionModeDefault: Bool = false, voice: VoiceCaddieSettings = VoiceCaddieSettings(),
        onboarding: OnboardingState = OnboardingState()
    ) {
        self.name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.nameLimit))
        let pass = coursePassID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.coursePassID = pass.isEmpty ? nil : String(pass.prefix(Self.passIDLimit))
        self.handicapRange = handicapRange
        self.homeCourse = homeCourse
        self.bag = bag ?? DefaultBagBuilder.bag(for: handicapRange, driverYards: handicapRange.typicalDriverYards)
        self.typicalMiss = typicalMiss
        self.favoriteGames = favoriteGames
        self.competitionModeDefault = competitionModeDefault
        self.voice = voice
        self.onboarding = onboarding
    }

    /// Profile used by `-uiTestSkipOnboarding` and as the "skip with defaults" result.
    public static func defaultProfile(name: String = "Golfer") -> GolferProfile {
        var profile = GolferProfile(name: name)
        profile.onboarding.skip()
        return profile
    }

    public var displayFirstName: String {
        let first = name.split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? "golfer" : first
    }

    public var driverYards: Int? { bag.first { $0.club == .driver }?.carryYards }

    public var clubs: [Club] { bag.map(\.club) }

    /// True when the golfer typed or tapped in their driver carry (as opposed to the handicap default).
    public var driverCarryIsEntered: Bool {
        guard let driver = bag.first(where: { $0.club == .driver }), driver.carryYards != nil else { return false }
        return !driver.isEstimate
    }

    /// The 7 iron carry in the bag. Nil when the 7 iron is not in the bag.
    public var sevenIronYards: Int? { bag.first { $0.club == .iron7 }?.carryYards }

    /// True when the 7 iron carry is the golfer's own number (typed, stepped, or learned), not an estimate. Read from
    /// the bag, so profiles saved before the 7 iron anchor existed load unchanged and read as not entered.
    public var sevenIronCarryIsEntered: Bool {
        guard let seven = bag.first(where: { $0.club == .iron7 }), seven.carryYards != nil else { return false }
        return !seven.isEstimate
    }

    /// Replaces the bag with a fresh default built from the current handicap range and driver yards. The driver number
    /// is the golfer's own when `driverEntered` is true; every other club is an estimate worked out from it. A 7 iron
    /// the golfer already entered is kept as their anchor.
    public mutating func rebuildBag(driverYards: Int, driverEntered: Bool = true) {
        let keepSeven = sevenIronCarryIsEntered
        rebuildBag(
            driverYards: driverYards, sevenIronYards: keepSeven ? sevenIronYards : nil,
            driverEntered: driverEntered, sevenIronEntered: keepSeven
        )
    }

    /// Replaces the bag with a fresh default built from the current handicap range and both anchors. The driver and the
    /// 7 iron are the golfer's own numbers when `driverEntered` / `sevenIronEntered` are true; every other club stays an
    /// estimate until the golfer edits it or logs enough real shots. A nil `sevenIronYards` uses the 7 iron the driver
    /// suggests.
    public mutating func rebuildBag(
        driverYards: Int, sevenIronYards: Int?, driverEntered: Bool = true, sevenIronEntered: Bool = true
    ) {
        bag = DefaultBagBuilder.bag(
            for: handicapRange, driverYards: driverYards, sevenIronYards: sevenIronYards,
            driverEntered: driverEntered, sevenIronEntered: sevenIronEntered && sevenIronYards != nil
        )
    }

    /// Where a club's carry came from, for honest labels.
    public func carrySource(for club: Club) -> CarrySource? {
        guard let entry = bag.first(where: { $0.club == club }), entry.carryYards != nil else { return nil }
        return entry.isEstimate ? .estimatedForHandicap : .enteredByGolfer
    }

    /// Applies what a spoken sentence told us. Only the slots that were heard are changed.
    public mutating func apply(_ intake: OnboardingIntake) {
        if let range = intake.handicapRange { handicapRange = range }
        if let course = intake.course { homeCourse = course }
        if let miss = intake.typicalMiss { typicalMiss = miss }
        if let yards = intake.driverYards {
            rebuildBag(driverYards: yards)
        } else if intake.handicapRange != nil {
            rebuildBag(driverYards: driverYards ?? handicapRange.typicalDriverYards, driverEntered: driverCarryIsEntered)
        }
    }

    public mutating func setCarry(_ yards: Int, for club: Club) {
        guard let index = bag.firstIndex(where: { $0.club == club }) else { return }
        bag[index] = ClubEntry(club: club, carryYards: yards, brandModel: bag[index].brandModel, isEstimate: false)
    }

    public mutating func toggleClub(_ club: Club) {
        if let index = bag.firstIndex(where: { $0.club == club }) {
            bag.remove(at: index)
        } else {
            let suggested = DefaultBagBuilder.suggestedCarry(
                for: club, driverYards: driverYards ?? handicapRange.typicalDriverYards, sevenIronYards: sevenIronYards
            )
            bag.append(ClubEntry(club: club, carryYards: suggested, isEstimate: true))
            bag.sort { $0.club.bagOrder < $1.club.bagOrder }
        }
    }

    public mutating func toggleGame(_ kind: GameKind) {
        if let index = favoriteGames.firstIndex(where: { $0.kind == kind }) {
            favoriteGames.remove(at: index)
        } else {
            favoriteGames.append(GamePreference(kind: kind))
        }
    }
}

/// The Home checklist: five small setup tasks, each derived from the profile.
public struct SetupChecklistItem: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable { case profile, bag, homeCourse, firstRound, voiceCaddie }

    public let kind: Kind
    public let title: String
    public let isDone: Bool
    public var id: String { kind.rawValue }
}

public enum SetupChecklist {
    public static func items(for profile: GolferProfile) -> [SetupChecklistItem] {
        [
            SetupChecklistItem(kind: .profile, title: "Complete your profile",
                               isDone: !profile.name.isEmpty && profile.name != "Golfer" && profile.onboarding.isComplete && !profile.onboarding.wasSkipped),
            SetupChecklistItem(kind: .bag, title: "Set your bag", isDone: profile.bag.count >= 5 && profile.driverYards != nil && profile.onboarding.isComplete && !profile.onboarding.wasSkipped),
            SetupChecklistItem(kind: .homeCourse, title: "Pick your home course", isDone: profile.homeCourse != nil),
            SetupChecklistItem(kind: .firstRound, title: "Log your first round", isDone: profile.onboarding.loggedFirstRound),
            SetupChecklistItem(kind: .voiceCaddie, title: "Try Voice Caddie", isDone: profile.onboarding.triedVoiceCaddie),
        ]
    }

    public static func remaining(for profile: GolferProfile) -> Int {
        items(for: profile).filter { !$0.isDone }.count
    }
}
