import XCTest
@testable import SpokaneGolfCore

final class VoiceParserHoleTests: XCTestCase {
    private let parser = VoiceCaddieParser()

    private func hole(_ transcript: String, hole: Int = 6, par: Int? = 4, file: StaticString = #filePath, line: UInt = #line) -> (HoleDraft, ParseOutcome)? {
        let outcome = parser.parse(transcript, context: VoiceContext(currentHole: hole, par: par))
        guard case let .holeResult(draft) = outcome.command else {
            XCTFail("expected a hole result for '\(transcript)', got \(outcome.command)", file: file, line: line)
            return nil
        }
        return (draft, outcome)
    }

    func testDoubleBogeyThreePuttMissedGreenLeftWithPar() throws {
        let (draft, outcome) = try XCTUnwrap(hole("double bogey, three-putt, missed the green left"))
        XCTAssertEqual(draft.strokes, 6)
        XCTAssertEqual(draft.relativeToPar, 2)
        XCTAssertEqual(draft.putts, 3)
        XCTAssertEqual(draft.greenInRegulation, .no)
        XCTAssertEqual(draft.missDirection, .left)
        XCTAssertNil(outcome.needsQuestion)
        XCTAssertTrue(outcome.canAutoCommit)
    }

    func testParTwoPutts() throws {
        let (draft, _) = try XCTUnwrap(hole("par, two putts"))
        XCTAssertEqual(draft.strokes, 4)
        XCTAssertEqual(draft.putts, 2)
        // 4 strokes - 2 putts = 2 <= par - 2: green in regulation, inferred, not stated.
        XCTAssertEqual(draft.greenInRegulation, .inferredYes)
    }

    func testBirdieOnAParFive() throws {
        let (draft, _) = try XCTUnwrap(hole("birdie", par: 5))
        XCTAssertEqual(draft.strokes, 4)
    }

    func testExplicitMadeAFiveNeedsNoPar() throws {
        let (draft, outcome) = try XCTUnwrap(hole("made a five", par: nil))
        XCTAssertEqual(draft.strokes, 5)
        XCTAssertNil(outcome.needsQuestion)
        XCTAssertTrue(outcome.canAutoCommit)
    }

    func testUnknownParNeverGuessesAndAsks() throws {
        for text in ["double bogey, three-putt, missed the green left", "par, two putts", "birdie", "bogey", "triple bogey"] {
            let (draft, outcome) = try XCTUnwrap(hole(text, hole: 7, par: nil), text)
            XCTAssertNil(draft.strokes, text)
            XCTAssertNotNil(draft.relativeToPar, text)
            XCTAssertEqual(outcome.needsQuestion, .needsPar(hole: 7), text)
            XCTAssertFalse(outcome.canAutoCommit, text)
        }
        XCTAssertEqual(VoiceQuestion.needsPar(hole: 7).text, "I don't have par for hole 7 yet. How many strokes?")
    }

    func testAnsweringTheParQuestionWithAnExplicitNumber() throws {
        let first = parser.parse("double bogey, three putt", context: VoiceContext(currentHole: 7, par: nil))
        guard case let .holeResult(pending) = first.command, let question = first.needsQuestion else { return XCTFail("expected a pending hole") }
        let context = VoiceContext(currentHole: 7, par: nil, pendingQuestion: question, pendingHole: pending)
        for answer in ["five", "made a five", "5"] {
            let outcome = parser.parse(answer, context: context)
            guard case let .holeResult(draft) = outcome.command else { return XCTFail("expected hole result for \(answer)") }
            XCTAssertEqual(draft.strokes, 5, answer)
            XCTAssertEqual(draft.putts, 3, answer)
            XCTAssertEqual(draft.hole, 7, answer)
            XCTAssertNil(outcome.needsQuestion)
            XCTAssertTrue(outcome.canAutoCommit, answer)
        }
    }

    func testAceAndHoleInOne() throws {
        for text in ["ace", "hole in one", "I made a hole in one"] {
            let (draft, _) = try XCTUnwrap(hole(text, par: 3), text)
            XCTAssertEqual(draft.strokes, 1, text)
        }
    }

