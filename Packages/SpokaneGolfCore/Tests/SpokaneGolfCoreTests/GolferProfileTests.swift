import XCTest
@testable import SpokaneGolfCore

final class GolferProfileTests: XCTestCase {
    func testHandicapRangeLabelsAndMapping() {
        XCTAssertEqual(HandicapRange.allCases.map(\.displayName), ["0–5", "6–10", "11–15", "16–20", "21+", "Just getting started"])
        XCTAssertEqual(HandicapRange(handicap: 0), .zeroToFive)
        XCTAssertEqual(HandicapRange(handicap: 5), .zeroToFive)
        XCTAssertEqual(HandicapRange(handicap: 6), .sixToTen)
        XCTAssertEqual(HandicapRange(handicap: 10), .sixToTen)
        XCTAssertEqual(HandicapRange(handicap: 14), .elevenToFifteen)
        XCTAssertEqual(HandicapRange(handicap: 20), .sixteenToTwenty)
        XCTAssertEqual(HandicapRange(handicap: 30), .twentyOnePlus)
        XCTAssertEqual(HandicapRange(handicap: -2), .zeroToFive)
    }

    func testDefaultBagIsThirteenOrFourteenClubsForEveryRange() {
        for range in HandicapRange.allCases {
            for driver in [150, 200, 240, 280, 320] {
                let bag = DefaultBagBuilder.bag(for: range, driverYards: driver)
                XCTAssertTrue((13...14).contains(bag.count), "\(range) \(driver): \(bag.count) clubs")
                XCTAssertEqual(bag.first?.club, .driver)
                XCTAssertEqual(bag.last?.club, .putter)
                XCTAssertNil(bag.last?.carryYards)
                XCTAssertEqual(Set(bag.map(\.club)).count, bag.count, "no duplicate clubs")
            }
        }
    }

    func testDefaultBagCarriesStepDownAndStayInRange() {
        for range in HandicapRange.allCases {
            let bag = DefaultBagBuilder.bag(for: range, driverYards: 240)
            let carries = bag.compactMap(\.carryYards)
            XCTAssertEqual(carries, carries.sorted(by: >), "\(range) carries must not increase down the bag")
            for pair in zip(carries, carries.dropFirst()) { XCTAssertGreaterThanOrEqual(pair.0 - pair.1, 3, "\(range) gap too small") }
            XCTAssertEqual(bag.first?.carryYards, 240)
            for yards in carries { XCTAssertTrue(ClubEntry.carryRange.contains(yards)) }
        }
    }

    func testDefaultBagIsRealisticAtTwoForty() throws {
        let bag = DefaultBagBuilder.bag(for: .elevenToFifteen, driverYards: 240)
        func carry(_ club: Club) -> Int? { bag.first { $0.club == club }?.carryYards }
        XCTAssertEqual(carry(.wood3), 216)
        XCTAssertEqual(carry(.iron7), 150)
        XCTAssertEqual(carry(.pitchingWedge), 118)
        XCTAssertEqual(carry(.lobWedge), 79)
        XCTAssertNil(carry(.iron4), "mid handicap bags carry no 4 iron")
        XCTAssertNotNil(DefaultBagBuilder.bag(for: .zeroToFive, driverYards: 240).first { $0.club == .iron4 })
    }

    func testVeryShortDriverStillBuildsAValidBag() {
        let bag = DefaultBagBuilder.bag(for: .justGettingStarted, driverYards: 10)
        XCTAssertTrue((13...14).contains(bag.count))
        XCTAssertTrue(bag.compactMap(\.carryYards).allSatisfy { $0 >= ClubEntry.carryRange.lowerBound })
    }

    func testProfileDefaultsAndTrimming() {
        let profile = GolferProfile(name: "  Dale Raaen  ", coursePassID: "  ")
        XCTAssertEqual(profile.name, "Dale Raaen")
        XCTAssertNil(profile.coursePassID)
        XCTAssertEqual(profile.displayFirstName, "Dale")
        XCTAssertEqual(GolferProfile(name: "").displayFirstName, "golfer")
        XCTAssertEqual(GolferProfile(coursePassID: " SP-1234 ").coursePassID, "SP-1234")
        XCTAssertTrue((13...14).contains(profile.bag.count))
        XCTAssertEqual(String(repeating: "x", count: 100).count, 100)
        XCTAssertEqual(GolferProfile(name: String(repeating: "x", count: 100)).name.count, GolferProfile.nameLimit)
    }

    func testProfileOnlyAllowsTheFourSpokaneCourses() throws {
        let data = try JSONEncoder().encode(GolferProfile(homeCourse: .indianCanyon))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["homeCourse"] = "pebble-beach"
        let tampered = try JSONSerialization.data(withJSONObject: json)
        XCTAssertThrowsError(try JSONDecoder().decode(GolferProfile.self, from: tampered))
    }

