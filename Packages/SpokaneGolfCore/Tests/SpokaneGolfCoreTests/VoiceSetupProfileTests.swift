import XCTest
@testable import SpokaneGolfCore

final class VoiceSetupProfileTests: XCTestCase {
    private func fullValues() -> VoiceSetupValues {
        VoiceSetupValues(
            name: "Dale", coursePassID: "1234", handicap: VoiceHandicap(tenths: 124, range: .elevenToFifteen),
            homeCourse: .downriver, driverYards: 250, typicalMiss: .right, favoriteGames: [.nassau, .wolf]
        )
    }

    func testApplyFillsTheSameProfileTheManualFlowFills() {
        var profile = GolferProfile()
        fullValues().apply(to: &profile)
        XCTAssertEqual(profile.name, "Dale")
        XCTAssertEqual(profile.coursePassID, "1234")
        XCTAssertEqual(profile.handicapRange, .elevenToFifteen)
        XCTAssertEqual(profile.homeCourse, .downriver)
        XCTAssertEqual(profile.driverYards, 250)
        XCTAssertTrue(profile.driverCarryIsEntered)
        XCTAssertEqual(profile.typicalMiss, .right)
        XCTAssertEqual(profile.favoriteGames.map(\.kind), [.nassau, .wolf])
        XCTAssertEqual(profile.bag.count, DefaultBagBuilder.clubs(for: .elevenToFifteen).count)
    }

    func testPlusHandicapMapsToTheLowestRange() {
        var profile = GolferProfile()
        VoiceSetupValues(handicap: VoiceHandicap(tenths: -20)).apply(to: &profile)
        XCTAssertEqual(profile.handicapRange, .zeroToFive)
    }

    func testSkippedDriverKeepsTheBagAsEstimates() {
        var profile = GolferProfile()
        var values = VoiceSetupValues(handicap: VoiceHandicap(tenths: 300, range: .twentyOnePlus))
        values.skip(.driver)
        values.apply(to: &profile)
        XCTAssertEqual(profile.handicapRange, .twentyOnePlus)
        XCTAssertEqual(profile.driverYards, HandicapRange.twentyOnePlus.typicalDriverYards)
        XCTAssertFalse(profile.driverCarryIsEntered)
    }

    func testUnansweredFieldsLeaveTheProfileAlone() {
        var profile = GolferProfile(name: "Existing", homeCourse: .esmeralda)
        let before = profile
        VoiceSetupValues().apply(to: &profile)
        XCTAssertEqual(profile, before)
    }

    func testSkippingThePassIDClearsIt() {
        var profile = GolferProfile(coursePassID: "OLD123")
        var values = VoiceSetupValues()
        values.skip(.passID)
        values.apply(to: &profile)
        XCTAssertNil(profile.coursePassID)
    }

    func testNoGamesEmptiesTheFavorites() {
        var profile = GolferProfile()
        VoiceSetupValues(favoriteGames: []).apply(to: &profile)
        XCTAssertTrue(profile.favoriteGames.isEmpty)
    }

    func testExistingStakesSurviveForGamesThatStay() {
        var profile = GolferProfile(favoriteGames: [GamePreference(kind: .nassau, stakeCents: 1000)])
        VoiceSetupValues(favoriteGames: [.nassau, .skins]).apply(to: &profile)
        XCTAssertEqual(profile.favoriteGames.first { $0.kind == .nassau }?.stakeCents, 1000)
        XCTAssertEqual(profile.favoriteGames.first { $0.kind == .skins }?.stakeCents, GamePreference.defaultStakeCents(for: .skins))
    }

    func testEveryFieldMapsToAManualStep() {
        XCTAssertEqual(VoiceSetupField.name.manualStep, .nameAndPass)
        XCTAssertEqual(VoiceSetupField.passID.manualStep, .nameAndPass)
        XCTAssertEqual(VoiceSetupField.handicap.manualStep, .handicap)
        XCTAssertEqual(VoiceSetupField.homeCourse.manualStep, .homeCourse)
        XCTAssertEqual(VoiceSetupField.miss.manualStep, .bagAndMiss)
        XCTAssertEqual(VoiceSetupField.games.manualStep, .favoriteGames)
    }
}
