import XCTest
@testable import SpokaneGolfCore

final class SwingCoachAccessTests: XCTestCase {
    func testSwingCoachIsLockedWhileCompetitionModeIsOn() {
        XCTAssertTrue(SwingCoachAccess.isLocked(competitionMode: true))
        XCTAssertFalse(SwingCoachAccess.isLocked(competitionMode: false))
    }

    func testLockedMessageNamesTheRuleInPlainLanguage() {
        XCTAssertEqual(
            SwingCoachAccess.lockedMessage,
            "Swing Coach is locked during Competition Mode. Reviewing video of your own swings during a round is not permitted under USGA Rule 4.3a."
        )
        XCTAssertFalse(SwingCoachAccess.unlockHint.isEmpty)
    }
}
