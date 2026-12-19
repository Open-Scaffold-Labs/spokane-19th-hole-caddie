import Foundation

// MARK: - Hole stats recorded on the card

/// Where the tee shot finished on a par 4 or par 5.
public enum FairwayResult: String, CaseIterable, Codable, Sendable, Identifiable {
    case left, hit, right, notApplicable

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .left: return "Left"
        case .hit: return "Hit"
        case .right: return "Right"
        case .notApplicable: return "Not applicable"
        }
    }

    /// Chip label on the score sheet.
    public var shortLabel: String {
        switch self {
        case .left: return "L"
        case .hit: return "Hit"
        case .right: return "R"
        case .notApplicable: return "–"
        }
    }
}

/// The four parts of the game strokes gained is split into.
public enum StrokesGainedCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case offTheTee, approach, aroundTheGreen, putting

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .offTheTee: return "Off the Tee"
        case .approach: return "Approach"
        case .aroundTheGreen: return "Around the Green"
        case .putting: return "Putting"
        }
    }
}

/// First-putt distance buckets for make percentage.
public enum PuttDistanceBucket: String, CaseIterable, Codable, Sendable, Identifiable {
    case under5, fiveToTen, tenToTwenty, twentyPlus

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .under5: return "<5 ft"
        case .fiveToTen: return "5–10 ft"
        case .tenToTwenty: return "10–20 ft"
        case .twentyPlus: return "20+ ft"
        }
    }

    /// Under 5 ft, 5 to under 10 ft, 10 to under 20 ft, 20 ft and more.
    public init(feet: Int) {
        switch feet {
        case ..<5: self = .under5
        case 5..<10: self = .fiveToTen
        case 10..<20: self = .tenToTwenty
        default: self = .twentyPlus
        }
    }
}

/// One fully described shot: where it started, where it finished, and any penalty it cost.
public struct StrokesGainedShot: Equatable, Sendable {
    public var startLie: StrokesGainedLie
    /// Yards to the hole off the green; feet on the green.
    public var startDistance: Double
    public var endLie: StrokesGainedLie
    public var endDistance: Double
    public var holed: Bool
    public var penaltyStrokes: Int
    /// True for the first shot of the hole.
    public var isTeeShot: Bool

    public init(startLie: StrokesGainedLie, startDistance: Double, endLie: StrokesGainedLie, endDistance: Double,
                holed: Bool = false, penaltyStrokes: Int = 0, isTeeShot: Bool = false) {
        self.startLie = startLie
        self.startDistance = startDistance
        self.endLie = endLie
        self.endDistance = endDistance
        self.holed = holed
        self.penaltyStrokes = max(0, penaltyStrokes)
        self.isTeeShot = isTeeShot
    }
}

/// One hole of one round, from either shot-by-shot logging or the quick score sheet (score, putts, first putt, fairway).
public struct HolePerformance: Equatable, Sendable {
    public var hole: Int
    public var par: Int?
    public var yards: Int?
    public var strokes: Int?
    public var putts: Int?
    public var firstPuttFeet: Int?
    public var fairway: FairwayResult?
    /// Stated or inferred green in regulation. Nil when it cannot be known.
    public var greenInRegulation: Bool?
    public var penaltyStrokes: Int
    /// Shot-by-shot positions, when every shot on the hole was logged with a start position.
    public var shots: [StrokesGainedShot]

    public init(hole: Int, par: Int?, yards: Int?, strokes: Int?, putts: Int? = nil, firstPuttFeet: Int? = nil,
                fairway: FairwayResult? = nil, greenInRegulation: Bool? = nil, penaltyStrokes: Int = 0,
                shots: [StrokesGainedShot] = []) {
        self.hole = hole
        self.par = par
        self.yards = yards
        self.strokes = strokes
        self.putts = putts
        self.firstPuttFeet = firstPuttFeet
        self.fairway = fairway
        self.greenInRegulation = greenInRegulation
        self.penaltyStrokes = penaltyStrokes
        self.shots = shots
    }

