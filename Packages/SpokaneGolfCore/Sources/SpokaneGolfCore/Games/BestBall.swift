import Foundation

public struct BestBallConfig: Equatable, Codable, Sendable {
    public let teamA: [String]
    public let teamB: [String]
    /// Each losing player pays this to one winning player.
    public let stakeCents: Cents

    public init(teamA: [String], teamB: [String], stakeCents: Cents) throws {
        guard teamA.count == 2, teamB.count == 2 else { throw GameConfigError.unevenSides }
        var seen = Set<String>()
        for id in teamA + teamB where !seen.insert(id).inserted { throw GameConfigError.duplicatePlayer(id) }
        try StakeRules.validate(stakeCents)
        self.teamA = teamA
        self.teamB = teamB
        self.stakeCents = stakeCents
    }

    private enum CodingKeys: String, CodingKey { case teamA, teamB, stakeCents }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            teamA: try c.decode([String].self, forKey: .teamA), teamB: try c.decode([String].self, forKey: .teamB),
            stakeCents: try c.decode(Cents.self, forKey: .stakeCents)
        )
    }
}

public struct BestBallHole: Equatable, Codable, Sendable {
    public let hole: Int
    public let teamA: Int
    public let teamB: Int
    /// .halved when both best balls tie.
    public let winner: NassauOutcome
}

public struct BestBallResult: Equatable, Codable, Sendable {
    public let holes: [BestBallHole]
    public let holesWonA: Int
    public let holesWonB: Int
    public let holesPlayed: Int
    public let holesRemaining: Int
    public let statusText: String
    public let isClosedOut: Bool
    public let isComplete: Bool
    /// Sum of best balls over counted holes.
    public let frontStrokesA: Int
    public let backStrokesA: Int
    public let frontStrokesB: Int
    public let backStrokesB: Int
    public var totalStrokesA: Int { frontStrokesA + backStrokesA }
    public var totalStrokesB: Int { frontStrokesB + backStrokesB }
    public var holesUp: Int { holesWonA - holesWonB }
    /// Match outcome so far (who leads).
    public var outcome: NassauOutcome { holesUp > 0 ? .sideA : (holesUp < 0 ? .sideB : .halved) }
    public var isSettled: Bool { isComplete || isClosedOut }
    /// Net cents per player. Only moves money once settled; zero-sum.
    public let netCents: [String: Cents]
}

public enum BestBallEngine {
    public static func evaluate(_ config: BestBallConfig, scores: [String: [Int: Int]]) -> BestBallResult {
        var holes: [BestBallHole] = []
        var wonA = 0, wonB = 0
        var fA = 0, bA = 0, fB = 0, bB = 0
        var last: Int?
        for hole in ScoreRules.holeRange {
            guard let a = NassauPresses.bestBall(config.teamA, hole, scores), let b = NassauPresses.bestBall(config.teamB, hole, scores) else { continue }
            last = hole
            let w: NassauOutcome = a < b ? .sideA : (b < a ? .sideB : .halved)
            if w == .sideA { wonA += 1 } else if w == .sideB { wonB += 1 }
            if hole <= 9 { fA += a; fB += b } else { bA += a; bB += b }
            holes.append(BestBallHole(hole: hole, teamA: a, teamB: b, winner: w))
        }
        let played = holes.count
        let remaining = ScoreRules.holeRange.count - played
        let up = wonA - wonB
        let lead = abs(up)
        let closed = lead > remaining
        let complete = remaining == 0
        let status: String
        if played == 0 { status = "Not started" }
        else if complete { status = up == 0 ? "Halved" : "\(lead) up" }
        else if closed { status = "\(lead)&\(remaining)" }
        else if up == 0 { status = "All square thru \(last ?? played)" }
        else { status = "\(lead) up thru \(last ?? played)" }
        var net: [String: Cents] = Dictionary(uniqueKeysWithValues: (config.teamA + config.teamB).map { ($0, 0) })
        if (closed || complete) && up != 0 {
            let winners = up > 0 ? config.teamA : config.teamB
            let losers = up > 0 ? config.teamB : config.teamA
            for i in 0..<2 {
                net[winners[i], default: 0] += config.stakeCents
                net[losers[i], default: 0] -= config.stakeCents
            }
        }
        return BestBallResult(
            holes: holes, holesWonA: wonA, holesWonB: wonB, holesPlayed: played, holesRemaining: remaining,
            statusText: status, isClosedOut: closed, isComplete: complete,
            frontStrokesA: fA, backStrokesA: bA, frontStrokesB: fB, backStrokesB: bB, netCents: net
        )
    }
}
