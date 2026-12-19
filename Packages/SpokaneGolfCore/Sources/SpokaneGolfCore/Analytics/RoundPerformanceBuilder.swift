import Foundation

/// Turns the golfer's local journal plus their rounds into `RoundPerformance` values for the analytics engine.
public enum RoundPerformanceBuilder {
    /// One round's worth of journal entries for the golfer.
    ///
    /// Hole stats use the newest active hole result that states each value, so a later score-only entry never wipes
    /// putts, first-putt distance or fairway recorded earlier, and undo brings back the value before.
    public static func performance(
        id: String, course: SpokaneCourse, date: Date, journal: ShotJournal, roundID: String?,
        scores: [Int: Int]? = nil, isLive: Bool = false
    ) -> RoundPerformance {
        let results = journal.holeResults(roundID: roundID)
        let shots = journal.activeShots(roundID: roundID).map(\.shot)
        let journalScores = journal.holeScores(roundID: roundID)
        var holes: [HolePerformance] = []
        for number in ScoreRules.holeRange {
            let info = course.hole(number)
            let par = info?.par
            let onHole = results.filter { $0.hole == number }
            let strokes = scores?[number] ?? journalScores[number]
            let holeShots = shots.filter { $0.hole == number }
            guard strokes != nil || !onHole.isEmpty || !holeShots.isEmpty else { continue }

            let putts = onHole.reversed().compactMap(\.putts).first
            let firstPutt = onHole.reversed().compactMap(\.firstPuttFeet).first
            let fairway = onHole.reversed().compactMap(\.fairwayResult).first
            let penalties = max(onHole.map(\.penaltyStrokes).max() ?? 0, holeShots.reduce(0) { $0 + $1.penaltyStrokes })
            var gir: Bool?
            if let stated = onHole.reversed().map(\.greenInRegulation).first(where: { $0 != .unknown }) {
                gir = (stated == .yes || stated == .inferredYes)
            }
            let chain = shotChain(holeShots, holeYards: info?.osmLineYards, strokes: strokes)
            holes.append(HolePerformance(
                hole: number, par: par, yards: info?.osmLineYards, strokes: strokes, putts: putts,
                firstPuttFeet: firstPutt, fairway: fairway, greenInRegulation: gir, penaltyStrokes: penalties,
                shots: chain
            ))
        }
        return RoundPerformance(id: id, course: course, date: date, holes: holes, isLive: isLive)
    }

    /// Builds start and end positions for every shot on a hole. Returns an empty list (so the hole falls back to its
    /// quick stats) when any shot's start position cannot be known.
    static func shotChain(_ shots: [ShotDraft], holeYards: Int?, strokes: Int?) -> [StrokesGainedShot] {
        guard !shots.isEmpty else { return [] }
        struct Position { var lie: StrokesGainedLie; var distance: Double }
        var starts: [Position] = []
        for (index, shot) in shots.enumerated() {
            let previous = index > 0 ? shots[index - 1] : nil
            var lie: StrokesGainedLie?
            if let start = shot.startLie {
                lie = StrokesGainedLie(start)
            } else if index == 0 {
                lie = .tee
            } else if let result = previous?.resultLie {
                lie = StrokesGainedLie(result)
            } else if previous?.club?.isPutter == true {
                lie = .green
            }
            guard var startLie = lie else { return [] }
            if shot.club?.isPutter == true { startLie = .green }
            let distance: Double?
            if startLie == .green {
                distance = (shot.puttLengthFeet ?? previous?.leaveFeet).map(Double.init)
            } else if let yards = shot.yardsToPinBefore {
                distance = Double(yards)
            } else if index == 0, let holeYards {
                distance = Double(holeYards)
            } else {
                distance = nil
            }
            guard let distance else { return [] }
            starts.append(Position(lie: startLie, distance: distance))
        }
        let accounted = shots.count + shots.reduce(0) { $0 + $1.penaltyStrokes }
        // Without a recorded score, assume the last logged shot finished the hole.
        let finished = strokes.map { $0 == accounted } ?? true
        guard finished else { return [] }

        var chain: [StrokesGainedShot] = []
        for index in shots.indices {
            let last = index == shots.count - 1
            let end = last ? Position(lie: .green, distance: 0) : starts[index + 1]
            chain.append(StrokesGainedShot(
                startLie: starts[index].lie, startDistance: starts[index].distance,
                endLie: end.lie, endDistance: end.distance, holed: last,
                penaltyStrokes: shots[index].penaltyStrokes, isTeeShot: index == 0
            ))
        }
        return chain
    }
}