    /// Hole length used for the tee baseline. Falls back to a typical length for the par when no yardage is published.
    public var effectiveYards: Double {
        if let yards, yards > 0 { return Double(yards) }
        switch par ?? 4 {
        case 3: return 170
        case 5: return 500
        default: return 370
        }
    }

    /// GIR as stated, otherwise inferred from strokes, putts and par.
    public var resolvedGIR: Bool? {
        if let greenInRegulation { return greenInRegulation }
        guard let strokes, let putts, let par else { return nil }
        return strokes - putts <= par - 2
    }
}

/// One round's holes for analytics.
public struct RoundPerformance: Equatable, Sendable, Identifiable {
    public var id: String
    public var course: SpokaneCourse
    public var date: Date
    public var holes: [HolePerformance]
    public var isSample: Bool
    public var isLive: Bool

    public init(id: String, course: SpokaneCourse, date: Date, holes: [HolePerformance], isSample: Bool = false, isLive: Bool = false) {
        self.id = id
        self.course = course
        self.date = date
        self.holes = holes
        self.isSample = isSample
        self.isLive = isLive
    }
}

/// Strokes gained for one hole, split by category. The four categories always add up to `total`.
public struct HoleStrokesGained: Equatable, Sendable {
    public var total: Double
    public var offTheTee: Double
    public var approach: Double
    public var aroundTheGreen: Double
    public var putting: Double
    /// True when the split came from shot-by-shot positions; false when estimated from the quick hole stats.
    public var fromShots: Bool

    public func value(for category: StrokesGainedCategory) -> Double {
        switch category {
        case .offTheTee: return offTheTee
        case .approach: return approach
        case .aroundTheGreen: return aroundTheGreen
        case .putting: return putting
        }
    }
}

public struct PuttBucketStat: Equatable, Sendable, Identifiable {
    public let bucket: PuttDistanceBucket
    public let attempts: Int
    public let made: Int

    public var id: String { bucket.rawValue }
    /// Nil when there were no first putts in this bucket.
    public var makeRate: Double? { attempts > 0 ? Double(made) / Double(attempts) : nil }
}

/// Everything the Strokes Gained & Putting screen shows, for one benchmark.
public struct RoundPerformanceSummary: Equatable, Sendable {
    public var benchmark: StrokesGainedBenchmark
    public var roundsCounted: Int
    public var holesCounted: Int
    /// 18-hole rounds' worth of scored holes (holesCounted / 18), so a 9-hole round counts as half a round.
    public var roundEquivalents: Double
    public var includesLiveRound: Bool

    public var sgTotal: Double
    public var sgOffTheTee: Double
    public var sgApproach: Double
    public var sgAroundTheGreen: Double
    public var sgPutting: Double

    public var sgTotalPerRound: Double
    public var sgOffTheTeePerRound: Double
    public var sgApproachPerRound: Double
    public var sgAroundTheGreenPerRound: Double
    public var sgPuttingPerRound: Double

    public var puttsPerRound: Double?
    public var puttsPerGIR: Double?
    public var onePuttRate: Double?
    public var threePuttRate: Double?
    public var scramblingRate: Double?
    public var fairwaysHitRate: Double?
    public var girRate: Double?
    public var puttBuckets: [PuttBucketStat]

    /// Lowest strokes-gained category, or nil when nothing is counted.
    public var biggestOpportunityCategory: StrokesGainedCategory?
    /// Plain-English one-sentence insight. The screen hides it in Competition Mode.
    public var biggestOpportunity: String?

    public var hasData: Bool { holesCounted > 0 }

    public func perRound(for category: StrokesGainedCategory) -> Double {
        switch category {
        case .offTheTee: return sgOffTheTeePerRound
        case .approach: return sgApproachPerRound
        case .aroundTheGreen: return sgAroundTheGreenPerRound
        case .putting: return sgPuttingPerRound
        }
    }

    public func total(for category: StrokesGainedCategory) -> Double {
        switch category {
        case .offTheTee: return sgOffTheTee
        case .approach: return sgApproach
        case .aroundTheGreen: return sgAroundTheGreen
        case .putting: return sgPutting
        }
    }
}

