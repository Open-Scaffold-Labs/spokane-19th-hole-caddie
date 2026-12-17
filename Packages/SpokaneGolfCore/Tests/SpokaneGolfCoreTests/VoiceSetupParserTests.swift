import XCTest
@testable import SpokaneGolfCore

final class VoiceSetupParserTests: XCTestCase {
    private func value<T: Equatable & Sendable>(_ v: T) -> VoiceSetupParse<T> { .value(v) }

    // MARK: Name

    func testNameStripsLeadInsAndTitleCases() {
        XCTAssertEqual(VoiceSetupParser.parseName("my name is dale"), value("Dale"))
        XCTAssertEqual(VoiceSetupParser.parseName("I'm dale raaen"), value("Dale Raaen"))
        XCTAssertEqual(VoiceSetupParser.parseName("you can call me DEE"), value("Dee"))
        XCTAssertEqual(VoiceSetupParser.parseName("it's sam"), value("Sam"))
        XCTAssertEqual(VoiceSetupParser.parseName("this is pat o'brien"), value("Pat O'Brien"))
        XCTAssertEqual(VoiceSetupParser.parseName("mary-ann"), value("Mary-Ann"))
        XCTAssertEqual(VoiceSetupParser.parseName("Sue please"), value("Sue"))
    }

    func testNameRejectsEmptyDigitsSentencesAndBareLeadIns() {
        XCTAssertEqual(VoiceSetupParser.parseName(""), .notUnderstood)
        XCTAssertEqual(VoiceSetupParser.parseName("   "), .notUnderstood)
        XCTAssertEqual(VoiceSetupParser.parseName("my name is"), .notUnderstood)
        XCTAssertEqual(VoiceSetupParser.parseName("dale 123"), .notUnderstood)
        XCTAssertEqual(VoiceSetupParser.parseName("one two three four five"), .notUnderstood)
        XCTAssertEqual(VoiceSetupParser.parseName("well I guess you could call me the one and only"), .notUnderstood)
        XCTAssertEqual(VoiceSetupParser.parseName("skip"), .skipped)
    }

    func testNameIsCappedAtTheProfileLimit() {
        guard case let .value(name) = VoiceSetupParser.parseName("Alexandrianopolousvichensteinbergerhausenmeyer Jr") else {
            return XCTFail("expected a name")
        }
        XCTAssertEqual(name.count, GolferProfile.nameLimit)
    }

    // MARK: Pass ID

    func testPassIDReadsSpokenDigits() {
        XCTAssertEqual(VoiceSetupParser.parsePassID("my pass is one two three"), value("123"))
        XCTAssertEqual(VoiceSetupParser.parsePassID("it's one two three double five"), value("12355"))
        XCTAssertEqual(VoiceSetupParser.parsePassID("double five oh one"), value("5501"))
        XCTAssertEqual(VoiceSetupParser.parsePassID("triple seven"), value("777"))
        XCTAssertEqual(VoiceSetupParser.parsePassID("number 4 5 6 7 8"), value("45678"))
        XCTAssertEqual(VoiceSetupParser.parsePassID("twenty five thirty"), value("2530"))
    }

    func testPassIDKeepsLettersAndUppercases() {
        XCTAssertEqual(VoiceSetupParser.parsePassID("a b 1 2 3"), value("AB123"))
        XCTAssertEqual(VoiceSetupParser.parsePassID("sp1234"), value("SP1234"))
        XCTAssertEqual(VoiceSetupParser.parsePassID("x double seven"), value("X77"))
    }

    func testPassIDSkipsAndRejects() {
        XCTAssertEqual(VoiceSetupParser.parsePassID("skip"), .skipped)
        XCTAssertEqual(VoiceSetupParser.parsePassID("I don't have one"), .skipped)
        XCTAssertEqual(VoiceSetupParser.parsePassID("none"), .skipped)
        XCTAssertEqual(VoiceSetupParser.parsePassID(""), .notUnderstood)
        XCTAssertEqual(VoiceSetupParser.parsePassID("um it is"), .notUnderstood)
        XCTAssertEqual(VoiceSetupParser.parsePassID("seven"), .notUnderstood)
    }

    func testPassIDRespectsTheManualFieldLimit() {
        let long = Array(repeating: "5", count: 30).joined(separator: " ")
        guard case let .value(pass) = VoiceSetupParser.parsePassID(long) else { return XCTFail("expected a pass id") }
        XCTAssertEqual(pass.count, GolferProfile.passIDLimit)
    }

    // MARK: Handicap

    private func handicap(_ text: String, file: StaticString = #filePath, line: UInt = #line) -> VoiceHandicap {
        guard case let .value(h) = VoiceSetupParser.parseHandicap(text) else {
            XCTFail("expected a handicap for '\(text)'", file: file, line: line)
            return VoiceHandicap(tenths: nil, range: .justGettingStarted)
        }
        return h
    }

