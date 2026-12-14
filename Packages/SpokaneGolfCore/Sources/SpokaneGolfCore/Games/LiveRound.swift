import Foundation

/// One game switched on for the round, with its whole-cent stake.
public struct GameSetup: Codable, Equatable, Sendable, Identifiable {
    public var kind: GameKind
    public var stakeCents: Cents
    public var pressMode: NassauPressMode

    public var id: String { kind.rawValue }

    public init(kind: GameKind, stakeCents: Cents? = nil, pressMode: NassauPressMode = .off) {
        self.kind = kind
        let raw = stakeCents ?? GamePreference.defaultStakeCents(for: kind)
        self.stakeCents = min(max(raw, 0), StakeRules.maxCents)
        self.pressMode = pressMode
    }
}

/// What a game shows right now: a live summary, or a plain reason it cannot run yet.
public struct GameOutcome: Equatable, Sendable {
    public let kind: GameKind
    public let summary: LiveGameSummary?
    public let message: String?
}

/// The round the golfer is playing right now on one of the four Spokane courses. Pure data plus the glue that turns
/// scores into game results, so it is tested on Linux like the engines it calls.
public struct LiveRound: Codable, Equatable, Sendable, Identifiable {
    public static let golferID = "me"
    public static let maxPlayers = 5

    public let id: String
    public let course: SpokaneCourse
    public let startedAt: Date
    public var endedAt: Date?
    /// The golfer is always first.
    public private(set) var players: [Player]
    /// playerID -> hole -> strokes, for everyone including the golfer.
    public private(set) var scores: [String: [Int: Int]]
    public var wolfDecisions: [Int: WolfHoleDecision]
    /// Presses called by hand during a Nassau (used when the Nassau press mode is manual).
    public private(set) var manualPresses: [Press]
    public var games: [GameSetup]
    public var outingCode: OutingCode?

    public init(id: String = UUID().uuidString, course: SpokaneCourse, golferName: String, handicap: Int,
                startedAt: Date = Date(), games: [GameSetup] = []) {
        self.id = id
        self.course = course
        self.startedAt = startedAt
        self.players = [Player(id: Self.golferID, name: golferName.isEmpty ? "You" : golferName, handicap: handicap)]
        self.scores = [:]
        self.wolfDecisions = [:]
        self.manualPresses = []
        self.games = games
        self.outingCode = nil
    }

    // MARK: Players