// MARK: - Engine

public enum StrokesGainedEngine {
    /// Around the green means a non-tee shot starting 30 yards or less from the hole.
    public static let aroundTheGreenYards = 30.0

    // MARK: Shot by shot

    public static func category(for shot: StrokesGainedShot, par: Int) -> StrokesGainedCategory {
        if shot.startLie == .green { return .putting }
        if shot.isTeeShot { return par >= 4 ? .offTheTee : .approach }
        return shot.startDistance <= aroundTheGreenYards ? .aroundTheGreen : .approach
    }

    /// SG = E(start) − E(end) − 1 − penalty, with E(holed) = 0.
    public static func strokesGained(for shot: StrokesGainedShot, benchmark: StrokesGainedBenchmark) -> Double {
        let start = ExpectedStrokes.expected(lie: shot.startLie, distance: shot.startDistance, benchmark: benchmark)
        let end = shot.holed ? 0 : ExpectedStrokes.expected(lie: shot.endLie, distance: shot.endDistance, benchmark: benchmark)
        return start - end - 1 - Double(shot.penaltyStrokes)
    }

    // MARK: Hole

    /// Strokes gained on one hole, or nil when the hole has no score or no published par.
    public static func holeStrokesGained(_ hole: HolePerformance, benchmark: StrokesGainedBenchmark) -> HoleStrokesGained? {
        guard let strokes = hole.strokes, let par = hole.par, strokes > 0 else { return nil }
        let teeExpected = ExpectedStrokes.teeShot(holeYards: hole.effectiveYards, benchmark: benchmark)

        // Shot by shot: only when the logged shots (plus penalties) account for every stroke and the last one was holed.
        if !hole.shots.isEmpty {
            let accounted = hole.shots.count + hole.shots.reduce(0) { $0 + $1.penaltyStrokes }
            if accounted == strokes, hole.shots.last?.holed == true {
                var result = HoleStrokesGained(total: 0, offTheTee: 0, approach: 0, aroundTheGreen: 0, putting: 0, fromShots: true)
                for shot in hole.shots {
                    let sg = strokesGained(for: shot, benchmark: benchmark)
                    switch category(for: shot, par: par) {
                    case .offTheTee: result.offTheTee += sg
                    case .approach: result.approach += sg
                    case .aroundTheGreen: result.aroundTheGreen += sg
                    case .putting: result.putting += sg
                    }
                }
                result.total = result.offTheTee + result.approach + result.aroundTheGreen + result.putting
                return result
            }
        }

        // Quick hole stats. The hole total is exact: E(tee) − strokes. The split into categories is an estimate.
        let total = teeExpected - Double(strokes)
        let gir = hole.resolvedGIR
        let firstPutt = Double(hole.firstPuttFeet ?? typicalFirstPuttFeet(gir: gir, benchmark: benchmark))

        var putting = 0.0
        var strokesOnGreen: Int
        if let putts = hole.putts {
            strokesOnGreen = putts
            // Putting SG telescopes: E(first putt) − putts, whatever happened between putts.
            putting = putts == 0 ? 0 : ExpectedStrokes.expected(lie: .green, distance: firstPutt, benchmark: benchmark) - Double(putts)
        } else {
            // No putts logged: assume two putts and give putting no credit or blame.
            strokesOnGreen = min(2, strokes - 1)
            putting = 0
        }
        let nonPutting = total - putting
        let strokesBeforeGreen = max(0, strokes - strokesOnGreen)

        var offTheTee = 0.0
        var approach = 0.0
        var around = 0.0

        if par >= 4 {
            // Tee shot: estimate where it finished from the fairway result and a typical drive for the benchmark.
            let remaining = max(20, hole.effectiveYards - typicalDriveYards(benchmark))
            let lieAfter: StrokesGainedLie
            switch hole.fairway {
            case .left, .right: lieAfter = .rough
            case .hit, .notApplicable, nil: lieAfter = .fairway
            }
            let penaltyOnTee = (lieAfter == .rough && hole.penaltyStrokes > 0) ? 1 : 0
            offTheTee = teeExpected - ExpectedStrokes.expected(lie: lieAfter, distance: remaining, benchmark: benchmark) - 1 - Double(penaltyOnTee)
            let rest = nonPutting - offTheTee
            if gir == false, strokesBeforeGreen >= 3 {
                around = estimatedAroundTheGreen(firstPuttFeet: firstPutt, benchmark: benchmark)
                approach = rest - around
            } else {
                approach = rest
            }
        } else if gir == false, strokesBeforeGreen >= 2 {
            // Par 3: the tee shot is an approach shot.
            around = estimatedAroundTheGreen(firstPuttFeet: firstPutt, benchmark: benchmark)
            approach = nonPutting - around
        } else {
            approach = nonPutting
        }
        return HoleStrokesGained(total: total, offTheTee: offTheTee, approach: approach, aroundTheGreen: around,
                                 putting: putting, fromShots: false)
    }