    func testHandicapReadsSpokenAndWrittenIndexes() {
        XCTAssertEqual(handicap("twelve point four"), VoiceHandicap(tenths: 124, range: .elevenToFifteen))
        XCTAssertEqual(handicap("12.4"), VoiceHandicap(tenths: 124, range: .elevenToFifteen))
        XCTAssertEqual(handicap("one two point four"), VoiceHandicap(tenths: 124, range: .elevenToFifteen))
        XCTAssertEqual(handicap("I'm a fourteen handicap"), VoiceHandicap(tenths: 140, range: .elevenToFifteen))
        XCTAssertEqual(handicap("my handicap is 8"), VoiceHandicap(tenths: 80, range: .sixToTen))
        XCTAssertEqual(handicap("twenty eight"), VoiceHandicap(tenths: 280, range: .twentyOnePlus))
        XCTAssertEqual(handicap("fifteen and a half"), VoiceHandicap(tenths: 155, range: .sixteenToTwenty))
    }

    func testHandicapRangeEdgesRoundToTheNearestStroke() {
        XCTAssertEqual(handicap("5.4").range, .zeroToFive)
        XCTAssertEqual(handicap("5.5").range, .sixToTen)
        XCTAssertEqual(handicap("10.4").range, .sixToTen)
        XCTAssertEqual(handicap("10.5").range, .elevenToFifteen)
        XCTAssertEqual(handicap("54").range, .twentyOnePlus)
    }

    func testScratchAndPlusHandicaps() {
        XCTAssertEqual(handicap("scratch"), VoiceHandicap(tenths: 0, range: .zeroToFive))
        XCTAssertEqual(handicap("plus two"), VoiceHandicap(tenths: -20, range: .zeroToFive))
        XCTAssertEqual(handicap("a plus 2.5"), VoiceHandicap(tenths: -25, range: .zeroToFive))
        XCTAssertEqual(handicap("plus two").indexText, "+2.0")
        XCTAssertEqual(handicap("plus two").index, -2.0)
        XCTAssertEqual(handicap("twelve point four").summary, "12.4 (11–15)")
    }

    func testBeginnersAndSingleDigit() {
        XCTAssertEqual(handicap("just getting started"), VoiceHandicap(tenths: nil, range: .justGettingStarted))
        XCTAssertEqual(handicap("I'm a beginner"), VoiceHandicap(tenths: nil, range: .justGettingStarted))
        XCTAssertEqual(handicap("single digit"), VoiceHandicap(tenths: nil, range: .sixToTen))
    }

    func testHandicapSkipsAndRejects() {
        XCTAssertEqual(VoiceSetupParser.parseHandicap("I don't have one"), .skipped)
        XCTAssertEqual(VoiceSetupParser.parseHandicap("skip"), .skipped)
        XCTAssertEqual(VoiceSetupParser.parseHandicap("ninety"), .notUnderstood)
        XCTAssertEqual(VoiceSetupParser.parseHandicap("banana"), .notUnderstood)
        XCTAssertEqual(VoiceSetupParser.parseHandicap("plus"), .notUnderstood)
        XCTAssertEqual(VoiceSetupParser.parseHandicap(""), .notUnderstood)
    }

    // MARK: Home course

