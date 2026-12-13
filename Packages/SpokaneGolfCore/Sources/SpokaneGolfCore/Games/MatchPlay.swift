import Foundation

public struct MatchPlayConfig: Equatable, Codable, Sendable {
    public let playerA: String
    public let playerB: String
    public let stakeCents: Cents

    public init(playerA: String, playerB: String, stakeCents: Cents) throws {
        guard playerA != playerB else { throw GameConfigError.duplicatePlayer(playerA) }
        try StakeRules.validate(stakeCents)
        self.playerA = playerA
        self.playerB = playerB
        self.stakeCents = stakeCents
    }

    private enum CodingKeys: String, CodingKey { case playerA, playerB, stakeCents }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            playerA: try c.decode(String.self, forKey: .playerA), playerB: try c.decode(String.self, forKey: .playerB),
            stakeCents: try c.decode(Cents.self, forKey: .stakeCents)
        )
    }
}

public struct MatchPlayResult: Equatable, Codable, Sendable {
    /// Holes A has won minus holes B has won.
    public let holesUp: Int
    public let holesPlayed: Int
    public let holesRemaining: Int
    /// Last hole scored by both players; nil before the first.
    public let thruHole: Int?
    public let statusText: String
    public let isClosedOut: Bool
    public let isDormie: Bool
    public let isComplete: Bool
    public let winner: String?
    public let netCents: [String: Cents]
    public var lead: Int { abs(holesUp) }
}

public enum MatchPlayEngine {
    public static func evaluate(_ config: MatchPlayConfig, scores: [String: [Int: Int]]) -> MatchPlayResult {
        var up = 0, played = 0
        var last: Int?
        for hole in ScoreRules.holeRange {
            guard let a = scores[config.playerA]?[hole], let b = scores[config.playerB]?[hole] else { continue }
            played += 1
            last = hole
            if a < b { up += 1 } else if b < a { up -= 1 }
        }
        let remaining = ScoreRules.holeRange.count - played
        let lead = abs(up)
        let closed = lead > remaining
        let dormie = lead == remaining && remaining > 0
        let complete = remaining == 0
        let status: String
        if played == 0 {
            status = "Not started"
        } else if complete {
            status = up == 0 ? "Halved" : "\(lead) up"
        } else if closed {
            status = "\(lead)&\(remaining)"
        } else if up == 0 {
            status = "All square thru \(last ?? played)"
        } else {
            status = "\(lead) up thru \(last ?? played)"
        }
        var winner: String?
        var net: [String: Cents] = [config.playerA: 0, config.playerB: 0]
        if (closed || complete) && up != 0 {
            let w = up > 0 ? config.playerA : config.playerB
            let l = up > 0 ? config.playerB : config.playerA
            winner = w
            net[w] = config.stakeCents
            net[l] = -config.stakeCents
        }
        return MatchPlayResult(
            holesUp: up, holesPlayed: played, holesRemaining: remaining, thruHole: last, statusText: status,
            isClosedOut: closed, isDormie: dormie, isComplete: complete, winner: winner, netCents: net
        )
    }
}
