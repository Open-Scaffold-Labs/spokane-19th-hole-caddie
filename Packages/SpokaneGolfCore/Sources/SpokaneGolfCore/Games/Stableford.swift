import Foundation

public struct StablefordConfig: Equatable, Codable, Sendable {
    public let playerIDs: [String]
    /// Each non-leading player pays this once to the leaders.
    public let stakeCents: Cents

    public init(playerIDs: [String], stakeCents: Cents) throws {
        guard playerIDs.count >= 2, Set(playerIDs).count == playerIDs.count else { throw GameConfigError.notEnoughPlayers }
        guard playerIDs.count <= 8 else { throw GameConfigError.tooManyPlayers }
        try StakeRules.validate(stakeCents)
        self.playerIDs = playerIDs
        self.stakeCents = stakeCents
    }

    private enum CodingKeys: String, CodingKey { case playerIDs, stakeCents }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(playerIDs: try c.decode([String].self, forKey: .playerIDs), stakeCents: try c.decode(Cents.self, forKey: .stakeCents))
    }
}

public enum StablefordScoring {
    /// Double bogey or worse 0, bogey 1, par 2, birdie 3, eagle 4, albatross or better 5.
    public static func points(strokes: Int, par: Int) -> Int {
        switch strokes - par {
        case 2...: return 0
        case 1: return 1
        case 0: return 2
        case -1: return 3
        case -2: return 4
        default: return 5
        }
    }
}

public struct StablefordResult: Equatable, Codable, Sendable {
    /// playerID -> hole -> points, for every hole the player has a score and the par is known.
    public let pointsByHole: [String: [Int: Int]]
    public let totalPoints: [String: Int]
    /// Holes scored by all players with a known par.
    public let holesCounted: [Int]
    /// Holes someone scored that have no par. Never guessed.
    public let holesSkippedNoPar: [Int]
    /// Players tied for the most points, in config order. Empty when nothing has been counted.
    public let leaders: [String]
    public let isFinal: Bool
    public let netCents: [String: Cents]
}

public enum StablefordEngine {
    public static func evaluate(
        _ config: StablefordConfig, scores: [String: [Int: Int]], pars: [Int: Int], treatAsFinal: Bool = false
    ) -> StablefordResult {
        var byHole: [String: [Int: Int]] = [:]
        var totals: [String: Int] = Dictionary(uniqueKeysWithValues: config.playerIDs.map { ($0, 0) })
        var counted: [Int] = []
        var skipped: [Int] = []
        var allScoredAllHoles = true
        for hole in ScoreRules.holeRange {
            let everyoneScored = config.playerIDs.allSatisfy { scores[$0]?[hole] != nil }
            if !everyoneScored { allScoredAllHoles = false }
            guard let par = pars[hole] else {
                allScoredAllHoles = false
                if config.playerIDs.contains(where: { scores[$0]?[hole] != nil }) { skipped.append(hole) }
                continue
            }
            for id in config.playerIDs {
                guard let strokes = scores[id]?[hole] else { continue }
                let p = StablefordScoring.points(strokes: strokes, par: par)
                byHole[id, default: [:]][hole] = p
                totals[id, default: 0] += p
            }
            if everyoneScored { counted.append(hole) }
        }
        let best = totals.values.max() ?? 0
        let leaders = counted.isEmpty && byHole.isEmpty ? [] : config.playerIDs.filter { totals[$0] == best }
        let final = (allScoredAllHoles && counted.count == ScoreRules.holeRange.count) || treatAsFinal
        var net: [String: Cents] = Dictionary(uniqueKeysWithValues: config.playerIDs.map { ($0, 0) })
        if final, !leaders.isEmpty, leaders.count < config.playerIDs.count {
            let losers = config.playerIDs.filter { !leaders.contains($0) }
            for id in losers { net[id] = -config.stakeCents }
            let pot = losers.count * config.stakeCents
            let share = pot / leaders.count
            let extra = pot % leaders.count
            for (i, id) in leaders.enumerated() { net[id] = share + (i < extra ? 1 : 0) }
        }
        return StablefordResult(
            pointsByHole: byHole, totalPoints: totals, holesCounted: counted, holesSkippedNoPar: skipped,
            leaders: leaders, isFinal: final, netCents: net
        )
    }
}
