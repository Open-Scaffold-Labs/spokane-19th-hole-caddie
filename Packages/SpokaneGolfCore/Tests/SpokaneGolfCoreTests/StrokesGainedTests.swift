
import Foundation
import Testing
@testable import SpokaneGolfCore

@Suite struct StrokesGainedTests {
    let benchmarks = StrokesGainedBenchmark.allCases

    // MARK: Baselines

    @Test func offGreenBaselinesNeverDecreaseWithDistance() {
        for lie in StrokesGainedLie.allCases where lie != .green {
            for benchmark in benchmarks {
                var previous = -Double.infinity
                var yards = 10.0
                while yards <= 600 {
                    let value = ExpectedStrokes.expected(lie: lie, distance: yards, benchmark: benchmark)
                    #expect(value >= previous - 1e-9, "NONMONO")
                    previous = value
                    yards += 1
                }
            }
        }
    }

    @Test func puttingBaselineNeverDecreasesWithDistance() {
        for benchmark in benchmarks {
            var previous = -Double.infinity
            var feet = 1.0
            while feet <= 90 {
                let value = ExpectedStrokes.expected(lie: .green, distance: feet, benchmark: benchmark)
                #expect(value >= previous - 1e-9)
                #expect(value >= 1)
                previous = value
                feet += 0.5
            }
        }
    }

    @Test func liesAreOrderedByDifficulty() {
        for benchmark in benchmarks {
            var yards = 10.0
            while yards <= 600 {
                let fairway = ExpectedStrokes.expected(lie: .fairway, distance: yards, benchmark: benchmark)
                let rough = ExpectedStrokes.expected(lie: .rough, distance: yards, benchmark: benchmark)
                let sand = ExpectedStrokes.expected(lie: .sand, distance: yards, benchmark: benchmark)
                let recovery = ExpectedStrokes.expected(lie: .recovery, distance: yards, benchmark: benchmark)
                #expect(fairway < rough)
                #expect(rough < sand)
                #expect(sand < recovery)
                let greenFeet = yards * 3
                if greenFeet <= 90 {
                    #expect(ExpectedStrokes.expected(lie: .green, distance: greenFeet, benchmark: benchmark) < fairway)
                }
                yards += 5
            }
        }
    }

    @Test func harderBenchmarksExpectMoreStrokes() {
        let order: [StrokesGainedBenchmark] = [.tourPro, .scratch, .handicap5, .handicap10, .handicap15, .handicap20]
        for lie in StrokesGainedLie.allCases {
            let distances: [Double] = lie == .green ? [3, 8, 20, 40] : [30, 100, 150, 250, 400]
            for distance in distances {
                for index in 1..<order.count {
                    let easier = ExpectedStrokes.expected(lie: lie, distance: distance, benchmark: order[index - 1])
                    let harder = ExpectedStrokes.expected(lie: lie, distance: distance, benchmark: order[index])
                    #expect(easier < harder)
                }
            }
        }
    }

    @Test func interpolationIsLinearBetweenAnchorsAndClampedOutside() {
        let at150 = ExpectedStrokes.expected(lie: .fairway, distance: 150, benchmark: .tourPro)
        #expect(abs(at150 - (2.91 + 2.98) / 2) < 1e-9)
        #expect(ExpectedStrokes.expected(lie: .fairway, distance: 2, benchmark: .tourPro) == 2.18)
        #expect(ExpectedStrokes.expected(lie: .fairway, distance: 900, benchmark: .tourPro) == 4.65)
        #expect(ExpectedStrokes.expected(lie: .green, distance: 5, holed: true, benchmark: .scratch) == 0)
    }

    @Test func benchmarkFollowsHandicapRange() {
        #expect(StrokesGainedBenchmark(handicapRange: .zeroToFive) == .handicap5)
        #expect(StrokesGainedBenchmark(handicapRange: .sixToTen) == .handicap10)
        #expect(StrokesGainedBenchmark(handicapRange: .elevenToFifteen) == .handicap15)
        #expect(StrokesGainedBenchmark(handicapRange: .sixteenToTwenty) == .handicap20)
        #expect(StrokesGainedBenchmark(handicapRange: .twentyOnePlus) == .handicap20)
        #expect(StrokesGainedBenchmark(handicapRange: .justGettingStarted) == .handicap20)
    }

