import XCTest
@testable import SpokaneGolfCore

final class VoiceNoteInterpreterTests: XCTestCase {
    func testMultiClauseVoiceNoteBecomesShotsPuttsAndScore() {
        let result = VoiceNoteInterpreter.interpret(
            "driver in the fairway, 7 iron on the green, two putts, par",
            context: VoiceContext(currentHole: 7, par: 5))
        XCTAssertTrue(result.hasStats)
        XCTAssertEqual(result.shots.count, 2)
        XCTAssertEqual(result.shots.first?.club, .driver)
        XCTAssertEqual(result.shots.first?.resultLie, .fairway)
        XCTAssertEqual(result.shots.last?.club, .iron7)
        XCTAssertEqual(result.shots.last?.resultLie, .green)
        XCTAssertEqual(result.holeResult?.putts, 2)
        XCTAssertEqual(result.holeResult?.strokes, 5)
        XCTAssertEqual(result.holeResult?.hole, 7)
        XCTAssertFalse(result.summaryLines.isEmpty)
        XCTAssertEqual(result.transcript, "driver in the fairway, 7 iron on the green, two putts, par")
    }

    func testPlainSpeechStaysAPlainNote() {
        let result = VoiceNoteInterpreter.interpret("nice day out here", context: VoiceContext(currentHole: 2, par: 3))
        XCTAssertFalse(result.hasStats)
        XCTAssertTrue(result.summaryLines.isEmpty)
    }

    func testSingleShotNoteIsUnderstood() {
        let result = VoiceNoteInterpreter.interpret("7 iron on the green", context: VoiceContext(currentHole: 3, par: 4))
        XCTAssertEqual(result.shots.count, 1)
        XCTAssertEqual(result.shots.first?.hole, 3)
        XCTAssertNil(result.holeResult)
    }
}
