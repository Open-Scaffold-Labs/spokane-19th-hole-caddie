import Foundation

public enum NassauPressMode: Codable, Sendable, Equatable {
    case off
    case manual
    /// A press starts on the next hole whenever the trailing side is this many holes down.
    case auto(downBy: Int)
}

public enum NassauPressError: Error, Equatable, Sendable {
    case invalidDownBy(Int)
}

public enum NassauPresses {
    /// Best ball for a side on one hole; nil unless every player on the side has a score.
    static func bestBall(_ side: [String], _ hole: Int, _ scores: [String: [Int: Int]]) -> Int? {
        var best: Int?
        for id in side {
            guard let strokes = scores[id]?[hole] else { return nil }
            best = min(best ?? strokes, strokes)
        }
        return best
    }

    /// Validating manual press. The start hole must lie inside the segment.
    public static func manualPress(startHole: Int, segment: NassauSegment, stakeCents: Cents) throws -> Press {
        guard segment.holes.contains(startHole) else { throw GameConfigError.invalidPressStart(startHole) }
        return try Press(startHole: startHole, segment: segment, stakeCents: stakeCents)
    }

    /// Presses a trailing side would have triggered. Walks each segment in order (front, back, overall). The latest match of
    /// the segment (the original or the newest press) is tracked; when one side is `downBy` holes up in it, a press
    /// starts on the next hole if that hole is still inside the segment. At most one press per hole per segment, and
    /// never more than `StakeRules.maxNassauPresses` in total (including `existingPressCount`).
    public static func autoPresses(
        sideA: [String], sideB: [String], scores: [String: [Int: Int]], downBy: Int, stakeCents: Cents,
        existingPressCount: Int = 0
    ) throws -> [Press] {
        guard downBy >= 1 else { throw NassauPressError.invalidDownBy(downBy) }
        try StakeRules.validate(stakeCents)
        var presses: [Press] = []
        var budget = StakeRules.maxNassauPresses - existingPressCount
        for segment in NassauSegment.allCases {
            var diff = 0 // holes won by A minus holes won by B in the latest match
            for hole in segment.holes {
                guard let a = bestBall(sideA, hole, scores), let b = bestBall(sideB, hole, scores) else { continue }
                if a < b { diff += 1 } else if b < a { diff -= 1 }
                let next = hole + 1
                if abs(diff) >= downBy, segment.holes.contains(next), budget > 0 {
                    presses.append(try Press(startHole: next, segment: segment, stakeCents: stakeCents))
                    budget -= 1
                    diff = 0
                }
            }
        }
        return presses
    }

    /// Settles with the chosen press mode. `.off` ignores any presses on the config, `.manual` uses only the config's
    /// presses, `.auto` adds generated presses (skipping duplicates of an existing segment and start hole).
    public static func settle(config: NassauConfig, scores: [String: [Int: Int]], mode: NassauPressMode) throws -> NassauResult {
        let presses: [Press]
        switch mode {
        case .off:
            presses = []
        case .manual:
            presses = config.presses
        case .auto(let downBy):
            let generated = try autoPresses(
                sideA: config.sideA, sideB: config.sideB, scores: scores, downBy: downBy,
                stakeCents: config.stakeCents, existingPressCount: config.presses.count
            )
            let fresh = generated.filter { g in !config.presses.contains { $0.segment == g.segment && $0.startHole == g.startHole } }
            presses = config.presses + fresh
        }
        let effective = try NassauConfig(sideA: config.sideA, sideB: config.sideB, stakeCents: config.stakeCents, presses: presses)
        return GameEngine.settleNassau(effective, scores: scores)
    }
}