/// Three deterministic sample rounds (Downriver, Indian Canyon and the Creek at Qualchan) for the
/// "Preview sample rounds" toggle. Fictional scores for a mid-handicap golfer, labelled as sample data.
public enum SampleStrokesGainedRounds {
    public static let sampleLabel = "Sample · fictional"

    struct Line {
        let strokes: Int
        let putts: Int
        let firstPuttFeet: Int
        let fairway: FairwayResult?
    }

    static func line(_ strokes: Int, _ putts: Int, _ feet: Int, _ fairway: FairwayResult? = nil) -> Line {
        Line(strokes: strokes, putts: putts, firstPuttFeet: feet, fairway: fairway)
    }

    static let downriver: [Line] = [
        line(5, 2, 24, .hit), line(4, 2, 30), line(5, 2, 18, .left), line(4, 1, 6, .hit), line(6, 3, 35, .right),
        line(3, 2, 12), line(6, 2, 20, .hit), line(3, 1, 4), line(4, 2, 15, .hit), line(5, 2, 22, .left),
        line(4, 2, 9, .hit), line(4, 2, 25), line(6, 2, 14, .right), line(5, 1, 3, .hit), line(4, 2, 11, .hit),
        line(3, 2, 16), line(5, 3, 28, .left), line(4, 1, 2, .hit),
    ]

    static let indianCanyon: [Line] = [
        line(6, 2, 20, .right), line(5, 2, 26, .hit), line(4, 1, 5, .hit), line(3, 2, 10), line(5, 2, 19, .left),
        line(5, 3, 32, .hit), line(4, 2, 8, .hit), line(4, 2, 27), line(5, 2, 12, .right), line(5, 2, 21, .hit),
        line(3, 1, 3), line(6, 2, 17, .left), line(3, 2, 14), line(5, 2, 24, .hit), line(4, 2, 7, .hit),
        line(5, 2, 13, .right), line(4, 1, 4, .hit), line(5, 2, 18, .hit),
    ]

    static let qualchan: [Line] = [
        line(4, 2, 13, .hit), line(5, 3, 30, .left), line(6, 2, 22, .hit), line(3, 1, 5), line(5, 2, 15, .right),
        line(4, 2, 9, .hit), line(4, 2, 20), line(4, 1, 3, .hit), line(5, 2, 17, .left), line(4, 2, 10, .hit),
        line(3, 2, 8), line(5, 2, 26, .right), line(4, 2, 6, .hit), line(2, 1, 2), line(5, 3, 33, .hit),
        line(5, 2, 19, .hit), line(4, 1, 4, .left), line(6, 2, 12, .hit),
    ]

    static func round(id: String, course: SpokaneCourse, daysAgo: Int, lines: [Line]) -> RoundPerformance {
        let holes = lines.enumerated().map { index, line -> HolePerformance in
            let number = index + 1
            let info = course.hole(number)
            let par = info?.par
            let fairway: FairwayResult? = (par ?? 4) >= 4 ? line.fairway : .notApplicable
            return HolePerformance(
                hole: number, par: par, yards: info?.osmLineYards, strokes: line.strokes, putts: line.putts,
                firstPuttFeet: line.firstPuttFeet, fairway: fairway,
                greenInRegulation: par.map { line.strokes - line.putts <= $0 - 2 }
            )
        }
        let date = Date(timeIntervalSince1970: 1_797_000_000 - Double(daysAgo) * 86_400)
        return RoundPerformance(id: id, course: course, date: date, holes: holes, isSample: true)
    }

    public static let rounds: [RoundPerformance] = [
        round(id: "sample-sg-downriver", course: .downriver, daysAgo: 3, lines: downriver),
        round(id: "sample-sg-indian-canyon", course: .indianCanyon, daysAgo: 9, lines: indianCanyon),
        round(id: "sample-sg-qualchan", course: .creekAtQualchan, daysAgo: 16, lines: qualchan),
    ]
}
