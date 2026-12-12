import Foundation

/// Money is always whole cents.
public typealias Cents = Int

/// Formats cents as dollars using integer math only. -1250 -> "-$12.50".
public func centsToDollarsString(_ cents: Int) -> String {
    let magnitude = cents.magnitude
    let dollars = magnitude / 100
    let remainder = magnitude % 100
    let sign = cents < 0 ? "-" : ""
    return "\(sign)$\(dollars).\(remainder < 10 ? "0" : "")\(remainder)"
}

public enum StakeRules {
    /// Largest stake in cents ($1,000.00). With at most 8 skins players and 18 holes, every settlement sum stays far inside Int.
    public static let maxCents: Cents = 100_000
    public static let maxSkinsPlayers = 8
    /// At most one press per hole of a round.
    public static let maxNassauPresses = 18

    static func validate(_ cents: Cents) throws {
        guard cents >= 0 else { throw GameConfigError.negativeStake }
        guard cents <= maxCents else { throw GameConfigError.stakeTooLarge(cents) }
    }
}

public enum GameConfigError: Error, Equatable, Sendable {
    case emptySide
    case unevenSides
    case tooManyPlayersPerSide
    case playerOnBothSides(String)
    case duplicatePlayer(String)
    case negativeStake
    case stakeTooLarge(Int)
    case tooManyPlayers
    /// More than StakeRules.maxNassauPresses presses in one Nassau game.
    case tooManyPresses(Int)
    case invalidPressStart(Int)
    case notEnoughPlayers
}

// MARK: - Nassau

public enum NassauSegment: String, CaseIterable, Codable, Sendable {
    case front, back, overall

    public var holes: ClosedRange<Int> {
        switch self {
        case .front: return 1...9
        case .back: return 10...18
        case .overall: return 1...18
        }
    }

    public var displayName: String {
        switch self {
        case .front: return "Front 9"
        case .back: return "Back 9"
        case .overall: return "Overall"
        }
    }
}

/// A press: a side bet on the rest of a segment, starting at `startHole`. Presses are optional and unused by the v1 UI.
public struct Press: Equatable, Codable, Sendable {
    public let startHole: Int
    public let segment: NassauSegment
    public let stakeCents: Cents

    /// Throws GameConfigError.negativeStake or .stakeTooLarge when stakeCents is outside 0...100_000.
    public init(startHole: Int, segment: NassauSegment, stakeCents: Cents) throws {
        try StakeRules.validate(stakeCents)
        self.startHole = startHole
        self.segment = segment
        self.stakeCents = stakeCents
    }

    private enum CodingKeys: String, CodingKey { case startHole, segment, stakeCents }

    /// Decoding enforces the same stake bounds as `NassauConfig`.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let stake = try c.decode(Cents.self, forKey: .stakeCents)
        try self.init(startHole: try c.decode(Int.self, forKey: .startHole), segment: try c.decode(NassauSegment.self, forKey: .segment), stakeCents: stake)
    }
}

public struct NassauConfig: Equatable, Codable, Sendable {
    public let sideA: [String]
    public let sideB: [String]
    /// Per-player stake for each of the three segments.
    public let stakeCents: Cents
    public let presses: [Press]

    public init(sideA: [String], sideB: [String], stakeCents: Cents, presses: [Press] = []) throws {
        guard !sideA.isEmpty, !sideB.isEmpty else { throw GameConfigError.emptySide }
        guard sideA.count == sideB.count else { throw GameConfigError.unevenSides }
        guard sideA.count <= 2 else { throw GameConfigError.tooManyPlayersPerSide }
        for side in [sideA, sideB] {
            var seen = Set<String>()
            for id in side where !seen.insert(id).inserted { throw GameConfigError.duplicatePlayer(id) }
        }
        if let dup = sideA.first(where: sideB.contains) { throw GameConfigError.playerOnBothSides(dup) }
        guard presses.count <= StakeRules.maxNassauPresses else { throw GameConfigError.tooManyPresses(presses.count) }
        try StakeRules.validate(stakeCents)
        for press in presses { try StakeRules.validate(press.stakeCents) }
        for press in presses where !press.segment.holes.contains(press.startHole) {
            throw GameConfigError.invalidPressStart(press.startHole)
        }
        self.sideA = sideA
        self.sideB = sideB
        self.stakeCents = stakeCents
        self.presses = presses
    }

    private enum CodingKeys: String, CodingKey { case sideA, sideB, stakeCents, presses }

    /// Decoding goes through the validating initializer.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            sideA: try c.decode([String].self, forKey: .sideA), sideB: try c.decode([String].self, forKey: .sideB),
            stakeCents: try c.decode(Cents.self, forKey: .stakeCents), presses: try c.decode([Press].self, forKey: .presses)
        )
    }
}

