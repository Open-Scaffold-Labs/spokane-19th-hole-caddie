import XCTest
@testable import SpokaneGolfCore

final class TwoAnchorBagTests: XCTestCase {
    private func carries(_ bag: [ClubEntry]) -> [Int] { bag.compactMap(\.carryYards) }

    private func assertStepsDown(_ bag: [ClubEntry], _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let values = carries(bag)
        for pair in zip(values, values.dropFirst()) {
            XCTAssertGreaterThanOrEqual(pair.0 - pair.1, 3, "\(message): \(values)", file: file, line: line)
        }
        for yards in values { XCTAssertTrue(ClubEntry.carryRange.contains(yards), "\(message): \(yards)", file: file, line: line) }
    }

    func testNoSevenIronAnchorMatchesTheDriverOnlyBag() {
        for range in HandicapRange.allCases {
            for driver in [100, 150, 190, 235, 240, 265, 320, 350] {
                let old = DefaultBagBuilder.bag(for: range, driverYards: driver, driverEntered: true)
                let new = DefaultBagBuilder.bag(for: range, driverYards: driver, sevenIronYards: nil, driverEntered: true)
                XCTAssertEqual(old, new, "\(range) \(driver)")
            }
        }
    }

    func testTwoAnchorSuggestionMatchesDriverOnlyWhenSevenIronIsTypical() {
        for club in Club.allCases {
            XCTAssertEqual(
                DefaultBagBuilder.suggestedCarry(for: club, driverYards: 240, sevenIronYards: nil),
                DefaultBagBuilder.suggestedCarry(for: club, driverYards: 240)
            )
        }
        XCTAssertNil(DefaultBagBuilder.suggestedCarry(for: .putter, driverYards: 240, sevenIronYards: 150))
    }

    func testIronsFollowTheSevenIronAndWoodsFollowTheDriver() throws {
        let bag = DefaultBagBuilder.bag(for: .elevenToFifteen, driverYards: 240, sevenIronYards: 160, driverEntered: true, sevenIronEntered: true)
        func carry(_ club: Club) throws -> Int { try XCTUnwrap(bag.first { $0.club == club }?.carryYards) }
        XCTAssertEqual(try carry(.driver), 240)
        XCTAssertEqual(try carry(.wood3), 216, "woods scale off the driver")
        XCTAssertEqual(try carry(.iron7), 160)
        XCTAssertEqual(try carry(.iron6), Int((160 * 1.065).rounded()))
        XCTAssertEqual(try carry(.pitchingWedge), Int((160 * 0.78).rounded()))
        XCTAssertEqual(try carry(.lobWedge), Int((160 * 0.53).rounded()))
        // Hybrid: midpoint of driver-scaled (240 * 0.79) and 7 iron-scaled (160 * 0.79 / 0.625).
        let fromDriver = 240 * 0.79
        let fromSeven = 160 * 0.79 / 0.625
        let expectedHybrid = Int(((fromDriver + fromSeven) / 2).rounded())
        XCTAssertEqual(try carry(.hybrid4), expectedHybrid)
    }

    func testAnchorsAreMarkedAsEnteredOnlyWhenTheGolferSuppliedThem() {
        let bag = DefaultBagBuilder.bag(for: .zeroToFive, driverYards: 260, sevenIronYards: 170, driverEntered: false, sevenIronEntered: true)
        for entry in bag where entry.carryYards != nil {
            XCTAssertEqual(entry.isEstimate, entry.club != .iron7, "\(entry.club)")
        }
        let both = DefaultBagBuilder.bag(for: .zeroToFive, driverYards: 260, sevenIronYards: 170, driverEntered: true, sevenIronEntered: true)
        XCTAssertEqual(both.filter { !$0.isEstimate && !$0.club.isPutter }.map(\.club), [.driver, .iron7])
    }

    func testEveryAnchorPairBuildsAStrictlyDescendingBag() {
        for range in HandicapRange.allCases {
            for driver in stride(from: 100, through: 350, by: 10) {
                for seven in stride(from: 60, through: 220, by: 5) {
                    let bag = DefaultBagBuilder.bag(for: range, driverYards: driver, sevenIronYards: seven)
                    XCTAssertTrue((13...14).contains(bag.count))
                    XCTAssertEqual(bag.first?.carryYards, driver, "the driver anchor is kept")
                    assertStepsDown(bag, "\(range) driver \(driver) 7 iron \(seven)")
                }
            }
        }
    }

