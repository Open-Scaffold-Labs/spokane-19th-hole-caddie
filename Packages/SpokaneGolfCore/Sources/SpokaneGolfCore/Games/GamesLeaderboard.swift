import Foundation

public struct GameStanding: Equatable, Codable, Sendable, Identifiable {
    public let playerID: String
    public let name: String?
    /// "3 pts", "1 up", "$5.00".
    public let primaryText: String
    /// Higher is better; rank follows it.
    public let sortKey: Int
    public let rank: Int
    public let isTied: Bool
    public var id: String { playerID }
    public var displayName: String { name ?? playerID }
}

public struct LiveGameSummary: Equatable, Codable, Sendable {
    public let kind: GameKind
    public let headline: String
    public let rows: [GameStanding]
    public let netCents: [String: Cents]
    public let isSettled: Bool
}

public enum GamesLeaderboard {
    typealias Entry = (id: String, text: String, key: Int, team: String?)

    static func rank(_ entries: [Entry], names: [String: String]) -> [GameStanding] {
        let sorted = entries.sorted { l, r in
            l.key != r.key ? l.key > r.key : (names[l.id] ?? l.id) < (names[r.id] ?? r.id)
        }
        return sorted.map { e in
            let better = sorted.filter { $0.key > e.key }.count
            let tied = sorted.contains { $0.id != e.id && $0.key == e.key && ($0.team ?? $0.id) != (e.team ?? e.id) }
            return GameStanding(playerID: e.id, name: names[e.id], primaryText: e.text, sortKey: e.key, rank: better + 1, isTied: tied)
        }
    }

    private static func upText(_ up: Int) -> String { up == 0 ? "All square" : (up > 0 ? "\(up) up" : "\(-up) down") }

    public static func stableford(
        _ config: StablefordConfig, scores: [String: [Int: Int]], pars: [Int: Int], names: [String: String] = [:], treatAsFinal: Bool = false
    ) -> LiveGameSummary {
        let r = StablefordEngine.evaluate(config, scores: scores, pars: pars, treatAsFinal: treatAsFinal)
        let rows = rank(config.playerIDs.map { ($0, "\(r.totalPoints[$0] ?? 0) pts", r.totalPoints[$0] ?? 0, nil) }, names: names)
        let headline = r.leaders.isEmpty ? "Stableford" : "Leading: " + r.leaders.map { names[$0] ?? $0 }.joined(separator: ", ")
        return LiveGameSummary(kind: .stableford, headline: headline, rows: rows, netCents: r.netCents, isSettled: r.isFinal)
    }

    public static func skins(_ config: SkinsConfig, scores: [String: [Int: Int]], names: [String: String] = [:]) -> LiveGameSummary {
        let r = GameEngine.settleSkins(config, scores: scores)
        var won: [String: Int] = [:]
        for h in r.holes { if let w = h.winnerID { won[w, default: 0] += h.skins } }
        let rows = rank(config.playerIDs.map { ($0, "\(won[$0] ?? 0) skin\(won[$0] == 1 ? "" : "s")", won[$0] ?? 0, nil) }, names: names)
        let headline = r.unresolvedCarrySkins > 0 ? "\(r.unresolvedCarrySkins) skins carrying" : "Skins"
        return LiveGameSummary(kind: .skins, headline: headline, rows: rows, netCents: r.netCents, isSettled: r.holes.count == ScoreRules.holeRange.count)
    }

    public static func matchPlay(_ config: MatchPlayConfig, scores: [String: [Int: Int]], names: [String: String] = [:]) -> LiveGameSummary {
        let r = MatchPlayEngine.evaluate(config, scores: scores)
        let rows = rank([
            (config.playerA, upText(r.holesUp), r.holesUp, nil),
            (config.playerB, upText(-r.holesUp), -r.holesUp, nil)
        ], names: names)
        return LiveGameSummary(kind: .matchPlay, headline: r.statusText, rows: rows, netCents: r.netCents, isSettled: r.isComplete || r.isClosedOut)
    }

    public static func wolf(
        _ config: WolfConfig, decisions: [Int: WolfHoleDecision], scores: [String: [Int: Int]], names: [String: String] = [:]
    ) -> LiveGameSummary {
        let r = WolfEngine.evaluate(config, decisions: decisions, scores: scores)
        let rows = rank(config.playerIDs.map { ($0, "\(r.totalPoints[$0] ?? 0) pts", r.totalPoints[$0] ?? 0, nil) }, names: names)
        return LiveGameSummary(
            kind: .wolf, headline: "Wolf: \(r.holes.count) holes scored", rows: rows, netCents: r.netCents,
            isSettled: r.holes.count == ScoreRules.holeRange.count
        )
    }

    public static func bestBall(_ config: BestBallConfig, scores: [String: [Int: Int]], names: [String: String] = [:]) -> LiveGameSummary {
        let r = BestBallEngine.evaluate(config, scores: scores)
        let teamA = config.teamA.joined(separator: "+")
        let teamB = config.teamB.joined(separator: "+")
        let entries: [Entry] = config.teamA.map { ($0, upText(r.holesUp), r.holesUp, teamA) }
            + config.teamB.map { ($0, upText(-r.holesUp), -r.holesUp, teamB) }
        return LiveGameSummary(kind: .bestBall, headline: r.statusText, rows: rank(entries, names: names), netCents: r.netCents, isSettled: r.isSettled)
    }

    public static func nassau(_ config: NassauConfig, scores: [String: [Int: Int]], names: [String: String] = [:]) -> LiveGameSummary {
        let r = GameEngine.settleNassau(config, scores: scores)
        // Each row shows where that side stands over all 18 holes. The money for the row is shown once by the screen
        // from `netCents`, so it is not repeated in `primaryText`.
        let overallUp = (r.segments.first { $0.segment == .overall }).map { $0.holesWonA - $0.holesWonB } ?? 0
        let teamA = Set(config.sideA)
        let rows = rank((config.sideA + config.sideB).map { id -> Entry in
            let up = teamA.contains(id) ? overallUp : -overallUp
            return (id, upText(up), up, teamA.contains(id) ? "a" : "b")
        }, names: names)
        func label(_ ids: [String]) -> String { ids.map { names[$0] ?? $0 }.joined(separator: " & ") }
        let sideA = label(config.sideA), sideB = label(config.sideB)
        let headline = r.segments.map { m -> String in
            let up = m.holesWonA - m.holesWonB
            return "\(m.segment.displayName): \(up == 0 ? "all square" : (up > 0 ? "\(sideA) \(up) up" : "\(sideB) \(-up) up"))"
        }.joined(separator: " | ")
        let settled = (r.segments + r.presses).allSatisfy(\.isSettled)
        return LiveGameSummary(kind: .nassau, headline: headline, rows: rows, netCents: r.netCents, isSettled: settled)
    }
}
