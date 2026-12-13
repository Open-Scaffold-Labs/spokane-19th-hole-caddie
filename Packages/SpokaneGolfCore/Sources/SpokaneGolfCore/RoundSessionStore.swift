import Foundation

public enum SessionPane: String, CaseIterable, Codable, Sendable {
    case caddie
    case nineteenthHole
}

/// What The Caddie is showing: the hole card (default) or the on-device Swing Coach.
public enum CaddieMode: String, CaseIterable, Codable, Sendable {
    case holeCard
    case swingCoach
}

/// Everything that must survive a fold/unfold or scene restore. Window size is deliberately not part of it.
public struct RoundSessionState: Codable, Equatable, Sendable {
    public var selectedCourseID: SpokaneCourse
    public var activeRoundID: String?
    public var selectedHole: Int
    /// roundID -> playerID -> hole -> strokes entered in the app, layered over the sample scores.
    public var enteredScores: [String: [String: [Int: Int]]]
    public var selectedPane: SessionPane
    /// Net or gross leaderboard. Older saved sessions have no value and restore as net.
    public var leaderboardMode: LeaderboardMode
    /// Hole card or Swing Coach inside The Caddie. Older saved sessions have no value and restore as the hole card.
    public var caddieMode: CaddieMode
    /// Rules-of-Golf competition mode: hides elevation and plays-like. Older saved sessions restore as off.
    public var competitionMode: Bool

    public init(
        selectedCourseID: SpokaneCourse = .downriver,
        activeRoundID: String? = FictionalSpokaneRounds.rounds(for: .downriver).first?.id,
        selectedHole: Int = 1,
        enteredScores: [String: [String: [Int: Int]]] = [:],
        selectedPane: SessionPane = .caddie,
        leaderboardMode: LeaderboardMode = .net,
        caddieMode: CaddieMode = .holeCard,
        competitionMode: Bool = false
    ) {
        self.selectedCourseID = selectedCourseID
        self.activeRoundID = activeRoundID
        self.selectedHole = selectedHole
        self.enteredScores = enteredScores
        self.selectedPane = selectedPane
        self.leaderboardMode = leaderboardMode
        self.caddieMode = caddieMode
        self.competitionMode = competitionMode
    }

    private enum CodingKeys: String, CodingKey {
        case selectedCourseID, activeRoundID, selectedHole, enteredScores, selectedPane, leaderboardMode, caddieMode, competitionMode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        selectedCourseID = try c.decode(SpokaneCourse.self, forKey: .selectedCourseID)
        activeRoundID = try c.decodeIfPresent(String.self, forKey: .activeRoundID)
        selectedHole = try c.decode(Int.self, forKey: .selectedHole)
        enteredScores = try c.decode([String: [String: [Int: Int]]].self, forKey: .enteredScores)
        selectedPane = try c.decode(SessionPane.self, forKey: .selectedPane)
        leaderboardMode = try c.decodeIfPresent(LeaderboardMode.self, forKey: .leaderboardMode) ?? .net
        caddieMode = try c.decodeIfPresent(CaddieMode.self, forKey: .caddieMode) ?? .holeCard
        competitionMode = try c.decodeIfPresent(Bool.self, forKey: .competitionMode) ?? false
    }
}

/// Owns the session state. Foundation only; the app wraps it in an observable main-actor model.
public final class RoundSessionStore {
    /// Friendly-game stakes in cents. Fixed in v1; there is no payment or editing UI.
    public static let nassauStakeCents: Cents = 500
    public static let skinsStakeCents: Cents = 200

    public private(set) var state: RoundSessionState
    public private(set) var layoutMode: LayoutMode

    public init(state: RoundSessionState = RoundSessionState(), layoutMode: LayoutMode = .singlePane) {
        self.state = Self.repaired(state)
        self.layoutMode = layoutMode
    }

    /// Clamps the hole and makes sure the active round exists and belongs to the selected course. On a mismatch the
    /// active round becomes that course's first sample round, or nil if it has none.
    private static func repaired(_ input: RoundSessionState) -> RoundSessionState {
        var state = input
        state.selectedHole = min(max(state.selectedHole, ScoreRules.holeRange.lowerBound), ScoreRules.holeRange.upperBound)
        state.enteredScores = sanitizedEnteredScores(state.enteredScores)
        let matches = state.activeRoundID.flatMap { FictionalSpokaneRounds.round(id: $0) }?.course == state.selectedCourseID
        if !matches {
            state.activeRoundID = FictionalSpokaneRounds.rounds(for: state.selectedCourseID).first?.id
        }
        return state
    }

    /// Drops entered scores for unknown rounds, unknown players, holes outside 1...18 and strokes outside 1...20.
    private static func sanitizedEnteredScores(_ input: [String: [String: [Int: Int]]]) -> [String: [String: [Int: Int]]] {
        var result: [String: [String: [Int: Int]]] = [:]
        for (roundID, scores) in input {
            guard let round = FictionalSpokaneRounds.round(id: roundID) else { continue }
            let kept = ScoreRules.sanitized(scores, validPlayerIDs: Set(round.players.map(\.id)))
            if !kept.isEmpty { result[roundID] = kept }
        }
        return result
    }

