import XCTest
@testable import SpokaneGolfCore

final class BagEstimateTests: XCTestCase {
    func testDefaultBagIsAllEstimates() {
        let profile = GolferProfile()
        XCTAssertTrue(profile.bag.filter { $0.carryYards != nil }.allSatisfy(\.isEstimate))
        XCTAssertFalse(profile.bag.contains { $0.club.isPutter && $0.isEstimate })
        XCTAssertFalse(profile.driverCarryIsEntered)
        XCTAssertEqual(profile.carrySource(for: .iron7), .estimatedForHandicap)
        XCTAssertEqual(CarrySource.estimatedForHandicap.estimateLabel, "Estimated for your handicap")
        XCTAssertNil(CarrySource.enteredByGolfer.estimateLabel)
        XCTAssertNil(profile.carrySource(for: .putter))
    }

    func testGolferEnteredDriverIsTheirOwnNumberAndTheRestStayEstimates() {
        var profile = GolferProfile()
        profile.rebuildBag(driverYards: 250)
        XCTAssertTrue(profile.driverCarryIsEntered)
        XCTAssertEqual(profile.carrySource(for: .driver), .enteredByGolfer)
        XCTAssertEqual(profile.carrySource(for: .iron7), .estimatedForHandicap)
    }

    func testChangingHandicapKeepsTheDriverFlagItHad() {
        var profile = GolferProfile()
        profile.handicapRange = .sixToTen
        profile.rebuildBag(driverYards: profile.driverYards ?? 240, driverEntered: profile.driverCarryIsEntered)
        XCTAssertFalse(profile.driverCarryIsEntered, "a handicap default stays an estimate")
        profile.rebuildBag(driverYards: 255)
        profile.handicapRange = .elevenToFifteen
        profile.rebuildBag(driverYards: profile.driverYards ?? 240, driverEntered: profile.driverCarryIsEntered)
        XCTAssertTrue(profile.driverCarryIsEntered, "the golfer's own driver number survives")
        XCTAssertEqual(profile.driverYards, 255)
    }

    func testEditingACarryMakesItTheGolfersOwnNumber() {
        var profile = GolferProfile()
        profile.setCarry(158, for: .iron7)
        XCTAssertEqual(profile.carrySource(for: .iron7), .enteredByGolfer)
        XCTAssertEqual(profile.carrySource(for: .iron6), .estimatedForHandicap)
    }

    func testAddedClubStartsAsAnEstimate() {
        var profile = GolferProfile()
        profile.toggleClub(.wood5)
        XCTAssertEqual(profile.carrySource(for: .wood5), .estimatedForHandicap)
    }

    func testSavedBagsWithoutTheFlagReadAsEstimates() throws {
        let json = Data(#"{"club":"iron7","carryYards":150}"#.utf8)
        let entry = try JSONDecoder().decode(ClubEntry.self, from: json)
        XCTAssertTrue(entry.isEstimate)
        let round = try JSONDecoder().decode(ClubEntry.self, from: JSONEncoder().encode(ClubEntry(club: .iron7, carryYards: 150, isEstimate: false)))
        XCTAssertFalse(round.isEstimate)
    }

    func testSuggestionSaysWhereTheNumberCameFrom() throws {
        var profile = GolferProfile()
        let estimated = ClubTendencies(shots: [], bag: profile.bag)
        let rec = try XCTUnwrap(estimated.recommendation(for: 150, competitionMode: false))
        XCTAssertEqual(rec.basis, .estimatedForHandicap)
        XCTAssertEqual(rec.basis.label, "Estimated for your handicap")

        for club in profile.clubs where !club.isPutter {
            if let carry = profile.bag.first(where: { $0.club == club })?.carryYards { profile.setCarry(carry, for: club) }
        }
        let entered = try XCTUnwrap(ClubTendencies(shots: [], bag: profile.bag).recommendation(for: 150, competitionMode: false))
        XCTAssertEqual(entered.basis, .enteredCarry)
        XCTAssertEqual(entered.basis.label, "from your own numbers")

        let shots = (0..<5).map { _ in ShotDraft(hole: 1, club: .iron7, shotLengthYards: 150) }
        let logged = try XCTUnwrap(ClubTendencies(shots: shots, bag: profile.bag).recommendation(for: 150, competitionMode: false))
        XCTAssertEqual(logged.basis, .loggedShots)
        XCTAssertFalse(logged.usesBagFallback)
    }
}