    func testApplyIntakeChangesOnlyHeardSlots() {
        var profile = GolferProfile(name: "Sam", handicapRange: .sixteenToTwenty, homeCourse: nil, typicalMiss: .left)
        profile.apply(OnboardingIntake(handicap: 14, handicapRange: .elevenToFifteen, course: .downriver, driverYards: 240, typicalMiss: .right))
        XCTAssertEqual(profile.handicapRange, .elevenToFifteen)
        XCTAssertEqual(profile.homeCourse, .downriver)
        XCTAssertEqual(profile.typicalMiss, .right)
        XCTAssertEqual(profile.driverYards, 240)
        var partial = profile
        partial.apply(OnboardingIntake(course: .esmeralda))
        XCTAssertEqual(partial.homeCourse, .esmeralda)
        XCTAssertEqual(partial.handicapRange, .elevenToFifteen)
        XCTAssertEqual(partial.driverYards, 240)
    }

    func testBagEditing() {
        var profile = GolferProfile(name: "Sam", handicapRange: .elevenToFifteen)
        profile.setCarry(155, for: .iron7)
        XCTAssertEqual(profile.bag.first { $0.club == .iron7 }?.carryYards, 155)
        profile.setCarry(9999, for: .iron7)
        XCTAssertEqual(profile.bag.first { $0.club == .iron7 }?.carryYards, 400)
        let before = profile.bag.count
        profile.toggleClub(.iron4)
        XCTAssertEqual(profile.bag.count, before + 1)
        XCTAssertEqual(profile.bag.map(\.club.bagOrder), profile.bag.map(\.club.bagOrder).sorted())
        profile.toggleClub(.iron4)
        XCTAssertEqual(profile.bag.count, before)
        profile.setCarry(120, for: .putter)
        XCTAssertNil(profile.bag.first { $0.club == .putter }?.carryYards)
    }

    func testFavoriteGamesAndStakes() {
        var profile = GolferProfile()
        profile.toggleGame(.wolf)
        XCTAssertTrue(profile.favoriteGames.contains { $0.kind == .wolf })
        profile.toggleGame(.nassau)
        XCTAssertFalse(profile.favoriteGames.contains { $0.kind == .nassau })
        XCTAssertEqual(GamePreference(kind: .nassau).stakeCents, 500)
        XCTAssertEqual(GamePreference(kind: .skins, stakeCents: 9_999_999).stakeCents, StakeRules.maxCents)
        XCTAssertEqual(GamePreference(kind: .skins, stakeCents: -5).stakeCents, 0)
        XCTAssertEqual(GameKind.allCases.count, 6)
    }

    func testOnboardingStateMachine() {
        var state = OnboardingState()
        XCTAssertEqual(state.stepNumber, 1)
        XCTAssertEqual(OnboardingState.stepCount, 5)
        state.goBack()
        XCTAssertEqual(state.currentStep, .nameAndPass)
        for expected in [OnboardingStep.handicap, .homeCourse, .bagAndMiss, .favoriteGames] {
            state.advance()
            XCTAssertEqual(state.currentStep, expected)
            XCTAssertFalse(state.isComplete)
        }
        state.advance()
        XCTAssertTrue(state.isComplete)
        XCTAssertFalse(state.wasSkipped)
        state.restart()
        XCTAssertFalse(state.isComplete)
        XCTAssertEqual(state.currentStep, .nameAndPass)
        state.skip()
        XCTAssertTrue(state.isComplete)
        XCTAssertTrue(state.wasSkipped)
    }

    func testSkippedDefaultProfileKeepsChecklistOpen() {
        let profile = GolferProfile.defaultProfile()
        XCTAssertTrue(profile.onboarding.isComplete)
        let items = SetupChecklist.items(for: profile)
        XCTAssertEqual(items.map(\.kind), [.profile, .bag, .homeCourse, .firstRound, .voiceCaddie])
        XCTAssertEqual(SetupChecklist.remaining(for: profile), 5)
    }

    func testChecklistCompletesFromRealProgress() {
        var profile = GolferProfile(name: "Dale", homeCourse: .downriver)
        profile.onboarding.advance()
        XCTAssertFalse(SetupChecklist.items(for: profile)[0].isDone)
        for _ in 0..<4 { profile.onboarding.advance() }
        XCTAssertTrue(profile.onboarding.isComplete)
        profile.onboarding.loggedFirstRound = true
        profile.onboarding.triedVoiceCaddie = true
        XCTAssertEqual(SetupChecklist.remaining(for: profile), 0)
    }

    func testVoiceSettingsAreClamped() {
        XCTAssertEqual(VoiceCaddieSettings(autoCommitSeconds: 1).autoCommitSeconds, 3)
        XCTAssertEqual(VoiceCaddieSettings(autoCommitSeconds: 99).autoCommitSeconds, 10)
        XCTAssertFalse(VoiceCaddieSettings().speakOnPhoneSpeaker, "speaker replies are opt-in")
    }
}
