import XCTest
@testable import SpokaneGolfCore

final class VoiceParserShotTests: XCTestCase {
    private let parser = VoiceCaddieParser()

    private func shot(_ transcript: String, hole: Int = 5, par: Int? = 4, file: StaticString = #filePath, line: UInt = #line) -> (ShotDraft, ParseOutcome)? {
        let outcome = parser.parse(transcript, context: VoiceContext(currentHole: hole, par: par))
        guard case let .shot(draft) = outcome.command else {
            XCTFail("expected a shot for '\(transcript)', got \(outcome.command)", file: file, line: line)
            return nil
        }
        return (draft, outcome)
    }

    func testIronWithDistanceToPinAndCombinedMiss() throws {
        let (draft, outcome) = try XCTUnwrap(shot("6-iron, 165 out, came up short right"))
        XCTAssertEqual(draft.club, .iron6)
        XCTAssertEqual(draft.yardsToPinBefore, 165)
        XCTAssertEqual(draft.miss, .shortRight)
        XCTAssertNil(draft.shotLengthYards)
        XCTAssertEqual(draft.hole, 5)
        XCTAssertGreaterThanOrEqual(outcome.confidence, ParseOutcome.autoCommitThreshold)
        XCTAssertTrue(outcome.canAutoCommit)
    }

    func testDriverFairwayWithShotLength() throws {
        let (draft, outcome) = try XCTUnwrap(shot("driver, fairway, 265"))
        XCTAssertEqual(draft.club, .driver)
        XCTAssertEqual(draft.resultLie, .fairway)
        XCTAssertEqual(draft.shotLengthYards, 265)
        XCTAssertNil(draft.yardsToPinBefore)
        XCTAssertTrue(outcome.canAutoCommit)
    }

    func testSandWedgeFromBunkerLeavesTwelveFeet() throws {
        let (draft, _) = try XCTUnwrap(shot("sand wedge from bunker, 12 feet"))
        XCTAssertEqual(draft.club, .sandWedge)
        XCTAssertEqual(draft.startLie, .bunker)
        XCTAssertNil(draft.resultLie)
        XCTAssertEqual(draft.leaveFeet, 12)
        XCTAssertNil(draft.puttLengthFeet)
    }

    func testPitchingWedgeHitTheGreen() throws {
        let (draft, outcome) = try XCTUnwrap(shot("pitching wedge, hit the green"))
        XCTAssertEqual(draft.club, .pitchingWedge)
        XCTAssertEqual(draft.resultLie, .green)
        XCTAssertTrue(outcome.canAutoCommit)
    }

    func testSevenIronBunkerLeft() throws {
        let (draft, _) = try XCTUnwrap(shot("seven iron, bunker left"))
        XCTAssertEqual(draft.club, .iron7)
        XCTAssertEqual(draft.resultLie, .bunker)
        XCTAssertEqual(draft.miss, .left)
    }

    func testBareNumberWithIronIsAssumedYardsToPinAndNeverAutoCommits() throws {
        let (draft, outcome) = try XCTUnwrap(shot("7 iron, 150, short right"))
        XCTAssertEqual(draft.yardsToPinBefore, 150)
        XCTAssertTrue(draft.distanceIsGuess)
        XCTAssertEqual(draft.miss, .shortRight)
        XCTAssertFalse(outcome.canAutoCommit)
        XCTAssertGreaterThanOrEqual(outcome.confidence, ParseOutcome.lowConfidenceThreshold)
        XCTAssertLessThan(outcome.confidence, ParseOutcome.autoCommitThreshold)
    }

    func testBareNumberWithDriverIsShotLengthWithoutGuessFlag() throws {
        let (draft, _) = try XCTUnwrap(shot("driver 255"))
        XCTAssertEqual(draft.shotLengthYards, 255)
        XCTAssertFalse(draft.distanceIsGuess)
    }

    func testBareNumberWithHybridAsksWhichDistance() throws {
        let (_, outcome) = try XCTUnwrap(shot("hybrid 190"))
        XCTAssertEqual(outcome.needsQuestion, .distanceMeaning(190))
        XCTAssertFalse(outcome.canAutoCommit)
    }

    func testCarriedVerbMarksShotLength() throws {
        let (draft, _) = try XCTUnwrap(shot("three wood carried it 230, rough"))
        XCTAssertEqual(draft.club, .wood3)
        XCTAssertEqual(draft.shotLengthYards, 230)
        XCTAssertEqual(draft.resultLie, .rough)
    }

    func testToThePinPhraseMarksYardsToPin() throws {
        let (draft, _) = try XCTUnwrap(shot("8 iron, 142 to the pin, hit the green"))
        XCTAssertEqual(draft.yardsToPinBefore, 142)
        XCTAssertEqual(draft.resultLie, .green)
    }

    func testPuttFeetOnlyBecomesPutter() throws {
        let (draft, outcome) = try XCTUnwrap(shot("twelve footer, burned the edge"))
        XCTAssertEqual(draft.club, .putter)
        XCTAssertEqual(draft.puttLengthFeet, 12)
        XCTAssertNil(draft.leaveFeet)
        XCTAssertEqual(draft.note, "burned edge")
        XCTAssertFalse(outcome.isLowConfidence)
    }

    func testPutterWithFeet() throws {
        let (draft, _) = try XCTUnwrap(shot("putter, 8 feet"))
        XCTAssertEqual(draft.club, .putter)
        XCTAssertEqual(draft.puttLengthFeet, 8)
    }

    func testWaterBallIsHazardWithPenalty() throws {
        let (draft, outcome) = try XCTUnwrap(shot("water ball, drop, penalty stroke"))
        XCTAssertEqual(draft.resultLie, .hazard)
        XCTAssertEqual(draft.penaltyStrokes, 1)
        XCTAssertNil(draft.club)
        XCTAssertFalse(outcome.canAutoCommit)
    }

