import XCTest
@testable import SpokaneGolfCore

final class GameErrorMessagesTests: XCTestCase {
    private let forbidden = ["GameConfigError", "WolfError", "RoundError", "NassauPressError", "emptySide", "unevenSides", "stakeTooLarge",
                             "tooManyPlayers", "duplicatePlayer", "notEnoughPlayers", "invalidHole", "unknownPartner", "(", ")", "Error"]

    private func assertPlain(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(text.isEmpty, file: file, line: line)
        XCTAssertTrue(text.hasSuffix("."), "\(text) should be a sentence", file: file, line: line)
        for word in forbidden { XCTAssertFalse(text.contains(word), "\(text) leaks \(word)", file: file, line: line) }
    }

    func testEveryConfigErrorIsAPlainSentence() {
        let all: [GameConfigError] = [.emptySide, .unevenSides, .tooManyPlayersPerSide, .playerOnBothSides("x"), .duplicatePlayer("x"),
                                      .negativeStake, .stakeTooLarge(9_999_999), .tooManyPlayers, .tooManyPresses(9), .invalidPressStart(3), .notEnoughPlayers]
        for error in all { assertPlain(GameErrorMessages.message(for: error)) }
    }

    func testOtherGameErrorsAreAlsoPlain() {
        assertPlain(GameErrorMessages.message(for: WolfError.holeOutOfRange(20)))
        assertPlain(GameErrorMessages.message(for: WolfError.unknownPartner("p9")))
        assertPlain(GameErrorMessages.message(for: WolfError.wolfCannotPartnerSelf("me")))
        assertPlain(GameErrorMessages.message(for: NassauPressError.invalidDownBy(0)))
        assertPlain(GameErrorMessages.message(for: RoundError.invalidHole(0)))
        assertPlain(GameErrorMessages.message(for: RoundError.duplicatePlayer("me")))
    }

    func testUnknownErrorsUseTheFallback() {
        struct Odd: Error {}
        XCTAssertEqual(GameErrorMessages.message(for: Odd()), GameErrorMessages.fallback)
        assertPlain(GameErrorMessages.fallback)
    }

    func testLiveRoundShowsTheMessageNotTheEnumCase() throws {
        var round = LiveRound(id: "r", course: .downriver, golferName: "Dale", handicap: 12)
        round.addPlayer(name: "Mike")
        // A stake the engines reject: push the stake past the limit after the setup is built.
        var setup = GameSetup(kind: .skins, stakeCents: 10)
        setup.stakeCents = StakeRules.maxCents + 1
        let outcome = round.outcome(for: setup)
        let message = try XCTUnwrap(outcome.message)
        assertPlain(message)
        XCTAssertNil(outcome.summary)
    }

    func testEveryGameBlockCarriesTheGrossLabel() {
        var round = LiveRound(id: "r", course: .downriver, golferName: "Dale", handicap: 12)
        round.addPlayer(name: "Mike", handicap: 5)
        XCTAssertEqual(round.scoringBasisLabel, "Gross (stroke index pending)")
        XCTAssertEqual(round.pendingStrokesLine, "Dale 12 strokes pending · Mike 5 strokes pending")
        var scratch = LiveRound(id: "s", course: .downriver, golferName: "Dale", handicap: 0)
        scratch.addPlayer(name: "Mike")
        XCTAssertNil(scratch.pendingStrokesLine)
        XCTAssertEqual(scratch.scoringBasisLabel, "Gross (stroke index pending)")
    }
}