    public var golfer: Player { players[0] }
    public var names: [String: String] { Dictionary(players.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }) }
    public var canAddPlayer: Bool { players.count < Self.maxPlayers }

    @discardableResult
    public mutating func addPlayer(name: String, handicap: Int = 0) -> Player? {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(GolferProfile.nameLimit))
        guard canAddPlayer, !trimmed.isEmpty else { return nil }
        let player = Player(id: "p\(players.count)-\(UUID().uuidString.prefix(6))", name: trimmed, handicap: max(0, handicap))
        players.append(player)
        return player
    }

    public mutating func removePlayer(id: String) {
        guard id != Self.golferID else { return }
        players.removeAll { $0.id == id }
        scores[id] = nil
        wolfDecisions = wolfDecisions.filter { entry in
            if case let .partner(partner) = entry.value { return partner != id }
            return true
        }
    }

    // MARK: Scores

    /// Records a score. Strokes outside 1...15 and holes outside 1...18 are rejected, never clamped.
    public mutating func setScore(player playerID: String, hole: Int, strokes: Int) throws {
        guard players.contains(where: { $0.id == playerID }) else { throw RoundError.unknownPlayer(playerID) }
        guard ScoreRules.holeRange.contains(hole) else { throw RoundError.invalidHole(hole) }
        guard ScoreRules.strokeRange.contains(strokes) else { throw RoundError.invalidStrokes(strokes) }
        scores[playerID, default: [:]][hole] = strokes
    }

    public mutating func clearScore(player playerID: String, hole: Int) {
        scores[playerID]?[hole] = nil
    }

    /// Replaces the golfer's scores with the ones derived from the journal, so voice undo takes a score back out.
    public mutating func syncGolferScores(_ journalScores: [Int: Int]) {
        let valid = journalScores.filter { ScoreRules.holeRange.contains($0.key) && ScoreRules.strokeRange.contains($0.value) }
        scores[Self.golferID] = valid.isEmpty ? nil : valid
    }

    public func score(player playerID: String, hole: Int) -> Int? { scores[playerID]?[hole] }

    /// The next hole nobody has scored yet, for the golfer. 18 when the card is full.
    public var currentHole: Int {
        let done = Set(scores[Self.golferID]?.keys.map { $0 } ?? [])
        return ScoreRules.holeRange.first { !done.contains($0) } ?? ScoreRules.holeRange.upperBound
    }

    public var golferHolesPlayed: Int { scores[Self.golferID]?.count ?? 0 }

    /// True when any player, not only the primary golfer, has at least one recorded score.
    public var hasAnyScores: Bool { scores.values.contains { !$0.isEmpty } }

    // MARK: Games

    public func isGameOn(_ kind: GameKind) -> Bool { games.contains { $0.kind == kind } }

    public mutating func setGame(_ setup: GameSetup, on: Bool) {
        games.removeAll { $0.kind == setup.kind }
        if on { games.append(setup) }
    }

    /// Calls a manual press on the rest of the front, back or overall bet, starting at `hole`.
    @discardableResult
    public mutating func addManualPress(startHole hole: Int, segment: NassauSegment) -> Bool {
        let stake = games.first { $0.kind == .nassau }?.stakeCents ?? GamePreference.defaultStakeCents(for: .nassau)
        guard manualPresses.count < StakeRules.maxNassauPresses,
              let press = try? NassauPresses.manualPress(startHole: hole, segment: segment, stakeCents: stake) else { return false }
        manualPresses.append(press)
        return true
    }

    public mutating func removeLastManualPress() {
        if !manualPresses.isEmpty { manualPresses.removeLast() }
    }

    public mutating func setStake(_ cents: Cents, for kind: GameKind) {
        guard let index = games.firstIndex(where: { $0.kind == kind }) else { return }
        games[index].stakeCents = min(max(cents, 0), StakeRules.maxCents)
    }

    public var pars: [Int: Int] {
        var result: [Int: Int] = [:]
        for hole in course.holes { if let par = hole.par { result[hole.number] = par } }
        return result
    }

    /// The round as the shared `Round` type, for the gross leaderboard.
    public func asRound() -> Round? {
        try? Round(id: id, title: "\(course.displayName) round", courseID: course.rawValue, date: startedAt, players: players, scores: scores)
    }

    public func leaderboard() -> [LeaderboardEntry] {
        guard let round = asRound() else { return [] }
        return Leaderboard.entries(for: round, mode: .gross)
    }

    /// Players and shape each game needs, as plain language. Nil means the game can run.
    public func requirementMessage(for kind: GameKind) -> String? {
        let count = players.count
        switch kind {
        case .nassau where count != 2 && count != 4: return "Nassau needs 2 players, or 4 as two teams. You have \(count)."
        case .matchPlay where count != 2: return "Match Play is head to head. Add or remove players until there are 2."
        case .bestBall where count != 4: return "Best Ball needs 4 players in two teams. You have \(count)."
        case .wolf where count < 4: return "Wolf needs 4 or 5 players. You have \(count)."
        case .skins where count < 2, .stableford where count < 2: return "Add at least one more player."
        default: return nil
        }
    }

    public func outcome(for setup: GameSetup) -> GameOutcome {
        if let message = requirementMessage(for: setup.kind) {
            return GameOutcome(kind: setup.kind, summary: nil, message: message)
        }
        let ids = players.map(\.id)
        let names = self.names
        do {
            switch setup.kind {
            case .nassau:
                let sides: (a: [String], b: [String]) = ids.count == 2 ? ([ids[0]], [ids[1]]) : ([ids[0], ids[2]], [ids[1], ids[3]])
                let config = try NassauConfig(sideA: sides.a, sideB: sides.b, stakeCents: setup.stakeCents, presses: setup.pressMode == .off ? [] : manualPresses)
                var summary = GamesLeaderboard.nassau(config, scores: scores, names: names)
                if setup.pressMode != .off {
                    let withPresses = try NassauPresses.settle(config: config, scores: scores, mode: setup.pressMode)
                    summary = LiveGameSummary(kind: .nassau, headline: summary.headline, rows: summary.rows,
                                              netCents: withPresses.netCents, isSettled: summary.isSettled)
                }
                return GameOutcome(kind: .nassau, summary: summary, message: nil)
            case .skins:
                let config = try SkinsConfig(playerIDs: ids, stakeCents: setup.stakeCents)
                return GameOutcome(kind: .skins, summary: GamesLeaderboard.skins(config, scores: scores, names: names), message: nil)
            case .matchPlay:
                let config = try MatchPlayConfig(playerA: ids[0], playerB: ids[1], stakeCents: setup.stakeCents)
                return GameOutcome(kind: .matchPlay, summary: GamesLeaderboard.matchPlay(config, scores: scores, names: names), message: nil)
            case .stableford:
                let config = try StablefordConfig(playerIDs: ids, stakeCents: setup.stakeCents)
                let summary = GamesLeaderboard.stableford(config, scores: scores, pars: pars, names: names, treatAsFinal: false)
                return GameOutcome(kind: .stableford, summary: summary, message: pars.isEmpty ? "This course has no published hole pars yet, so Stableford cannot score." : nil)
            case .bestBall:
                let config = try BestBallConfig(teamA: [ids[0], ids[2]], teamB: [ids[1], ids[3]], stakeCents: setup.stakeCents)
                return GameOutcome(kind: .bestBall, summary: GamesLeaderboard.bestBall(config, scores: scores, names: names), message: nil)
            case .wolf:
                let config = try WolfConfig(playerIDs: ids, stakeCentsPerPoint: setup.stakeCents)
                return GameOutcome(kind: .wolf, summary: GamesLeaderboard.wolf(config, decisions: wolfDecisions, scores: scores, names: names), message: nil)
            }
        } catch {
            return GameOutcome(kind: setup.kind, summary: nil, message: GameErrorMessages.message(for: error))
        }
    }

    public var outcomes: [GameOutcome] { games.map { outcome(for: $0) } }

    /// Live-round games settle on the strokes entered, with no handicap strokes applied, until the official scorecard
    /// stroke indexes are in. Every money-moving game block shows this label.
    public var scoringBasisLabel: String { ScoringBasis.grossStrokeIndexPending.label }

    /// "Dale 12 strokes pending", one entry per player who has handicap strokes waiting. Nil when nobody does.
    public var pendingStrokesLine: String? {
        let parts = players.compactMap { player -> String? in
            ScoringBasis.grossStrokeIndexPending.pendingStrokes(handicap: player.handicap) > 0
                ? ScoringBasis.pendingLine(strokes: player.handicap).map { "\(player.name) \($0)" } : nil
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Net cents per player across every game that is switched on.
    public var combinedNetCents: [String: Cents] {
        SettleTheTab.combine(outcomes.compactMap { $0.summary?.netCents })
    }

    /// The netted "settle the tab" list. Friendly tally only: no payments are made in the app.
    public func settleTheTab() -> [TabTransfer] {
        SettleTheTab.transfers(for: combinedNetCents)
    }

    public func settleTheTabLines() -> [String] {
        SettleTheTab.lines(settleTheTab(), names: names)
    }

    // MARK: Ending

    public func summary(endedAt: Date) -> RoundSummary {
        let mine = scores[Self.golferID] ?? [:]
        let card = Scorecard(course: course, handicap: golfer.handicap, strokes: mine)
        return RoundSummary(
            id: id, course: course, date: startedAt, endedAt: endedAt, holesPlayed: card.holesPlayed,
            totalStrokes: card.total, toPar: card.scoredHolesWithPar.isEmpty ? nil : card.grossToPar,
            playerCount: players.count
        )
    }
}

/// A finished round, kept for Home and My Bag history.
public struct RoundSummary: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let course: SpokaneCourse
    public let date: Date
    public let endedAt: Date
    public let holesPlayed: Int
    public let totalStrokes: Int
    /// Gross strokes against the par of the holes that have a published par. Nil when none do.
    public let toPar: Int?
    public let playerCount: Int

    public var toParText: String? {
        guard let toPar else { return nil }
        return toPar == 0 ? "E" : (toPar > 0 ? "+\(toPar)" : "\(toPar)")
    }

    public var line: String {
        var parts = ["\(course.displayName)", "\(holesPlayed) \(holesPlayed == 1 ? "hole" : "holes")"]
        if holesPlayed > 0 { parts.append("\(totalStrokes) strokes") }
        if let toParText { parts.append(toParText) }
        return parts.joined(separator: " · ")
    }
}