public enum NassauOutcome: String, Codable, Sendable {
    case sideA, sideB, halved
}

public struct NassauMatchResult: Equatable, Sendable {
    public let segment: NassauSegment
    public let startHole: Int
    public let holesWonA: Int
    public let holesWonB: Int
    public let holesCounted: Int
    /// Last hole of the contiguous run of counted holes that starts at `startHole`; nil if `startHole` has no result.
    /// This is the "thru" hole: a back-nine match with holes 10 to 12 counted is thru 12, whatever else is scored.
    public let thruHole: Int?
    /// Uncounted holes that sit before the last counted hole, in order (a gap in the card, for example hole 11 when 10 and 12 are counted).
    public let missingHoles: [Int]
    /// Holes in this match that have no result yet.
    public let holesRemaining: Int
    public let isComplete: Bool
    /// A lead bigger than the holes remaining cannot be overturned.
    public let isClinched: Bool
    /// Standing right now. For an unfinished match this is who is ahead at this moment, not who owes money.
    public let outcome: NassauOutcome
    public let stakeCents: Cents

    /// Holes the leader is up by. Zero when halved.
    public var lead: Int { abs(holesWonA - holesWonB) }
    /// True once the match is complete or clinched. Only settled matches move money.
    public var isSettled: Bool { isComplete || isClinched }
}

public struct NassauResult: Equatable, Sendable {
    public let segments: [NassauMatchResult]
    public let presses: [NassauMatchResult]
    /// Net cents per player from settled matches only. Always sums to zero.
    public let netCents: [String: Cents]
}

public enum GameEngine {
    /// Best-ball Nassau. `scores` is playerID -> hole -> strokes (already net if the game is net).
    /// A hole counts only once every player on both sides has a score for it. A side's hole score is its best ball.
    /// A segment goes to the side that wins more holes; ties pay nothing. Each losing player pays each stake once to
    /// one winning player, so every segment nets to zero. A match pays only once it is complete or clinched (lead greater
    /// than holes remaining); an in-progress match reports its standing but moves no money.
    public static func settleNassau(_ config: NassauConfig, scores: [String: [Int: Int]]) -> NassauResult {
        let all = config.sideA + config.sideB
        var net: [String: Cents] = Dictionary(all.map { ($0, 0) }, uniquingKeysWith: { first, _ in first })

        func play(segment: NassauSegment, from start: Int, stake: Cents) -> NassauMatchResult {
            var wonA = 0, wonB = 0, counted = 0
            var thru: Int?
            var gaps: [Int] = []
            var pendingGaps: [Int] = []
            var contiguous = true
            for hole in start...segment.holes.upperBound {
                guard let a = bestBall(config.sideA, hole, scores), let b = bestBall(config.sideB, hole, scores) else {
                    contiguous = false
                    pendingGaps.append(hole)
                    continue
                }
                if contiguous { thru = hole }
                gaps += pendingGaps
                pendingGaps = []
                counted += 1
                if a < b { wonA += 1 } else if b < a { wonB += 1 }
            }
            let outcome: NassauOutcome = wonA > wonB ? .sideA : (wonB > wonA ? .sideB : .halved)
            let remaining = segment.holes.upperBound - start + 1 - counted
            let clinched = abs(wonA - wonB) > remaining
            switch (remaining == 0 || clinched) ? outcome : .halved {
            case .sideA:
                config.sideA.forEach { net[$0, default: 0] += stake }
                config.sideB.forEach { net[$0, default: 0] -= stake }
            case .sideB:
                config.sideB.forEach { net[$0, default: 0] += stake }
                config.sideA.forEach { net[$0, default: 0] -= stake }
            case .halved:
                break
            }
            return NassauMatchResult(
                segment: segment, startHole: start, holesWonA: wonA, holesWonB: wonB, holesCounted: counted,
                thruHole: thru, missingHoles: gaps,
                holesRemaining: remaining, isComplete: remaining == 0, isClinched: clinched, outcome: outcome, stakeCents: stake
            )
        }

        let segments = NassauSegment.allCases.map { play(segment: $0, from: $0.holes.lowerBound, stake: config.stakeCents) }
        let presses = config.presses.map { play(segment: $0.segment, from: $0.startHole, stake: $0.stakeCents) }
        return NassauResult(segments: segments, presses: presses, netCents: net)
    }

    private static func bestBall(_ side: [String], _ hole: Int, _ scores: [String: [Int: Int]]) -> Int? {
        var best: Int?
        for id in side {
            guard let strokes = scores[id]?[hole] else { return nil }
            best = min(best ?? strokes, strokes)
        }
        return best
    }

    // MARK: Skins