    /// A missed green usually leaves a short shot of about 15 yards from just off the green; the chip or pitch ends at
    /// the first-putt distance. One around-the-green stroke is assumed.
    static func estimatedAroundTheGreen(firstPuttFeet: Double, benchmark: StrokesGainedBenchmark) -> Double {
        let start = ExpectedStrokes.expected(lie: .rough, distance: 15, benchmark: benchmark)
        let end = ExpectedStrokes.expected(lie: .green, distance: firstPuttFeet, benchmark: benchmark)
        return start - end - 1
    }

    static func typicalDriveYards(_ benchmark: StrokesGainedBenchmark) -> Double {
        switch benchmark {
        case .tourPro: return 285
        case .scratch: return 260
        case .handicap5: return 245
        case .handicap10: return 228
        case .handicap15: return 212
        case .handicap20: return 195
        }
    }

    static func typicalFirstPuttFeet(gir: Bool?, benchmark: StrokesGainedBenchmark) -> Int {
        switch gir {
        case .some(true): return 28
        case .some(false): return 7
        case nil: return 20
        }
    }

    // MARK: Rounds

    /// Summary across rounds for one benchmark. Holes without a score or without a published par are not counted.
    public static func summary(rounds: [RoundPerformance], benchmark: StrokesGainedBenchmark) -> RoundPerformanceSummary {
        var holesCounted = 0
        var roundsCounted = 0
        var includesLive = false
        var totals: [StrokesGainedCategory: Double] = [:]
        var sgTotal = 0.0

        var puttsTotal = 0, holesWithPutts = 0
        var girPutts = 0, girPuttsHoles = 0
        var onePutts = 0, threePutts = 0
        var scrambleChances = 0, scrambles = 0
        var fairwayChances = 0, fairwaysHit = 0
        var girChances = 0, girs = 0
        var bucketAttempts: [PuttDistanceBucket: Int] = [:]
        var bucketMade: [PuttDistanceBucket: Int] = [:]

        for round in rounds {
            var roundHoles = 0
            for hole in round.holes {
                guard let sg = holeStrokesGained(hole, benchmark: benchmark) else { continue }
                roundHoles += 1
                sgTotal += sg.total
                for category in StrokesGainedCategory.allCases { totals[category, default: 0] += sg.value(for: category) }

                let gir = hole.resolvedGIR
                var putts = hole.putts
                var firstPuttFeet = hole.firstPuttFeet
                if putts == nil, sg.fromShots {
                    let puttShots = hole.shots.filter { $0.startLie == .green }
                    putts = puttShots.count
                    if let first = puttShots.first { firstPuttFeet = Int(first.startDistance.rounded()) }
                }
                if let putts {
                    puttsTotal += putts
                    holesWithPutts += 1
                    if putts <= 1 { onePutts += 1 }
                    if putts >= 3 { threePutts += 1 }
                    if gir == true {
                        girPutts += putts
                        girPuttsHoles += 1
                    }
                    if let feet = firstPuttFeet, putts >= 1 {
                        let bucket = PuttDistanceBucket(feet: feet)
                        bucketAttempts[bucket, default: 0] += 1
                        if putts == 1 { bucketMade[bucket, default: 0] += 1 }
                    }
                }
                if let gir {
                    girChances += 1
                    if gir { girs += 1 }
                    if !gir, let strokes = hole.strokes, let par = hole.par {
                        scrambleChances += 1
                        if strokes <= par { scrambles += 1 }
                    }
                }
                if let par = hole.par, par >= 4, let fairway = hole.fairway, fairway != .notApplicable {
                    fairwayChances += 1
                    if fairway == .hit { fairwaysHit += 1 }
                }
            }
            if roundHoles > 0 {
                holesCounted += roundHoles
                roundsCounted += 1
                if round.isLive { includesLive = true }
            }
        }

        let equivalents = Double(holesCounted) / 18
        func perRound(_ value: Double) -> Double { equivalents > 0 ? value / equivalents : 0 }
        func rate(_ n: Int, _ d: Int) -> Double? { d > 0 ? Double(n) / Double(d) : nil }

        var summary = RoundPerformanceSummary(
            benchmark: benchmark, roundsCounted: roundsCounted, holesCounted: holesCounted, roundEquivalents: equivalents,
            includesLiveRound: includesLive,
            sgTotal: sgTotal, sgOffTheTee: totals[.offTheTee] ?? 0, sgApproach: totals[.approach] ?? 0,
            sgAroundTheGreen: totals[.aroundTheGreen] ?? 0, sgPutting: totals[.putting] ?? 0,
            sgTotalPerRound: perRound(sgTotal), sgOffTheTeePerRound: perRound(totals[.offTheTee] ?? 0),
            sgApproachPerRound: perRound(totals[.approach] ?? 0), sgAroundTheGreenPerRound: perRound(totals[.aroundTheGreen] ?? 0),
            sgPuttingPerRound: perRound(totals[.putting] ?? 0),
            puttsPerRound: holesWithPutts > 0 ? Double(puttsTotal) * 18 / Double(holesWithPutts) : nil,
            puttsPerGIR: girPuttsHoles > 0 ? Double(girPutts) / Double(girPuttsHoles) : nil,
            onePuttRate: rate(onePutts, holesWithPutts),
            threePuttRate: rate(threePutts, holesWithPutts),
            scramblingRate: rate(scrambles, scrambleChances),
            fairwaysHitRate: rate(fairwaysHit, fairwayChances),
            girRate: rate(girs, girChances),
            puttBuckets: PuttDistanceBucket.allCases.map { PuttBucketStat(bucket: $0, attempts: bucketAttempts[$0] ?? 0, made: bucketMade[$0] ?? 0) },
            biggestOpportunityCategory: nil, biggestOpportunity: nil
        )
        if holesCounted > 0 {
            let order = StrokesGainedCategory.allCases
            let lowest = order.min { a, b in
                let va = summary.perRound(for: a), vb = summary.perRound(for: b)
                if va != vb { return va < vb }
                return order.firstIndex(of: a)! < order.firstIndex(of: b)!
            }
            if let lowest {
                summary.biggestOpportunityCategory = lowest
                let value = summary.perRound(for: lowest)
                let signed = formatSigned(value)
                if value < -0.05 {
                    summary.biggestOpportunity = "\(lowest.displayName) is your biggest opportunity: \(signed) strokes per round compared with \(benchmark.displayName)."
                } else {
                    summary.biggestOpportunity = "\(lowest.displayName) is your smallest edge: \(signed) strokes per round compared with \(benchmark.displayName)."
                }
            }
        }
        return summary
    }

    /// "+0.8", "−1.2" or "0.0" (one decimal; values that round to zero show "0.0").
    public static func formatSigned(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if rounded == 0 { return "0.0" }
        return (rounded > 0 ? "+" : "−") + String(format: "%.1f", abs(rounded))
    }

    /// "45%", or "—" when there is nothing to measure.
    public static func formatPercent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return "\(Int((value * 100).rounded()))%"
    }

    /// "31.2", or "—".
    public static func formatNumber(_ value: Double?, decimals: Int = 1) -> String {
        guard let value else { return "—" }
        return String(format: "%.*f", decimals, value)
    }
}
