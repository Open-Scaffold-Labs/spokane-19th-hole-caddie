import Foundation

public enum ScoreRules {
    public static let holeRange = 1...18
    public static let strokeRange = 1...15
    /// Widest stroke range accepted when restoring or layering saved scores.
    public static let restoredStrokeRange = 1...20

    /// Keeps only entries for known players, holes 1...18 and strokes 1...20. Invalid entries are dropped, never clamped.
    public static func sanitized(_ scores: [String: [Int: Int]], validPlayerIDs: Set<String>) -> [String: [Int: Int]] {
        var result: [String: [Int: Int]] = [:]
        for (playerID, holes) in scores where validPlayerIDs.contains(playerID) {
            let kept = holes.filter { holeRange.contains($0.key) && restoredStrokeRange.contains($0.value) }
            if !kept.isEmpty { result[playerID] = kept }
        }
        return result
    }
}

public enum RoundError: Error, Equatable, Sendable {
    case invalidHole(Int)
    case invalidStrokes(Int)
    case unknownPlayer(String)
    case duplicatePlayer(String)
}

public struct Player: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    /// Handicap strokes (whole strokes, negative values are treated as 0).
    public let handicap: Int

    public init(id: String, name: String, handicap: Int) {
        self.id = id
        self.name = name
        self.handicap = handicap
    }
}

public struct Round: Identifiable, Equatable, Codable, Sendable {
    public static let sampleLabel = "Sample · fictional"

    public let id: String
    public let title: String
    public let course: SpokaneCourse
    public let date: Date
    public let players: [Player]
    /// playerID -> holeNumber -> strokes
    public let scores: [String: [Int: Int]]
    public let isSampleData: Bool

    /// Validates the course ID against the Spokane allowlist, and every score against the player list and score ranges.
    public init(
        id: String, title: String, courseID: String, date: Date,
        players: [Player], scores: [String: [Int: Int]] = [:], isSampleData: Bool = false
    ) throws {
        let course = try SpokaneCourseAllowlist.validateCourseID(courseID, for: .round)
        try Self.validate(players: players, scores: scores)
        self.init(id: id, title: title, course: course, date: date, players: players, scores: scores, isSampleData: isSampleData)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, course, date, players, scores, isSampleData
    }

    /// Decoding applies the same player and score validation as the throwing initializer.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let players = try c.decode([Player].self, forKey: .players)
        let scores = try c.decode([String: [Int: Int]].self, forKey: .scores)
        try Self.validate(players: players, scores: scores)
        self.init(
            id: try c.decode(String.self, forKey: .id), title: try c.decode(String.self, forKey: .title),
            course: try c.decode(SpokaneCourse.self, forKey: .course), date: try c.decode(Date.self, forKey: .date),
            players: players, scores: scores, isSampleData: try c.decode(Bool.self, forKey: .isSampleData)
        )
    }

    private static func validate(players: [Player], scores: [String: [Int: Int]]) throws {
        var known = Set<String>()
        for player in players where !known.insert(player.id).inserted {
            throw RoundError.duplicatePlayer(player.id)
        }
        for (playerID, holes) in scores {
            guard known.contains(playerID) else { throw RoundError.unknownPlayer(playerID) }
            for (hole, strokes) in holes {
                guard ScoreRules.holeRange.contains(hole) else { throw RoundError.invalidHole(hole) }
                guard ScoreRules.strokeRange.contains(strokes) else { throw RoundError.invalidStrokes(strokes) }
            }
        }
    }

    init(
        id: String, title: String, course: SpokaneCourse, date: Date,
        players: [Player], scores: [String: [Int: Int]], isSampleData: Bool
    ) {
        self.id = id
        self.title = title
        self.course = course
        self.date = date
        self.players = players
        self.scores = scores
        self.isSampleData = isSampleData
    }

    public func player(id: String) -> Player? { players.first { $0.id == id } }

    public func scorecard(for player: Player) -> Scorecard {
        Scorecard(course: course, handicap: player.handicap, strokes: scores[player.id] ?? [:])
    }

    /// Returns a copy with `overlay` scores replacing this round's scores hole by hole.
    public func applying(scores overlay: [String: [Int: Int]]) -> Round {
        var merged = scores
        let safe = ScoreRules.sanitized(overlay, validPlayerIDs: Set(players.map(\.id)))
        for (playerID, holes) in safe {
            merged[playerID, default: [:]].merge(holes) { _, new in new }
        }
        return Round(id: id, title: title, course: course, date: date, players: players, scores: merged, isSampleData: isSampleData)
    }

    /// Per-player hole scores for the game engines, gross or net of handicap strokes.
    public func effectiveScores(net: Bool) -> [String: [Int: Int]] {
        var result: [String: [Int: Int]] = [:]
        for player in players {
            let card = scorecard(for: player)
            var holes: [Int: Int] = [:]
            for hole in card.scoredHoles {
                holes[hole] = net ? card.net(onHole: hole) : card.strokes[hole]
            }
            result[player.id] = holes
        }
        return result
    }

    /// Default Nassau sides: two players head to head, or four players as 1st+3rd vs 2nd+4th. Nil for other counts.
    public var defaultNassauSides: (a: [String], b: [String])? {
        let ids = players.map(\.id)
        switch ids.count {
        case 2: return ([ids[0]], [ids[1]])
        case 4: return ([ids[0], ids[2]], [ids[1], ids[3]])
        default: return nil
        }
    }
}

