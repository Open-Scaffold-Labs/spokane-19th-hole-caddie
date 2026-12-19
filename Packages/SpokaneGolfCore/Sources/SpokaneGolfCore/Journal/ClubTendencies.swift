import Foundation

/// What the golfer's own logged shots say about one club.
public struct ClubStat: Equatable, Sendable, Identifiable {
    public let club: Club
    public let shotCount: Int
    /// Average of measured or stated shot length (yards). Nil until at least one shot has a length.
    public let averageYards: Int?
    public let lengthSampleCount: Int
    public let topMiss: MissDirection?
    /// Share of shots with that miss, 0...1.
    public let topMissShare: Double

    public var id: String { club.rawValue }
}

/// Per-club logged average distance and miss tendency, built from the shot journal.
public struct ClubTendencies: Equatable, Sendable {
    /// A club needs this many logged lengths before the app names it as a suggestion.
    public static let minSamples = 5

    public let stats: [Club: ClubStat]
    /// Carry yards from the golfer's bag, used only when there are too few logged shots.
    public let bagCarries: [Club: Int]
    /// Clubs whose bag carry is a handicap default rather than a number the golfer entered.
    public let estimatedClubs: Set<Club>

    public init(stats: [Club: ClubStat] = [:], bagCarries: [Club: Int] = [:], estimatedClubs: Set<Club> = []) {
        self.stats = stats
        self.bagCarries = bagCarries
        self.estimatedClubs = estimatedClubs
    }

    public init(shots: [ShotDraft], bag: [ClubEntry] = []) {
        var grouped: [Club: [ShotDraft]] = [:]
        for shot in shots {
            guard let club = shot.club, !club.isPutter else { continue }
            grouped[club, default: []].append(shot)
        }
        var stats: [Club: ClubStat] = [:]
        for (club, list) in grouped {
            // Prefer how far the shot went; an approach with only "yards to the pin" is the carry the golfer needed.
            let lengths = list.compactMap { $0.shotLengthYards ?? $0.yardsToPinBefore }
            let average = lengths.isEmpty ? nil : Int((Double(lengths.reduce(0, +)) / Double(lengths.count)).rounded())
            var missCounts: [MissDirection: Int] = [:]
            for miss in list.compactMap(\.miss) { missCounts[miss, default: 0] += 1 }
            let top = missCounts.max { l, r in l.value != r.value ? l.value < r.value : l.key.rawValue > r.key.rawValue }
            stats[club] = ClubStat(
                club: club, shotCount: list.count, averageYards: average, lengthSampleCount: lengths.count,
                topMiss: top?.key, topMissShare: top.map { Double($0.value) / Double(list.count) } ?? 0
            )
        }
        var carries: [Club: Int] = [:]
        var estimated: Set<Club> = []
        for entry in bag {
            guard let yards = entry.carryYards else { continue }
            carries[entry.club] = yards
            if entry.isEstimate { estimated.insert(entry.club) }
        }
        self.init(stats: stats, bagCarries: carries, estimatedClubs: estimated)
    }

    public func stat(for club: Club) -> ClubStat? { stats[club] }

    public func hasEnoughSamples(for club: Club) -> Bool {
        (stats[club]?.lengthSampleCount ?? 0) >= Self.minSamples
    }

    /// The club to suggest for `yards`. Always nil in Competition Mode. Each club is judged on its logged average once it
    /// has at least five samples, otherwise on its bag carry, and the closest club across that blended table wins.
    /// `usesBagFallback` says when the pick came from the bag.
    public func recommendClub(for yards: Int, competitionMode: Bool) -> Club? {
        recommendation(for: yards, competitionMode: competitionMode)?.club
    }

    /// What a suggestion is built on, so the screen can say so honestly.
    public enum Basis: Equatable, Sendable {
        case loggedShots
        case enteredCarry
        case estimatedForHandicap

        /// Short phrase for the Play tab, for example "Estimated for your handicap".
        public var label: String {
            switch self {
            case .loggedShots: return "from your logged shots"
            case .enteredCarry: return "from your own numbers"
            case .estimatedForHandicap: return "Estimated for your handicap"
            }
        }
    }

    public struct Recommendation: Equatable, Sendable {
        public let club: Club
        public let expectedYards: Int
        public let usesBagFallback: Bool
        public let basis: Basis
    }

    public func recommendation(for yards: Int, competitionMode: Bool) -> Recommendation? {
        if competitionMode { return nil }
        guard yards > 0 else { return nil }
        // One table for every club: the logged average once a club has enough samples, otherwise its bag carry.
        var options: [Club: (yards: Int, basis: Basis)] = [:]
        for (club, carry) in bagCarries {
            options[club] = (carry, estimatedClubs.contains(club) ? .estimatedForHandicap : .enteredCarry)
        }
        for stat in stats.values {
            guard stat.lengthSampleCount >= Self.minSamples, let average = stat.averageYards else { continue }
            options[stat.club] = (average, .loggedShots)
        }
        let table = options.map { ($0.key, $0.value.yards) }
        guard let pick = Self.closest(to: yards, in: table), let chosen = options[pick.0] else { return nil }
        return Recommendation(
            club: pick.0, expectedYards: pick.1, usesBagFallback: chosen.basis != .loggedShots, basis: chosen.basis
        )
    }

    /// The shortest club that reaches `yards`; the longest club if none does. Ties go to the shorter club.
    private static func closest(to yards: Int, in options: [(Club, Int)]) -> (Club, Int)? {
        guard !options.isEmpty else { return nil }
        let reaching = options.filter { $0.1 >= yards }
        if let best = reaching.min(by: { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.bagOrder > $1.0.bagOrder }) { return best }
        return options.max { $0.1 < $1.1 }
    }

    /// Readout lines for My Bag, for example "7 iron · avg 152 yd · misses right 40%". Hidden in Competition Mode until the round is final.
    public func summaryLines(competitionMode: Bool) -> [String] {
        if competitionMode { return [] }
        return stats.values.sorted { $0.club.bagOrder < $1.club.bagOrder }.map { stat in
            var line = stat.club.displayName
            if let avg = stat.averageYards { line += " · avg \(avg) yd" }
            line += " · \(stat.shotCount) \(stat.shotCount == 1 ? "shot" : "shots")"
            if let miss = stat.topMiss, stat.topMissShare >= 0.3 { line += " · misses \(miss.displayName) \(Int((stat.topMissShare * 100).rounded()))%" }
            return line
        }
    }
}