    @Test func journalLiesMapOntoSixLies() {
        #expect(StrokesGainedLie(.tee) == .tee)
        #expect(StrokesGainedLie(.fairway) == .fairway)
        #expect(StrokesGainedLie(.firstCut) == .rough)
        #expect(StrokesGainedLie(.fringe) == .rough)
        #expect(StrokesGainedLie(.bunker) == .sand)
        #expect(StrokesGainedLie(.trees) == .recovery)
        #expect(StrokesGainedLie(.outOfBounds) == .recovery)
        #expect(StrokesGainedLie(.green) == .green)
    }

    // MARK: Shot by shot

    /// Par 4, 400 yd: drive to fairway 150, approach to 20 ft, two putts (20 ft, 2 ft).
    var parFourChain: [StrokesGainedShot] {
        [
            StrokesGainedShot(startLie: .tee, startDistance: 400, endLie: .fairway, endDistance: 150, isTeeShot: true),
            StrokesGainedShot(startLie: .fairway, startDistance: 150, endLie: .green, endDistance: 20),
            StrokesGainedShot(startLie: .green, startDistance: 20, endLie: .green, endDistance: 2),
            StrokesGainedShot(startLie: .green, startDistance: 2, endLie: .green, endDistance: 0, holed: true),
        ]
    }

    @Test func holeSumOfShotStrokesGainedEqualsTeeExpectedMinusStrokes() {
        for benchmark in benchmarks {
            let hole = HolePerformance(hole: 1, par: 4, yards: 400, strokes: 4, shots: parFourChain)
            let sg = StrokesGainedEngine.holeStrokesGained(hole, benchmark: benchmark)!
            #expect(sg.fromShots)
            let expected = ExpectedStrokes.teeShot(holeYards: 400, benchmark: benchmark) - 4
            #expect(abs(sg.total - expected) < 1e-9)
            #expect(abs(sg.offTheTee + sg.approach + sg.aroundTheGreen + sg.putting - sg.total) < 1e-9)
            #expect(sg.aroundTheGreen == 0)
        }
    }

    @Test func penaltiesCountAgainstTheShotAndTheHoleIdentityHolds() {
        // Drive out of bounds: tee shot with a penalty, re-tee, then the hole is played in 6.
        let chain = [
            StrokesGainedShot(startLie: .tee, startDistance: 400, endLie: .tee, endDistance: 400, penaltyStrokes: 1, isTeeShot: true),
            StrokesGainedShot(startLie: .tee, startDistance: 400, endLie: .fairway, endDistance: 160),
            StrokesGainedShot(startLie: .fairway, startDistance: 160, endLie: .rough, endDistance: 18),
            StrokesGainedShot(startLie: .rough, startDistance: 18, endLie: .green, endDistance: 6),
            StrokesGainedShot(startLie: .green, startDistance: 6, endLie: .green, endDistance: 0, holed: true),
        ]
        let hole = HolePerformance(hole: 4, par: 4, yards: 400, strokes: 6, shots: chain)
        let sg = StrokesGainedEngine.holeStrokesGained(hole, benchmark: .handicap10)!
        #expect(sg.fromShots)
        #expect(abs(sg.total - (ExpectedStrokes.teeShot(holeYards: 400, benchmark: .handicap10) - 6)) < 1e-9)
        let first = StrokesGainedEngine.strokesGained(for: chain[0], benchmark: .handicap10)
        #expect(abs(first - (-2)) < 1e-9) // same spot, plus the stroke and the penalty
    }

    @Test func allFourCategoriesAreAssigned() {
        #expect(StrokesGainedEngine.category(for: parFourChain[0], par: 4) == .offTheTee)
        #expect(StrokesGainedEngine.category(for: parFourChain[1], par: 4) == .approach)
        #expect(StrokesGainedEngine.category(for: parFourChain[2], par: 4) == .putting)
        let parThreeTee = StrokesGainedShot(startLie: .tee, startDistance: 170, endLie: .green, endDistance: 20, isTeeShot: true)
        #expect(StrokesGainedEngine.category(for: parThreeTee, par: 3) == .approach)
        let chip = StrokesGainedShot(startLie: .rough, startDistance: 30, endLie: .green, endDistance: 5)
        #expect(StrokesGainedEngine.category(for: chip, par: 4) == .aroundTheGreen)
        let pitch = StrokesGainedShot(startLie: .fairway, startDistance: 31, endLie: .green, endDistance: 5)
        #expect(StrokesGainedEngine.category(for: pitch, par: 5) == .approach)
        let parFiveTee = StrokesGainedShot(startLie: .tee, startDistance: 520, endLie: .fairway, endDistance: 260, isTeeShot: true)
        #expect(StrokesGainedEngine.category(for: parFiveTee, par: 5) == .offTheTee)
    }