    /// Skins. The lowest score on a hole wins it outright; a tie carries the hole's skin to the next hole.
    /// A skin is worth `stakeCents` from every other player. Holes are counted in order and stop at the first hole
    /// that is missing a score from any player. Skins still carried after the last counted hole pay nothing.
    public static func settleSkins(_ config: SkinsConfig, scores: [String: [Int: Int]]) -> SkinsResult {
        var net: [String: Cents] = Dictionary(config.playerIDs.map { ($0, 0) }, uniquingKeysWith: { first, _ in first })
        var holes: [SkinsHoleResult] = []
        var carry = 0
        let opponents = config.playerIDs.count - 1

        for hole in ScoreRules.holeRange {
            let values = config.playerIDs.compactMap { id in scores[id]?[hole].map { (id, $0) } }
            guard values.count == config.playerIDs.count else { break }
            let low = values.map(\.1).min() ?? 0
            let leaders = values.filter { $0.1 == low }
            let skins = carry + 1
            if leaders.count == 1, let winner = leaders.first?.0 {
                let value = skins * config.stakeCents
                net[winner, default: 0] += value * opponents
                for (id, _) in values where id != winner { net[id, default: 0] -= value }
                holes.append(SkinsHoleResult(hole: hole, winnerID: winner, skins: skins, valueCentsPerOpponent: value))
                carry = 0
            } else {
                holes.append(SkinsHoleResult(hole: hole, winnerID: nil, skins: skins, valueCentsPerOpponent: 0))
                carry = skins
            }
        }
        return SkinsResult(
            holes: holes, unresolvedCarrySkins: carry,
            unresolvedCarryCents: carry * config.stakeCents * opponents, netCents: net
        )
    }
}

public struct SkinsConfig: Equatable, Codable, Sendable {
    public let playerIDs: [String]
    /// Value of one skin from each other player.
    public let stakeCents: Cents

    public init(playerIDs: [String], stakeCents: Cents) throws {
        guard playerIDs.count >= 2, Set(playerIDs).count == playerIDs.count else { throw GameConfigError.notEnoughPlayers }
        guard playerIDs.count <= StakeRules.maxSkinsPlayers else { throw GameConfigError.tooManyPlayers }
        try StakeRules.validate(stakeCents)
        self.playerIDs = playerIDs
        self.stakeCents = stakeCents
    }

    private enum CodingKeys: String, CodingKey { case playerIDs, stakeCents }

    /// Decoding goes through the validating initializer.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(playerIDs: try c.decode([String].self, forKey: .playerIDs), stakeCents: try c.decode(Cents.self, forKey: .stakeCents))
    }
}

public struct SkinsHoleResult: Equatable, Sendable {
    public let hole: Int
    /// Nil when the hole was halved and its skin carried forward.
    public let winnerID: String?
    /// Skins at stake on this hole, including carryovers.
    public let skins: Int
    public let valueCentsPerOpponent: Cents
}

public struct SkinsResult: Equatable, Sendable {
    public let holes: [SkinsHoleResult]
    /// Skins carried past the last counted hole that nobody has won.
    public let unresolvedCarrySkins: Int
    public let unresolvedCarryCents: Cents
    /// Net cents per player. Always sums to zero.
    public let netCents: [String: Cents]
}

// MARK: - Leaderboard

public enum LeaderboardMode: String, CaseIterable, Codable, Sendable {
    case gross, net
}

public struct LeaderboardEntry: Equatable, Identifiable, Sendable {
    public let playerID: String
    public let name: String
    public let toPar: Int
    public let thru: Int
    public let rank: Int
    public let isTied: Bool
    public var id: String { playerID }

    public var toParString: String {
        toPar == 0 ? "E" : (toPar > 0 ? "+\(toPar)" : "\(toPar)")
    }
}

public enum Leaderboard {
    /// Sorted by to-par (lowest first), then holes played (more first), then name. Equal to-par and thru share a rank.
    public static func entries(for round: Round, mode: LeaderboardMode) -> [LeaderboardEntry] {
        let rows = round.players.map { player -> (Player, Int, Int) in
            let card = round.scorecard(for: player)
            return (player, mode == .gross ? card.grossToPar : card.netToPar, card.holesPlayed)
        }
        let sorted = rows.sorted { l, r in
            if l.1 != r.1 { return l.1 < r.1 }
            if l.2 != r.2 { return l.2 > r.2 }
            return l.0.name < r.0.name
        }
        return sorted.map { row in
            let better = sorted.filter { $0.1 < row.1 || ($0.1 == row.1 && $0.2 > row.2) }.count
            let tied = sorted.filter { $0.0.id != row.0.id && $0.1 == row.1 && $0.2 == row.2 }.count > 0
            return LeaderboardEntry(playerID: row.0.id, name: row.0.name, toPar: row.1, thru: row.2, rank: better + 1, isTied: tied)
        }
    }
}
