import XCTest
@testable import SpokaneGolfCore

final class BlendedRecommendationTests: XCTestCase {
    private func shots(_ club: Club, _ yards: [Int]) -> [ShotDraft] {
        yards.map { ShotDraft(hole: 1, club: $0 == 0 ? nil : club, shotLengthYards: $0) }
    }

    private let bag = [
        ClubEntry(club: .driver, carryYards: 240, isEstimate: false),
        ClubEntry(club: .iron7, carryYards: 150, isEstimate: true),
        ClubEntry(club: .pitchingWedge, carryYards: 115, isEstimate: true),
        ClubEntry(club: .sandWedge, carryYards: 90, isEstimate: false),
    ]

    func testClubWithFewShotsStillCompetesOnItsBagCarry() throws {
        let journal = shots(.driver, Array(repeating: 240, count: 6)) + shots(.iron7, Array(repeating: 155, count: 5))
            + shots(.pitchingWedge, [120, 118])
        let t = ClubTendencies(shots: journal, bag: bag)

        let wedge = try XCTUnwrap(t.recommendation(for: 115, competitionMode: false))
        XCTAssertEqual(wedge.club, .pitchingWedge, "two pitching wedge shots must not hide the 115 yd bag carry")
        XCTAssertEqual(wedge.expectedYards, 115)
        XCTAssertTrue(wedge.usesBagFallback)
        XCTAssertEqual(wedge.basis, .estimatedForHandicap)

        let seven = try XCTUnwrap(t.recommendation(for: 155, competitionMode: false))
        XCTAssertEqual(seven.club, .iron7)
        XCTAssertEqual(seven.expectedYards, 155)
        XCTAssertFalse(seven.usesBagFallback)
        XCTAssertEqual(seven.basis, .loggedShots)
        XCTAssertEqual(seven.basis.label, "from your logged shots")
    }

    func testLoggedAverageReplacesTheBagCarryForThatClubOnly() throws {
        // The 7 iron logs 165 on average, longer than its 150 bag carry.
        let journal = shots(.iron7, Array(repeating: 165, count: 5))
        let t = ClubTendencies(shots: journal, bag: bag)
        let rec = try XCTUnwrap(t.recommendation(for: 160, competitionMode: false))
        XCTAssertEqual(rec.club, .iron7)
        XCTAssertEqual(rec.expectedYards, 165)

        let short = try XCTUnwrap(t.recommendation(for: 150, competitionMode: false))
        XCTAssertEqual(short.club, .iron7, "shortest club that reaches 150 is the 7 iron at 165, not the wedge at 115")
    }

    func testEnteredCarryBasisIsKeptInTheBlend() throws {
        let journal = shots(.iron7, Array(repeating: 155, count: 5))
        let t = ClubTendencies(shots: journal, bag: bag)
        let sand = try XCTUnwrap(t.recommendation(for: 90, competitionMode: false))
        XCTAssertEqual(sand.club, .sandWedge)
        XCTAssertTrue(sand.usesBagFallback)
        XCTAssertEqual(sand.basis, .enteredCarry)
    }

    func testLoggedClubMissingFromTheBagStillCounts() throws {
        let journal = shots(.iron5, Array(repeating: 180, count: 5))
        let t = ClubTendencies(shots: journal, bag: bag)
        let rec = try XCTUnwrap(t.recommendation(for: 178, competitionMode: false))
        XCTAssertEqual(rec.club, .iron5)
        XCTAssertEqual(rec.basis, .loggedShots)
    }

    func testBlendIsHiddenInCompetitionMode() {
        let journal = shots(.iron7, Array(repeating: 155, count: 5))
        XCTAssertNil(ClubTendencies(shots: journal, bag: bag).recommendation(for: 115, competitionMode: true))
    }

    func testDefaultBagBlendUsesEstimatesForUnloggedClubs() throws {
        var profile = GolferProfile()
        profile.rebuildBag(driverYards: 240, sevenIronYards: 155, driverEntered: true, sevenIronEntered: true)
        let journal = shots(.driver, Array(repeating: 240, count: 6)) + shots(.iron7, Array(repeating: 155, count: 5))
        let t = ClubTendencies(shots: journal, bag: profile.bag)
        let pw = try XCTUnwrap(profile.bag.first { $0.club == .pitchingWedge }?.carryYards)
        let rec = try XCTUnwrap(t.recommendation(for: pw, competitionMode: false))
        XCTAssertEqual(rec.club, .pitchingWedge)
        XCTAssertEqual(rec.basis, .estimatedForHandicap)
    }
}