    // MARK: Mutations

    /// Validates against the allowlist, then moves to that course's first sample round (nil if it has none).
    public func selectCourse(_ id: String) throws {
        let course = try SpokaneCourseAllowlist.validateCourseID(id, for: .caddieSession)
        guard course != state.selectedCourseID else { return }
        state.selectedCourseID = course
        state.activeRoundID = FictionalSpokaneRounds.rounds(for: course).first?.id
    }

    public func selectRound(id: String) {
        guard let round = FictionalSpokaneRounds.round(id: id) else { return }
        state.selectedCourseID = round.course
        state.activeRoundID = round.id
    }

    /// Out-of-range holes are clamped into 1...18.
    public func selectHole(_ hole: Int) {
        state.selectedHole = min(max(hole, ScoreRules.holeRange.lowerBound), ScoreRules.holeRange.upperBound)
    }

    public func selectPane(_ pane: SessionPane) {
        state.selectedPane = pane
    }

    public func selectCaddieMode(_ mode: CaddieMode) {
        state.caddieMode = mode
    }

    public func setCompetitionMode(_ on: Bool) {
        state.competitionMode = on
    }

    public func selectLeaderboardMode(_ mode: LeaderboardMode) {
        state.leaderboardMode = mode
    }

    public func enterScore(player playerID: String, hole: Int, strokes: Int) throws {
        guard let round = activeRound else { throw RoundError.unknownPlayer(playerID) }
        guard round.player(id: playerID) != nil else { throw RoundError.unknownPlayer(playerID) }
        guard ScoreRules.holeRange.contains(hole) else { throw RoundError.invalidHole(hole) }
        guard ScoreRules.strokeRange.contains(strokes) else { throw RoundError.invalidStrokes(strokes) }
        state.enteredScores[round.id, default: [:]][playerID, default: [:]][hole] = strokes
    }

    /// Changes only the layout mode. Session state is never touched.
    public func handleWindowResize(width: Double, trailingSafeInset: Double = 0, leadingSafeInset: Double = 0) {
        layoutMode = DuoLayoutRules.layoutMode(
            forWindowWidth: width, trailingSafeInset: trailingSafeInset, leadingSafeInset: leadingSafeInset
        )
    }

    // MARK: Derived

    /// The active sample round with any scores entered in the app applied.
    public var activeRound: Round? {
        guard let id = state.activeRoundID, let base = FictionalSpokaneRounds.round(id: id) else { return nil }
        return base.applying(scores: state.enteredScores[id] ?? [:])
    }

    public var availableRounds: [Round] { FictionalSpokaneRounds.rounds(for: state.selectedCourseID) }

    /// Net once the selected course publishes stroke indexes; gross, labeled as pending, until then.
    public var scoringBasis: ScoringBasis { ScoringBasis.forCourse(state.selectedCourseID) }

    /// The leaderboard mode actually shown: the saved choice when net is possible, otherwise gross. The saved choice
    /// is kept, so it comes back once the course's stroke indexes are published.
    public var effectiveLeaderboardMode: LeaderboardMode {
        scoringBasis.usesNet ? state.leaderboardMode : .gross
    }

    /// Plays-like calculator for the current competition mode setting.
    public var playsLikeCalculator: PlaysLikeCalculator { PlaysLikeCalculator(competitionMode: state.competitionMode) }

    /// playerID -> handicap strokes not applied because stroke indexes are pending. Empty when nothing is pending.
    public var pendingHandicapStrokes: [String: Int] {
        guard let round = activeRound else { return [:] }
        var result: [String: Int] = [:]
        for player in round.players {
            let pending = round.scorecard(for: player).pendingHandicapStrokes
            if pending > 0 { result[player.id] = pending }
        }
        return result
    }

    /// Nassau on net strokes when stroke indexes are published, otherwise on gross strokes (see `scoringBasis`).
    public func nassau() -> NassauResult? {
        guard let round = activeRound, let sides = round.defaultNassauSides,
              let config = try? NassauConfig(sideA: sides.a, sideB: sides.b, stakeCents: Self.nassauStakeCents)
        else { return nil }
        return GameEngine.settleNassau(config, scores: round.effectiveScores(net: scoringBasis.usesNet))
    }

    public func skins() -> SkinsResult? {
        guard let round = activeRound,
              let config = try? SkinsConfig(playerIDs: round.players.map(\.id), stakeCents: Self.skinsStakeCents)
        else { return nil }
        return GameEngine.settleSkins(config, scores: round.effectiveScores(net: false))
    }

    public func leaderboard(mode: LeaderboardMode) -> [LeaderboardEntry] {
        activeRound.map { Leaderboard.entries(for: $0, mode: mode) } ?? []
    }

    // MARK: Persistence (for @SceneStorage)

    public func encodedState() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(state)
    }

    /// Replaces state from saved data. Bad data throws and leaves the current state alone.
    public func restore(from data: Data) throws {
        let decoded = try JSONDecoder().decode(RoundSessionState.self, from: data)
        state = Self.repaired(decoded)
    }
}
