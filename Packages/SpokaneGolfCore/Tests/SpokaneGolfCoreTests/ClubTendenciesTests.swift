import XCTest
@testable import SpokaneGolfCore

final class ClubTendenciesTests: XCTestCase {
    private func sevenIronShots(_ yards: [Int], miss: MissDirection? = nil) -> [ShotDraft] {
        yards.map { ShotDraft(hole: 1, club: .iron7, shotLengthYards: $0, miss: miss) }
    }

    func testAverageDistanceAndSampleCount() throws {
        let t = ClubTendencies(shots: sevenIronShots([150, 154, 148, 152, 156]))
        let stat = try XCTUnwrap(t.stat(for: .iron7))
        XCTAssertEqual(stat.averageYards, 152)
        XCTAssertEqual(stat.shotCount, 5)
        XCTAssertTrue(t.hasEnoughSamples(for: .iron7))
    }

    func testFallsBackToYardsToPinWhenNoShotLength() throws {
        let shots = [ShotDraft(hole: 1, club: .iron8, yardsToPinBefore: 140), ShotDraft(hole: 2, club: .iron8, yardsToPinBefore: 150)]
        XCTAssertEqual(try XCTUnwrap(ClubTendencies(shots: shots).stat(for: .iron8)).averageYards, 145)
    }

    func testTopMissAndShare() throws {
        var shots = sevenIronShots([150, 150, 150], miss: .right) + sevenIronShots([150], miss: .left)
        shots.append(ShotDraft(hole: 1, club: .iron7, shotLengthYards: 150))
        let stat = try XCTUnwrap(ClubTendencies(shots: shots).stat(for: .iron7))
        XCTAssertEqual(stat.topMiss, .right)
        XCTAssertEqual(stat.topMissShare, 0.6, accuracy: 0.001)
    }

    func testPuttsAndClublessShotsAreIgnored() {
        let shots = [ShotDraft(hole: 1, club: .putter, puttLengthFeet: 10), ShotDraft(hole: 1, resultLie: .hazard, penaltyStrokes: 1)]
        XCTAssertTrue(ClubTendencies(shots: shots).stats.isEmpty)
    }

    func testRecommendClubIsNilInCompetitionMode() {
        let t = ClubTendencies(shots: sevenIronShots([150, 150, 150, 150, 150]), bag: DefaultBagBuilder.bag(for: .elevenToFifteen, driverYards: 240))
        XCTAssertEqual(t.recommendClub(for: 150, competitionMode: false), .iron7)
        XCTAssertNil(t.recommendClub(for: 150, competitionMode: true))
        XCTAssertNil(t.recommendation(for: 150, competitionMode: true))
        XCTAssertTrue(t.summaryLines(competitionMode: true).isEmpty)
        XCTAssertFalse(t.summaryLines(competitionMode: false).isEmpty)
    }

    func testNeedsFiveSamplesBeforeUsingLoggedAverage() throws {
        let few = ClubTendencies(shots: sevenIronShots([150, 150, 150, 150]), bag: [ClubEntry(club: .iron6, carryYards: 160)])
        let rec = try XCTUnwrap(few.recommendation(for: 155, competitionMode: false))
        XCTAssertEqual(rec.club, .iron6)
        XCTAssertTrue(rec.usesBagFallback, "four samples is not enough to trust the log")
    }

    func testPicksShortestClubThatReaches() {
        let bag = [ClubEntry(club: .iron8, carryYards: 140), ClubEntry(club: .iron7, carryYards: 150), ClubEntry(club: .iron6, carryYards: 160)]
        let t = ClubTendencies(shots: [], bag: bag)
        XCTAssertEqual(t.recommendClub(for: 145, competitionMode: false), .iron7)
        XCTAssertEqual(t.recommendClub(for: 150, competitionMode: false), .iron7)
        XCTAssertEqual(t.recommendClub(for: 151, competitionMode: false), .iron6)
        XCTAssertEqual(t.recommendClub(for: 300, competitionMode: false), .iron6, "nothing reaches: the longest club")
        XCTAssertNil(t.recommendClub(for: 0, competitionMode: false))
        XCTAssertNil(ClubTendencies().recommendClub(for: 150, competitionMode: false))
    }

    func testSummaryLineMentionsMissOnlyWhenItRepeats() {
        let t = ClubTendencies(shots: sevenIronShots([150, 150, 150], miss: .right))
        let line = t.summaryLines(competitionMode: false).first ?? ""
        XCTAssertTrue(line.contains("avg 150 yd"), line)
        XCTAssertTrue(line.contains("misses right 100%"), line)
        let clean = ClubTendencies(shots: sevenIronShots([150])).summaryLines(competitionMode: false).first ?? ""
        XCTAssertFalse(clean.contains("misses"))
    }
}