    func testOutOfBoundsRequiresTapAndKeepsHittingNumber() throws {
        let (draft, outcome) = try XCTUnwrap(shot("out of bounds, hitting three"))
        XCTAssertEqual(draft.resultLie, .outOfBounds)
        XCTAssertEqual(draft.penaltyStrokes, 1)
        XCTAssertTrue(draft.requiresTapToCommit)
        XCTAssertEqual(draft.note, "hitting 3")
        XCTAssertFalse(outcome.canAutoCommit)
    }

    func testClubVariants() throws {
        let cases: [(String, Club)] = [
            ("7 iron, fairway", .iron7), ("seven-iron, fairway", .iron7), ("7i fairway", .iron7), ("sixth iron fairway", .iron6),
            ("PW, green", .pitchingWedge), ("pitching wedge green", .pitchingWedge), ("sand wedge, green", .sandWedge),
            ("lob wedge, green", .lobWedge), ("gap wedge, green", .gapWedge), ("3 wood, fairway", .wood3), ("five wood fairway", .wood5),
            ("hybrid, fairway", .hybrid4), ("four hybrid, fairway", .hybrid4), ("56 degree, green", .sandWedge), ("60 degree green", .lobWedge),
            ("driver fairway", .driver), ("one wood fairway", .driver), ("pee dub, green", .pitchingWedge), ("three metal fairway", .wood3),
        ]
        for (text, club) in cases {
            let (draft, _) = try XCTUnwrap(shot(text), text)
            XCTAssertEqual(draft.club, club, text)
        }
    }

    func testMissDirectionVariants() throws {
        let cases: [(String, MissDirection)] = [
            ("7 iron 150 out, short", .short), ("7 iron 150 out, long", .long), ("7 iron 150 out, left", .left), ("7 iron 150 out, right", .right),
            ("7 iron 150 out, short left", .shortLeft), ("7 iron 150 out, long right", .longRight), ("7 iron 150 out, long left", .longLeft),
            ("7 iron 150 out, pin high right", .pinHighRight), ("7 iron 150 out, pin high left", .pinHighLeft),
            ("7 iron 150 out, pulled it", .left), ("7 iron 150 out, pushed it", .right), ("7 iron 150 out, sliced it", .right),
        ]
        for (text, miss) in cases {
            let (draft, _) = try XCTUnwrap(shot(text), text)
            XCTAssertEqual(draft.miss, miss, text)
        }
    }

    func testNumberWordDistances() throws {
        let cases: [(String, Int)] = [
            ("six iron one sixty five out, short", 165), ("six iron a hundred sixty five out short", 165),
            ("six iron one six five out short", 165), ("nine iron one twenty out", 120), ("pitching wedge ninety out short", 90),
            ("eight iron one fifty five to the pin", 155), ("seven iron one forty out", 140),
        ]
        for (text, yards) in cases {
            let (draft, _) = try XCTUnwrap(shot(text), text)
            XCTAssertEqual(draft.yardsToPinBefore, yards, text)
        }
    }

    func testImplausibleDistanceLowersConfidenceAndWarns() throws {
        let (_, outcome) = try XCTUnwrap(shot("seven iron two sixty out"))
        XCTAssertFalse(outcome.warnings.isEmpty)
        XCTAssertFalse(outcome.canAutoCommit)
        let (_, driver) = try XCTUnwrap(shot("driver, fairway, 40"))
        XCTAssertFalse(driver.warnings.isEmpty)
    }

    func testHitTheGreenButMissedIsContradiction() throws {
        let (_, outcome) = try XCTUnwrap(shot("pitching wedge, hit the green, short right"))
        XCTAssertFalse(outcome.canAutoCommit)
        XCTAssertFalse(outcome.warnings.isEmpty)
    }

    func testClubAloneIsMediumConfidence() throws {
        let (draft, outcome) = try XCTUnwrap(shot("seven iron"))
        XCTAssertEqual(draft.club, .iron7)
        XCTAssertEqual(outcome.confidence, 0.5, accuracy: 0.001)
        XCTAssertFalse(outcome.canAutoCommit)
    }

    func testUnmatchedWordsAreKeptAsNote() throws {
        let (draft, _) = try XCTUnwrap(shot("driver, fairway, 265, wind helped"))
        XCTAssertEqual(draft.note, "wind helped")
    }

    func testHoleNumberPrefixSetsTheShotHole() throws {
        let (draft, _) = try XCTUnwrap(shot("hole seven, driver, fairway, 250", hole: 2))
        XCTAssertEqual(draft.hole, 7)
    }

    func testGarbageIsUnknownWithZeroConfidence() {
        let outcome = parser.parse("the quick brown fox", context: VoiceContext())
        XCTAssertEqual(outcome.command, .unknown(transcript: "the quick brown fox"))
        XCTAssertEqual(outcome.confidence, 0)
        XCTAssertTrue(outcome.isLowConfidence)
        XCTAssertEqual(parser.parse("", context: VoiceContext()).confidence, 0)
        XCTAssertEqual(parser.parse("   ,, ", context: VoiceContext()).confidence, 0)
    }

    func testWakeWordAndFillersAreIgnored() throws {
        let (draft, _) = try XCTUnwrap(shot("Hey Spokane, um, driver, fairway, 265"))
        XCTAssertEqual(draft.club, .driver)
        XCTAssertEqual(draft.shotLengthYards, 265)
    }

    func testShotDraftSummaryReadsLikeAChip() throws {
        let (draft, _) = try XCTUnwrap(shot("6-iron, 165 out, came up short right"))
        XCTAssertEqual(draft.summary, "6i · 165 out · short right")
    }
}