    func testHomeCourseAcceptsTheFourCityCourses() {
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("Downriver"), value(SpokaneCourse.downriver))
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("down river"), value(SpokaneCourse.downriver))
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("I play Downriver mostly"), value(SpokaneCourse.downriver))
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("Esmeralda"), value(SpokaneCourse.esmeralda))
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("Esmerelda"), value(SpokaneCourse.esmeralda))
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("Indian Canyon"), value(SpokaneCourse.indianCanyon))
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("indian canyon golf course"), value(SpokaneCourse.indianCanyon))
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("Creek at Qualchan"), value(SpokaneCourse.creekAtQualchan))
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("Qualchan"), value(SpokaneCourse.creekAtQualchan))
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("the Creek"), value(SpokaneCourse.creekAtQualchan))
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("Kwalchan"), value(SpokaneCourse.creekAtQualchan))
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("qualchen"), value(SpokaneCourse.creekAtQualchan))
    }

    func testHomeCourseRejectsEveryOtherCourse() {
        for other in [
            "Hangman Valley", "Indian Trail", "Meadowwood", "Liberty Lake", "Pebble Beach", "Spokane Country Club", "Latah Creek",
            "Downriver or Esmeralda", "Highlands", "Augusta National", "banana", "",
        ] {
            XCTAssertEqual(VoiceSetupParser.parseHomeCourse(other), .notUnderstood, "should reject '\(other)'")
        }
    }

    func testHomeCourseSkips() {
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("skip"), .skipped)
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("I don't have one"), .skipped)
        XCTAssertEqual(VoiceSetupParser.parseHomeCourse("none"), .skipped)
    }

    // MARK: Driver

    func testDriverReadsSpokenDistances() {
        XCTAssertEqual(VoiceSetupParser.parseDriver("two fifty"), value(250))
        XCTAssertEqual(VoiceSetupParser.parseDriver("250 yards"), value(250))
        XCTAssertEqual(VoiceSetupParser.parseDriver("about two hundred thirty"), value(230))
        XCTAssertEqual(VoiceSetupParser.parseDriver("two hundred and ten"), value(210))
        XCTAssertEqual(VoiceSetupParser.parseDriver("one eighty five"), value(185))
        XCTAssertEqual(VoiceSetupParser.parseDriver("I hit it about 240 on a good day"), value(240))
    }

    func testDriverIsClampedToTheBagBuilderRange() {
        XCTAssertEqual(VoiceSetupParser.parseDriver("400"), value(DefaultBagBuilder.driverRange.upperBound))
        XCTAssertEqual(VoiceSetupParser.parseDriver("60"), value(DefaultBagBuilder.driverRange.lowerBound))
    }

    func testDriverSkipsAndRejects() {
        XCTAssertEqual(VoiceSetupParser.parseDriver("skip"), .skipped)
        XCTAssertEqual(VoiceSetupParser.parseDriver("not sure"), .skipped)
        XCTAssertEqual(VoiceSetupParser.parseDriver("banana"), .notUnderstood)
        XCTAssertEqual(VoiceSetupParser.parseDriver("fifteen"), .notUnderstood)
        XCTAssertEqual(VoiceSetupParser.parseDriver("five thousand"), .notUnderstood)
    }

    // MARK: Typical miss

    func testMissMapsToTheExistingCases() {
        XCTAssertEqual(VoiceSetupParser.parseMiss("I slice it"), value(TypicalMiss.right))
        XCTAssertEqual(VoiceSetupParser.parseMiss("right"), value(TypicalMiss.right))
        XCTAssertEqual(VoiceSetupParser.parseMiss("a hook"), value(TypicalMiss.left))
        XCTAssertEqual(VoiceSetupParser.parseMiss("I pull it"), value(TypicalMiss.left))
        XCTAssertEqual(VoiceSetupParser.parseMiss("short"), value(TypicalMiss.short))
        XCTAssertEqual(VoiceSetupParser.parseMiss("over the green"), value(TypicalMiss.long))
        XCTAssertEqual(VoiceSetupParser.parseMiss("pretty straight"), value(TypicalMiss.straight))
        XCTAssertEqual(VoiceSetupParser.parseMiss("down the middle"), value(TypicalMiss.straight))
        XCTAssertEqual(VoiceSetupParser.parseMiss("I don't miss much"), value(TypicalMiss.straight))
    }

    func testMissTakesTheFirstOneNamed() {
        XCTAssertEqual(VoiceSetupParser.parseMiss("short and right"), value(TypicalMiss.short))
        XCTAssertEqual(VoiceSetupParser.parseMiss("mostly left sometimes right"), value(TypicalMiss.left))
    }

    func testMissSkipsAndRejects() {
        XCTAssertEqual(VoiceSetupParser.parseMiss("skip"), .skipped)
        XCTAssertEqual(VoiceSetupParser.parseMiss("not sure"), .skipped)
        XCTAssertEqual(VoiceSetupParser.parseMiss("banana"), .notUnderstood)
    }

    // MARK: Favorite games

    func testGamesReadMultipleKinds() {
        XCTAssertEqual(VoiceSetupParser.parseGames("Nassau and skins"), value([GameKind.nassau, .skins]))
        XCTAssertEqual(VoiceSetupParser.parseGames("wolf"), value([GameKind.wolf]))
        XCTAssertEqual(VoiceSetupParser.parseGames("best ball and match play"), value([GameKind.matchPlay, .bestBall]))
        XCTAssertEqual(VoiceSetupParser.parseGames("stableford"), value([GameKind.stableford]))
        XCTAssertEqual(VoiceSetupParser.parseGames("all of them"), value(GameKind.allCases))
    }

    func testGamesNoneIsAnAnswerAndSkipIsNot() {
        XCTAssertEqual(VoiceSetupParser.parseGames("none"), value([GameKind]()))
        XCTAssertEqual(VoiceSetupParser.parseGames("no"), value([GameKind]()))
        XCTAssertEqual(VoiceSetupParser.parseGames("skip"), .skipped)
        XCTAssertEqual(VoiceSetupParser.parseGames("bingo"), .notUnderstood)
    }

    // MARK: Helpers

    func testNormalizeKeepsDecimalsAndDropsApostrophes() {
        XCTAssertEqual(VoiceSetupParser.normalize("I don't have one."), "i dont have one")
        XCTAssertEqual(VoiceSetupParser.normalize("Handicap 12.4, yes."), "handicap 12.4 yes")
        XCTAssertEqual(VoiceSetupParser.normalize("a +2"), "a plus 2")
    }
}