    func testEagleBogeyTriple() throws {
        XCTAssertEqual(try XCTUnwrap(hole("eagle", par: 5)).0.strokes, 3)
        XCTAssertEqual(try XCTUnwrap(hole("bogey", par: 4)).0.strokes, 5)
        XCTAssertEqual(try XCTUnwrap(hole("triple bogey", par: 4)).0.strokes, 7)
        XCTAssertEqual(try XCTUnwrap(hole("albatross", par: 5)).0.strokes, 2)
    }

    func testMadeParAndTwoOverStylePhrases() throws {
        XCTAssertEqual(try XCTUnwrap(hole("made par", par: 3)).0.strokes, 3)
        XCTAssertEqual(try XCTUnwrap(hole("two over", par: 4)).0.strokes, 6)
        XCTAssertEqual(try XCTUnwrap(hole("one under par", par: 4)).0.strokes, 3)
    }

    func testStrokeCountPhrasings() throws {
        for text in ["I took a six", "scored a six", "shot a six", "got a six", "had a six"] {
            XCTAssertEqual(try XCTUnwrap(hole(text, par: nil), text).0.strokes, 6, text)
        }
    }

    func testPuttsOnlyDoesNotInventStrokes() throws {
        let (draft, outcome) = try XCTUnwrap(hole("three-putt", par: 4))
        XCTAssertEqual(draft.putts, 3)
        XCTAssertNil(draft.strokes)
        XCTAssertFalse(outcome.canAutoCommit)
    }

    func testOnePuttAndChipIn() throws {
        XCTAssertEqual(try XCTUnwrap(hole("birdie, one putt", par: 4)).0.putts, 1)
        XCTAssertEqual(try XCTUnwrap(hole("birdie, chip in", par: 4)).0.putts, 0)
    }

    func testHitTheGreenIsStatedGIRAndWinsOverInference() throws {
        let (draft, _) = try XCTUnwrap(hole("bogey, hit the green, three putts", par: 4))
        XCTAssertEqual(draft.greenInRegulation, .yes)
        XCTAssertEqual(draft.strokes, 5)
    }

    func testGIRInferenceNeedsStrokesPuttsAndPar() {
        XCTAssertEqual(HoleDraft(hole: 1, strokes: 4, putts: 2).inferringGIR(par: 4).greenInRegulation, .inferredYes)
        XCTAssertEqual(HoleDraft(hole: 1, strokes: 5, putts: 2).inferringGIR(par: 4).greenInRegulation, .inferredNo)
        XCTAssertEqual(HoleDraft(hole: 1, strokes: 4, putts: 2).inferringGIR(par: nil).greenInRegulation, .unknown)
        XCTAssertEqual(HoleDraft(hole: 1, strokes: 4, putts: nil).inferringGIR(par: 4).greenInRegulation, .unknown)
        XCTAssertEqual(HoleDraft(hole: 1, strokes: 6, putts: 1, greenInRegulation: .yes).inferringGIR(par: 4).greenInRegulation, .yes)
    }

    func testOutOfRangeStrokesAreRejected() throws {
        let (draft, outcome) = try XCTUnwrap(hole("made a twenty", par: 4))
        XCTAssertNil(draft.strokes)
        XCTAssertEqual(outcome.needsQuestion, .checkStrokes(hole: 6))
        XCTAssertFalse(outcome.canAutoCommit)
    }

    func testPuttsCannotExceedStrokes() throws {
        let (_, outcome) = try XCTUnwrap(hole("made a three, four putts", par: 4))
        XCTAssertFalse(outcome.warnings.isEmpty)
        XCTAssertFalse(outcome.canAutoCommit)
    }

    func testBigScoreNeedsATap() throws {
        let (draft, outcome) = try XCTUnwrap(hole("made an eight", par: 4))
        XCTAssertEqual(draft.strokes, 8)
        XCTAssertFalse(outcome.canAutoCommit)
    }

    func testParDescribingTheHoleIsNotAScore() throws {
        let outcome = parser.parse("par four, driver, fairway, 250", context: VoiceContext(currentHole: 2, par: 4))
        guard case let .shot(draft) = outcome.command else { return XCTFail("expected a shot") }
        XCTAssertEqual(draft.club, .driver)
    }
}