    func testOutOfRangeAnchorsAreClamped() {
        let bag = DefaultBagBuilder.bag(for: .justGettingStarted, driverYards: 10, sevenIronYards: 5)
        assertStepsDown(bag, "tiny anchors")
        let big = DefaultBagBuilder.bag(for: .zeroToFive, driverYards: 900, sevenIronYards: 900)
        XCTAssertEqual(big.first?.carryYards, DefaultBagBuilder.driverRange.upperBound)
        assertStepsDown(big, "huge anchors")
    }

    func testAReasonableSevenIronIsKeptExactly() throws {
        let bag = DefaultBagBuilder.bag(for: .elevenToFifteen, driverYards: 230, sevenIronYards: 145, sevenIronEntered: true)
        XCTAssertEqual(try XCTUnwrap(bag.first { $0.club == .iron7 }).carryYards, 145)
    }

    func testProfileKeepsTheSevenIronAnchorAcrossDriverAndHandicapChanges() throws {
        var profile = GolferProfile()
        XCTAssertFalse(profile.sevenIronCarryIsEntered)
        profile.rebuildBag(driverYards: 240, sevenIronYards: 160, driverEntered: true, sevenIronEntered: true)
        XCTAssertEqual(profile.sevenIronYards, 160)
        XCTAssertTrue(profile.sevenIronCarryIsEntered)
        XCTAssertTrue(profile.driverCarryIsEntered)
        XCTAssertEqual(profile.carrySource(for: .iron7), .enteredByGolfer)
        XCTAssertEqual(profile.carrySource(for: .iron8), .estimatedForHandicap)

        profile.rebuildBag(driverYards: 250)
        XCTAssertEqual(profile.driverYards, 250)
        XCTAssertEqual(profile.sevenIronYards, 160, "an entered 7 iron survives a driver change")
        XCTAssertTrue(profile.sevenIronCarryIsEntered)

        profile.handicapRange = .sixToTen
        profile.rebuildBag(driverYards: profile.driverYards ?? 250, driverEntered: profile.driverCarryIsEntered)
        XCTAssertEqual(profile.sevenIronYards, 160, "an entered 7 iron survives a handicap change")
        XCTAssertTrue(profile.driverCarryIsEntered)
    }

    func testChangingTheSevenIronKeepsTheDriverFlagItHad() {
        var profile = GolferProfile()
        profile.rebuildBag(driverYards: 235, sevenIronYards: 150, driverEntered: profile.driverCarryIsEntered, sevenIronEntered: true)
        XCTAssertFalse(profile.driverCarryIsEntered, "a handicap default driver stays an estimate")
        XCTAssertTrue(profile.sevenIronCarryIsEntered)
        XCTAssertEqual(profile.sevenIronYards, 150)
    }

    func testAnUnenteredSevenIronFollowsTheDriver() {
        var profile = GolferProfile()
        profile.rebuildBag(driverYards: 280)
        XCTAssertEqual(profile.sevenIronYards, DefaultBagBuilder.suggestedSevenIron(driverYards: 280))
        XCTAssertFalse(profile.sevenIronCarryIsEntered)
    }

    func testTypicalSevenIronPerHandicapRange() {
        for range in HandicapRange.allCases {
            XCTAssertEqual(range.typicalSevenIronYards, DefaultBagBuilder.suggestedCarry(for: .iron7, driverYards: range.typicalDriverYards))
        }
        XCTAssertEqual(HandicapRange.elevenToFifteen.typicalSevenIronYards, 147)
    }

    func testSavedProfilesFromBeforeTheSevenIronAnchorStillLoad() throws {
        var profile = GolferProfile(name: "Dale")
        profile.rebuildBag(driverYards: 245)
        let data = try JSONEncoder().encode(profile)
        let decoded = try JSONDecoder().decode(GolferProfile.self, from: data)
        XCTAssertEqual(decoded, profile)
        XCTAssertFalse(decoded.sevenIronCarryIsEntered)
        XCTAssertEqual(decoded.sevenIronYards, DefaultBagBuilder.suggestedSevenIron(driverYards: 245))

        // A bag saved before the estimate flag existed still reads, with the 7 iron treated as an estimate.
        let legacyEntry = try JSONDecoder().decode(ClubEntry.self, from: Data(#"{"club":"iron7","carryYards":150}"#.utf8))
        XCTAssertTrue(legacyEntry.isEstimate)
    }
}