/// One player's card on one course, with handicap stroke allocation by stroke index.
public struct Scorecard: Equatable, Sendable {
    public let course: SpokaneCourse
    public let handicap: Int
    public let strokes: [Int: Int]

    public init(course: SpokaneCourse, handicap: Int, strokes: [Int: Int]) {
        self.course = course
        self.handicap = handicap
        self.strokes = strokes
    }

    public var scoredHoles: [Int] { strokes.keys.filter { ScoreRules.holeRange.contains($0) }.sorted() }
    public var holesPlayed: Int { scoredHoles.count }

    public var front9: Int { sum(1...9) }
    public var back9: Int { sum(10...18) }
    public var total: Int { front9 + back9 }

    /// Handicap strokes received on a hole: handicap / 18 on every hole, plus one more on the hardest (handicap % 18) holes.
    /// Until the City scorecard publishes stroke indexes, only the whole-round part (handicap / 18 per hole) can be placed.
    public func strokesReceived(onHole hole: Int) -> Int {
        guard course.hole(hole) != nil else { return 0 }
        return StrokeAllocation.strokes(handicap: handicap, strokeIndex: course.hole(hole)?.strokeIndex)
    }

    /// Handicap strokes that cannot be placed on a hole because the course has no published stroke index yet.
    public var unallocatedHandicapStrokes: Int {
        course.hasPublishedStrokeIndexes ? 0 : max(0, handicap) % 18
    }

    /// Every handicap stroke this player is owed but that the app does not apply, because Nassau and the leaderboard
    /// fall back to gross until the course publishes stroke indexes. 0 once stroke indexes are published.
    public var pendingHandicapStrokes: Int {
        ScoringBasis(hasPublishedStrokeIndexes: course.hasPublishedStrokeIndexes).pendingStrokes(handicap: handicap)
    }

    public func net(onHole hole: Int) -> Int? {
        strokes[hole].map { $0 - strokesReceived(onHole: hole) }
    }

    public var netTotal: Int { scoredHoles.reduce(0) { $0 + (net(onHole: $1) ?? 0) } }

    /// Scored holes whose par is published. To-par only counts these, so a missing par never becomes a guessed one.
    public var scoredHolesWithPar: [Int] { scoredHoles.filter { course.hole($0)?.par != nil } }
    public var scoredHolesWithoutPar: [Int] { scoredHoles.filter { course.hole($0)?.par == nil } }

    public var parPlayed: Int { scoredHolesWithPar.reduce(0) { $0 + (course.hole($1)?.par ?? 0) } }
    public var grossToPar: Int { scoredHolesWithPar.reduce(0) { $0 + (strokes[$1] ?? 0) } - parPlayed }
    public var netToPar: Int { scoredHolesWithPar.reduce(0) { $0 + (net(onHole: $1) ?? 0) } - parPlayed }

    private func sum(_ range: ClosedRange<Int>) -> Int {
        range.reduce(0) { $0 + (strokes[$1] ?? 0) }
    }
}

/// How handicap games are actually scored for a course. Net needs a published stroke index on every hole; until then
/// games are settled gross and labeled that way, so a gross result is never shown as "net".
public enum ScoringBasis: String, Codable, Sendable {
    case net
    case grossStrokeIndexPending

    public init(hasPublishedStrokeIndexes: Bool) {
        self = hasPublishedStrokeIndexes ? .net : .grossStrokeIndexPending
    }

    public static func forCourse(_ course: SpokaneCourse) -> ScoringBasis {
        ScoringBasis(hasPublishedStrokeIndexes: course.hasPublishedStrokeIndexes)
    }

    /// Handicap strokes left unapplied under this basis: all of them while gross is the fallback, none when net.
    public func pendingStrokes(handicap: Int) -> Int {
        usesNet ? 0 : max(0, handicap)
    }

    public var usesNet: Bool { self == .net }

    /// Plain label for Nassau and the leaderboard.
    public var label: String {
        switch self {
        case .net: return "Net strokes"
        case .grossStrokeIndexPending: return "Gross (stroke index pending)"
        }
    }

    public static let pendingExplanation = "Handicap strokes pending official scorecard stroke index"

    /// "10 strokes pending", or nil when nothing is pending.
    public static func pendingLine(strokes: Int) -> String? {
        guard strokes > 0 else { return nil }
        return "\(strokes) \(strokes == 1 ? "stroke" : "strokes") pending"
    }
}

/// Pure handicap stroke placement by stroke index.
public enum StrokeAllocation {
    /// Strokes a player with `handicap` receives on a hole with `strokeIndex` (1 = hardest).
    /// With no stroke index, only the even part (handicap / 18) is placed; plus handicaps receive none.
    public static func strokes(handicap: Int, strokeIndex: Int?) -> Int {
        let h = max(0, handicap)
        guard let index = strokeIndex else { return h / 18 }
        return h / 18 + (h % 18 >= index ? 1 : 0)
    }
}