    @Test func incompleteShotLogsFallBackToQuickHoleStats() {
        let partial = Array(parFourChain.prefix(2))
        let hole = HolePerformance(hole: 1, par: 4, yards: 400, strokes: 4, putts: 2, firstPuttFeet: 20, shots: partial)
        let sg = StrokesGainedEngine.holeStrokesGained(hole, benchmark: .scratch)!
        #expect(!sg.fromShots)
        #expect(abs(sg.total - (ExpectedStrokes.teeShot(holeYards: 400, benchmark: .scratch) - 4)) < 1e-9)
    }

    // MARK: Quick hole stats

    @Test func quickHoleStatsKeepTheCategoriesAddingUpToTheTotal() {
        let holes = [
            HolePerformance(hole: 1, par: 4, yards: 380, strokes: 5, putts: 2, firstPuttFeet: 25, fairway: .left),
            HolePerformance(hole: 2, par: 3, yards: 165, strokes: 4, putts: 2, firstPuttFeet: 8),
            HolePerformance(hole: 3, par: 5, yards: 500, strokes: 5, putts: 1, firstPuttFeet: 4, fairway: .hit),
            HolePerformance(hole: 4, par: 4, yards: 330, strokes: 3, putts: 0, fairway: .hit),
            HolePerformance(hole: 5, par: 4, yards: 350, strokes: 6),
        ]
        for benchmark in benchmarks {
            for hole in holes {
                let sg = StrokesGainedEngine.holeStrokesGained(hole, benchmark: benchmark)!
                #expect(abs(sg.offTheTee + sg.approach + sg.aroundTheGreen + sg.putting - sg.total) < 1e-9)
                #expect(abs(sg.total - (ExpectedStrokes.teeShot(holeYards: Double(hole.yards!), benchmark: benchmark) - Double(hole.strokes!))) < 1e-9)
                if hole.par == 3 { #expect(sg.offTheTee == 0) }
            }
        }
    }

    @Test func puttingFromQuickStatsIsExactWhenPuttsAndFirstPuttAreKnown() {
        let hole = HolePerformance(hole: 1, par: 4, yards: 380, strokes: 5, putts: 3, firstPuttFeet: 35)
        let sg = StrokesGainedEngine.holeStrokesGained(hole, benchmark: .handicap15)!
        let expected = ExpectedStrokes.expected(lie: .green, distance: 35, benchmark: .handicap15) - 3
        #expect(abs(sg.putting - expected) < 1e-9)
    }

    @Test func holesWithoutScoreOrParAreNotCounted() {
        #expect(StrokesGainedEngine.holeStrokesGained(HolePerformance(hole: 1, par: 4, yards: 380, strokes: nil), benchmark: .scratch) == nil)
        #expect(StrokesGainedEngine.holeStrokesGained(HolePerformance(hole: 1, par: nil, yards: nil, strokes: 5), benchmark: .scratch) == nil)
    }

    // MARK: Putting buckets and rates

    @Test func puttBucketsSplitAtFiveTenAndTwentyFeet() {
        #expect(PuttDistanceBucket(feet: 0) == .under5)
        #expect(PuttDistanceBucket(feet: 4) == .under5)
        #expect(PuttDistanceBucket(feet: 5) == .fiveToTen)
        #expect(PuttDistanceBucket(feet: 9) == .fiveToTen)
        #expect(PuttDistanceBucket(feet: 10) == .tenToTwenty)
        #expect(PuttDistanceBucket(feet: 19) == .tenToTwenty)
        #expect(PuttDistanceBucket(feet: 20) == .twentyPlus)
        #expect(PuttDistanceBucket(feet: 60) == .twentyPlus)
    }

    @Test func summaryComputesPuttingFairwayGIRAndScramblingRates() {
        let holes = [
            HolePerformance(hole: 1, par: 4, yards: 380, strokes: 3, putts: 1, firstPuttFeet: 4, fairway: .hit),
            HolePerformance(hole: 2, par: 4, yards: 400, strokes: 5, putts: 3, firstPuttFeet: 40, fairway: .right),
            HolePerformance(hole: 3, par: 4, yards: 350, strokes: 4, putts: 1, firstPuttFeet: 3, fairway: .hit),
            HolePerformance(hole: 4, par: 3, yards: 170, strokes: 4, putts: 2, firstPuttFeet: 12),
            HolePerformance(hole: 5, par: 5, yards: 500, strokes: 5, putts: 2, firstPuttFeet: 15, fairway: .hit),
        ]
        let round = RoundPerformance(id: "r", course: .downriver, date: Date(), holes: holes)
        let s = StrokesGainedEngine.summary(rounds: [round], benchmark: .handicap10)
        #expect(s.holesCounted == 5)
        #expect(s.roundsCounted == 1)
        #expect(abs(s.roundEquivalents - 5.0 / 18) < 1e-9)
        #expect(abs(s.puttsPerRound! - 9.0 * 18 / 5) < 1e-9)
        #expect(abs(s.puttsPerGIR! - 2.0) < 1e-9)
        #expect(abs(s.onePuttRate! - 0.4) < 1e-9)
        #expect(abs(s.threePuttRate! - 0.2) < 1e-9)
        #expect(abs(s.girRate! - 0.6) < 1e-9)
        #expect(abs(s.scramblingRate! - 0.5) < 1e-9)
        #expect(abs(s.fairwaysHitRate! - 0.75) < 1e-9)
        let buckets = Dictionary(uniqueKeysWithValues: s.puttBuckets.map { ($0.bucket, $0) })
        #expect(buckets[.under5]?.attempts == 2 && buckets[.under5]?.made == 2)
        #expect(buckets[.fiveToTen]?.attempts == 0 && buckets[.fiveToTen]?.makeRate == nil)
        #expect(buckets[.tenToTwenty]?.attempts == 2 && buckets[.tenToTwenty]?.made == 0)
        #expect(buckets[.twentyPlus]?.attempts == 1 && buckets[.twentyPlus]?.made == 0)
        #expect(abs(s.sgOffTheTee + s.sgApproach + s.sgAroundTheGreen + s.sgPutting - s.sgTotal) < 1e-9)
        #expect(abs(s.sgTotalPerRound - s.sgTotal / (5.0 / 18)) < 1e-9)
        #expect(s.biggestOpportunity != nil)
        #expect(s.biggestOpportunityCategory != nil)
    }

    @Test func emptySummaryHasNoData() {
        let s = StrokesGainedEngine.summary(rounds: [], benchmark: .scratch)
        #expect(!s.hasData)
        #expect(s.biggestOpportunity == nil)
        #expect(s.puttsPerRound == nil)
    }

    @Test func signedFormatting() {
        #expect(StrokesGainedEngine.formatSigned(0.84) == "+0.8")
        #expect(StrokesGainedEngine.formatSigned(-1.16) == "−1.2")
        #expect(StrokesGainedEngine.formatSigned(-0.02) == "0.0")
        #expect(StrokesGainedEngine.formatPercent(0.456) == "46%")
        #expect(StrokesGainedEngine.formatPercent(nil) == "—")
    }

    // MARK: Samples

    @Test func sampleRoundsAreThreeFullSpokaneRoundsWithPuttingData() {
        let rounds = SampleStrokesGainedRounds.rounds
        #expect(rounds.count == 3)
        #expect(rounds.map(\.course) == [.downriver, .indianCanyon, .creekAtQualchan])
        for round in rounds {
            #expect(round.isSample)
            #expect(round.holes.count == 18)
            #expect(round.holes.allSatisfy { $0.strokes != nil && $0.putts != nil && $0.firstPuttFeet != nil && $0.par != nil })
        }
        let s = StrokesGainedEngine.summary(rounds: rounds, benchmark: .handicap15)
        #expect(s.holesCounted == 54)
        #expect(s.roundsCounted == 3)
        #expect(s.puttBuckets.contains { $0.attempts > 0 })
        #expect(s.fairwaysHitRate != nil && s.girRate != nil)
        #expect(SampleStrokesGainedRounds.rounds == rounds) // deterministic
    }

    // MARK: Journal and backward-compatible decoding

    @Test func oldHoleDraftJSONWithoutNewFieldsStillDecodes() throws {
        let json = "{\"hole\":3,\"strokes\":5,\"putts\":2,\"greenInRegulation\":\"inferredNo\",\"penaltyStrokes\":0}"
        let draft = try JSONDecoder().decode(HoleDraft.self, from: Data(json.utf8))
        #expect(draft.hole == 3)
        #expect(draft.putts == 2)
        #expect(draft.firstPuttFeet == nil)
        #expect(draft.fairwayResult == nil)
    }

    @Test func newHoleStatsRoundTripThroughJSON() throws {
        var journal = ShotJournal()
        journal.appendHoleResult(HoleDraft(hole: 2, strokes: 5, putts: 2, firstPuttFeet: 18, fairwayResult: .left), roundID: "r")
        let decoded = try ShotJournal.decode(journal.encoded())
        let draft = decoded.holeResults(roundID: "r").first!
        #expect(draft.firstPuttFeet == 18)
        #expect(draft.fairwayResult == .left)
    }

    @Test func builderReadsNewestStatedValueAndHonoursUndo() {
        var journal = ShotJournal()
        let t = Date()
        journal.appendHoleResult(HoleDraft(hole: 1, strokes: 5), roundID: "r", at: t)
        journal.appendHoleResult(HoleDraft(hole: 1, strokes: 5, putts: 2), roundID: "r", at: t)
        journal.appendHoleResult(HoleDraft(hole: 1, strokes: 5, firstPuttFeet: 22, fairwayResult: .right), roundID: "r", at: t)
        journal.appendHoleResult(HoleDraft(hole: 1, strokes: 6), roundID: "r", at: t) // score change keeps the stats
        var round = RoundPerformanceBuilder.performance(id: "r", course: .downriver, date: t, journal: journal, roundID: "r")
        var hole = round.holes.first { $0.hole == 1 }!
        #expect(hole.strokes == 6)
        #expect(hole.putts == 2)
        #expect(hole.firstPuttFeet == 22)
        #expect(hole.fairway == .right)
        #expect(hole.par == 5)

        journal.undoLast(roundID: "r", at: t)
        journal.undoLast(roundID: "r", at: t)
        round = RoundPerformanceBuilder.performance(id: "r", course: .downriver, date: t, journal: journal, roundID: "r")
        hole = round.holes.first { $0.hole == 1 }!
        #expect(hole.strokes == 5)
        #expect(hole.firstPuttFeet == nil)
        #expect(hole.fairway == nil)
    }

    @Test func builderReconstructsAShotChainFromLoggedShots() {
        var journal = ShotJournal()
        let t = Date()
        journal.appendShot(ShotDraft(hole: 3, club: .driver, shotLengthYards: 240, resultLie: .fairway), roundID: "r", at: t)
        journal.appendShot(ShotDraft(hole: 3, club: .iron8, yardsToPinBefore: 140, resultLie: .green, leaveFeet: 20), roundID: "r", at: t)
        journal.appendShot(ShotDraft(hole: 3, club: .putter, resultLie: .green, puttLengthFeet: 20, leaveFeet: 2), roundID: "r", at: t)
        journal.appendShot(ShotDraft(hole: 3, club: .putter, puttLengthFeet: 2), roundID: "r", at: t)
        journal.appendHoleResult(HoleDraft(hole: 3, strokes: 4), roundID: "r", at: t)
        let round = RoundPerformanceBuilder.performance(id: "r", course: .downriver, date: t, journal: journal, roundID: "r")
        let hole = round.holes.first { $0.hole == 3 }!
        #expect(hole.par == 4)
        #expect(hole.shots.count == 4)
        #expect(hole.shots.first?.startLie == .tee)
        #expect(hole.shots.first?.startDistance == Double(hole.yards!))
        #expect(hole.shots[2].startLie == .green)
        #expect(hole.shots.last?.holed == true)
        let sg = StrokesGainedEngine.holeStrokesGained(hole, benchmark: .handicap10)!
        #expect(sg.fromShots)
        #expect(abs(sg.total - (ExpectedStrokes.teeShot(holeYards: Double(hole.yards!), benchmark: .handicap10) - 4)) < 1e-9)
    }
}
