import Foundation

public struct WolfConfig: Equatable, Codable, Sendable {
    public let playerIDs: [String]
    public let stakeCentsPerPoint: Cents

    public init(playerIDs: [String], stakeCentsPerPoint: Cents) throws {
        guard Set(playerIDs).count == playerIDs.count else {
            throw GameConfigError.duplicatePlayer(playerIDs.first { id in playerIDs.filter { $0 == id }.count > 1 } ?? "")
        }
        guard playerIDs.count >= 4 else { throw GameConfigError.notEnoughPlayers }
        guard playerIDs.count <= 5 else { throw GameConfigError.tooManyPlayers }
        try StakeRules.validate(stakeCentsPerPoint)
        self.playerIDs = playerIDs
        self.stakeCentsPerPoint = stakeCentsPerPoint
    }

    private enum CodingKeys: String, CodingKey { case playerIDs, stakeCentsPerPoint }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            playerIDs: try c.decode([String].self, forKey: .playerIDs),
            stakeCentsPerPoint: try c.decode(Cents.self, forKey: .stakeCentsPerPoint)
        )
    }

    /// Wolf for a hole: playerIDs[(hole - 1) % count].
    public func wolf(for hole: Int) -> String {
        playerIDs[((hole - 1) % playerIDs.count + playerIDs.count) % playerIDs.count]
    }
}

public enum WolfHoleDecision: Equatable, Codable, Sendable {
    case partner(String)
    case loneWolf
    case blindLoneWolf
}

public enum WolfError: Error, Equatable, Sendable {
    case holeOutOfRange(Int)
    case unknownPartner(String)
    case wolfCannotPartnerSelf(String)
}

public enum WolfHoleOutcome: String, Codable, Sendable {
    case wolfSideWon, wolfSideLost, push
}

public struct WolfHoleResult: Equatable, Codable, Sendable {
    public let hole: Int
    public let wolfID: String
    public let decision: WolfHoleDecision
    public let outcome: WolfHoleOutcome
    public let points: [String: Int]
}

public struct WolfResult: Equatable, Codable, Sendable {
    public let holes: [WolfHoleResult]
    public let totalPoints: [String: Int]
    /// Holes with a decision that is not valid (bad partner, partner is the wolf, hole out of range). Never scored.
    public let invalidDecisionHoles: [Int]
    /// Holes in 1...18 with no decision or an incomplete card; not scored.
    public let pendingHoles: [Int]
    /// Per player: sum over the others of (my points - their points) * stake. Always sums to zero.
    public let netCents: [String: Cents]
}

public enum WolfEngine {
    public static func validate(_ decision: WolfHoleDecision, hole: Int, config: WolfConfig) throws {
        guard ScoreRules.holeRange.contains(hole) else { throw WolfError.holeOutOfRange(hole) }
        if case .partner(let p) = decision {
            guard config.playerIDs.contains(p) else { throw WolfError.unknownPartner(p) }
            guard p != config.wolf(for: hole) else { throw WolfError.wolfCannotPartnerSelf(p) }
        }
    }

    public static func evaluate(
        _ config: WolfConfig, decisions: [Int: WolfHoleDecision], scores: [String: [Int: Int]]
    ) -> WolfResult {
        var totals: [String: Int] = Dictionary(uniqueKeysWithValues: config.playerIDs.map { ($0, 0) })
        var holes: [WolfHoleResult] = []
        var invalid = decisions.keys.filter { !ScoreRules.holeRange.contains($0) }
        var pending: [Int] = []
        for hole in ScoreRules.holeRange {
            guard let decision = decisions[hole] else { pending.append(hole); continue }
            do { try validate(decision, hole: hole, config: config) } catch { invalid.append(hole); continue }
            let strokes = config.playerIDs.compactMap { id in scores[id]?[hole].map { (id, $0) } }
            guard strokes.count == config.playerIDs.count else { pending.append(hole); continue }
            let wolf = config.wolf(for: hole)
            var wolfSide: [String] = [wolf]
            var multiplier = 1
            var lone = true
            switch decision {
            case .partner(let p): wolfSide.append(p); lone = false
            case .loneWolf: break
            case .blindLoneWolf: multiplier = 2
            }
            let wolfBest = strokes.filter { wolfSide.contains($0.0) }.map(\.1).min() ?? 0
            let others = strokes.filter { !wolfSide.contains($0.0) }
            let otherBest = others.map(\.1).min() ?? 0
            var pts: [String: Int] = [:]
            let outcome: WolfHoleOutcome
            if wolfBest < otherBest {
                outcome = .wolfSideWon
                for id in wolfSide { pts[id] = lone ? 3 * multiplier : 1 }
            } else if otherBest < wolfBest {
                outcome = .wolfSideLost
                for (id, _) in others { pts[id] = lone ? 1 * multiplier : 1 }
            } else {
                outcome = .push
            }
            for (id, p) in pts { totals[id, default: 0] += p }
            holes.append(WolfHoleResult(hole: hole, wolfID: wolf, decision: decision, outcome: outcome, points: pts))
        }
        var net: [String: Cents] = [:]
        for id in config.playerIDs {
            net[id] = config.playerIDs.filter { $0 != id }.reduce(0) { $0 + ((totals[id] ?? 0) - (totals[$1] ?? 0)) * config.stakeCentsPerPoint }
        }
        return WolfResult(holes: holes, totalPoints: totals, invalidDecisionHoles: invalid.sorted(), pendingHoles: pending, netCents: net)
    }
}
