import XCTest
@testable import SpokaneGolfCore

final class FeedbackTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_800_000_000)

    func testRatingsMustBeOneToFive() {
        for bad in [0, 6, -2] {
            XCTAssertThrowsError(try RoundFeedback(course: .downriver, playedOn: day, createdAt: day, ratings: [.pace: bad])) {
                XCTAssertEqual($0 as? FeedbackError, .ratingOutOfRange(.pace, bad))
            }
        }
        XCTAssertNoThrow(try RoundFeedback(course: .downriver, playedOn: day, createdAt: day, ratings: [.pace: 1, .staff: 5]))
    }

    func testCommentLimitAndTrim() throws {
        XCTAssertThrowsError(try RoundFeedback(course: .esmeralda, playedOn: day, createdAt: day, comment: String(repeating: "a", count: 501))) {
            XCTAssertEqual($0 as? FeedbackError, .commentTooLong(501))
        }
        XCTAssertEqual(try RoundFeedback(course: .esmeralda, playedOn: day, createdAt: day, comment: String(repeating: "a", count: 500)).comment?.count, 500)
        XCTAssertNil(try RoundFeedback(course: .esmeralda, playedOn: day, createdAt: day, comment: "  \n ").comment)
        XCTAssertEqual(try RoundFeedback(course: .esmeralda, playedOn: day, createdAt: day, comment: "  ok ").comment, "ok")
    }

    func testCartClarityAnswerOnlyWhenACartWasUsed() throws {
        XCTAssertThrowsError(try RoundFeedback(course: .downriver, playedOn: day, createdAt: day, cartUsed: false, cartRulesWereClear: true)) {
            XCTAssertEqual($0 as? FeedbackError, .cartAnswerWithoutCart)
        }
        XCTAssertEqual(try RoundFeedback(course: .downriver, playedOn: day, createdAt: day, cartUsed: true, cartRulesWereClear: false).cartRulesWereClear, false)
    }

    func testBookingAttemptValidation() throws {
        XCTAssertThrowsError(try BookingAttempt(course: .downriver, dateWanted: day, partySize: 5, outcome: .couldNotFindTime, loggedAt: day))
        XCTAssertThrowsError(try BookingAttempt(course: .downriver, dateWanted: day, partySize: 0, outcome: .couldNotFindTime, loggedAt: day))
        let attempt = try BookingAttempt(course: .downriver, dateWanted: day, partySize: 1, outcome: .singleNotAllowed, note: " wanted 8 am ", loggedAt: day)
        XCTAssertEqual(attempt.note, "wanted 8 am")
        XCTAssertEqual(BookingAttemptOutcome.allCases.count, 4)
    }

    func testSummaryAveragesShareAndAttempts() throws {
        var log = FeedbackLog()
        log.add(try RoundFeedback(course: .downriver, playedOn: day, createdAt: day, gotAcceptableTeeTime: .yes, ratings: [.booking: 4, .pace: 2]))
        log.add(try RoundFeedback(course: .downriver, playedOn: day, createdAt: day, gotAcceptableTeeTime: .no, ratings: [.booking: 2]))
        log.add(try RoundFeedback(course: .esmeralda, playedOn: day, createdAt: day, gotAcceptableTeeTime: .didNotTry, ratings: [.booking: 5]))
        log.add(try BookingAttempt(course: .downriver, dateWanted: day, partySize: 4, outcome: .couldNotFindTime, loggedAt: day))
        log.add(try BookingAttempt(course: .esmeralda, dateWanted: day, partySize: 2, outcome: .otherReason, loggedAt: day))
        let all = FeedbackSummary(log: log)
        XCTAssertEqual(all.feedbackCount, 3)
        XCTAssertEqual(all.averagePerArea[.booking] ?? 0, 11.0 / 3, accuracy: 0.0001)
        XCTAssertEqual(all.averagePerArea[.pace], 2)
        XCTAssertNil(all.averagePerArea[.staff])
        XCTAssertEqual(all.acceptableTimeShare ?? 0, 0.5, accuracy: 0.0001)
        XCTAssertEqual(all.unsuccessfulAttemptCount, 2)
        let downriver = FeedbackSummary(log: log, course: .downriver)
        XCTAssertEqual(downriver.feedbackCount, 2)
        XCTAssertEqual(downriver.unsuccessfulAttemptCount, 1)
        XCTAssertNil(FeedbackSummary(log: log, course: .indianCanyon).acceptableTimeShare)
        XCTAssertNil(FeedbackSummary(log: FeedbackLog()).acceptableTimeShare)
    }

    func testStoreRoundTripAndCorruptFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("feedback-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = FeedbackLogStore(url: dir.appendingPathComponent("feedback.json"))
        var log = FeedbackLog()
        log.add(try RoundFeedback(course: .creekAtQualchan, playedOn: day, createdAt: day, reservationID: "r1", gotAcceptableTeeTime: .yes,
                                  understoodPoliciesBeforeArrival: true, cartUsed: true, cartRulesWereClear: false,
                                  ratings: [.checkIn: 3, .courseCondition: 5], actualPaceVsExpected: .slower, wouldPlayAgain: true, comment: "ok"))
        log.add(try BookingAttempt(course: .indianCanyon, dateWanted: day, partySize: 3, outcome: .gotDifferentTime, loggedAt: day))
        try store.save(log)
        XCTAssertEqual(try store.load(), log)
        XCTAssertEqual(log.feedback(forReservation: "r1")?.course, .creekAtQualchan)
        try Data("{".utf8).write(to: store.url)
        XCTAssertThrowsError(try store.load()) { XCTAssertEqual($0 as? LocalStoreError, .unreadable) }
        try store.clear()
        XCTAssertNil(try store.load())
    }

    func testPrivacyNoteSaysItStaysOnThePhone() {
        XCTAssertTrue(FeedbackLimits.privacyNote.contains("stay on this phone"))
    }
}
