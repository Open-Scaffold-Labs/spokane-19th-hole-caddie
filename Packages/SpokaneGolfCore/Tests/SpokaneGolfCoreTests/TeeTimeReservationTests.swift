import XCTest
@testable import SpokaneGolfCore

final class TeeTimeReservationTests: XCTestCase {
    /// Spokane local time to a Date.
    private func la(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        var parts = DateComponents()
        parts.year = y; parts.month = m; parts.day = d; parts.hour = h; parts.minute = min
        return SpokaneTime.calendar.date(from: parts)!
    }

    private func make(start: Date, created: Date, size: Int = 2, cart: Bool = false, ack: Bool = false, code: String? = nil) throws -> TeeTimeReservation {
        try TeeTimeReservation.create(id: "r1", course: .downriver, start: start, confirmationCode: code, partyNames: ["Sam"], partySize: size,
                                      wantsCart: cart, paymentStatus: .cardOnFile, cartRulesAcknowledged: ack, now: created)
    }

    func testPartySizeMustBeOneToFour() {
        for bad in [0, 5, -1] {
            XCTAssertThrowsError(try make(start: la(2027, 1, 9, 8), created: la(2027, 1, 2, 9), size: bad)) {
                XCTAssertEqual($0 as? TeeTimeReservationError, .partySizeOutOfRange(bad))
            }
        }
        for good in 1...4 { XCTAssertNoThrow(try make(start: la(2027, 1, 9, 8), created: la(2027, 1, 2, 9), size: good)) }
    }

    func testMoreNamesThanPlayersIsRejected() {
        XCTAssertThrowsError(try TeeTimeReservation.create(course: .esmeralda, start: la(2027, 1, 9, 8), partyNames: ["A", "B", "C"], partySize: 2, now: la(2027, 1, 2, 9))) {
            XCTAssertEqual($0 as? TeeTimeReservationError, .moreNamesThanPlayers)
        }
    }

    func testConfirmationCodeIsTrimmedAndOptional() throws {
        XCTAssertEqual(try make(start: la(2027, 1, 9, 8), created: la(2027, 1, 2, 9), code: "  AB-12  ").confirmationCode, "AB-12")
        XCTAssertNil(try make(start: la(2027, 1, 9, 8), created: la(2027, 1, 2, 9), code: "   ").confirmationCode)
    }

    func testCartNeedsAcknowledgementAndItIsRecorded() throws {
        XCTAssertThrowsError(try make(start: la(2027, 1, 9, 8), created: la(2027, 1, 2, 9), cart: true, ack: false)) {
            XCTAssertEqual($0 as? TeeTimeReservationError, .cartRulesNotAcknowledged)
        }
        let withCart = try make(start: la(2027, 1, 9, 8), created: la(2027, 1, 2, 9), cart: true, ack: true)
        XCTAssertTrue(withCart.changeHistory.contains { $0.kind == .cartRulesAcknowledged })

        var plain = try make(start: la(2027, 1, 9, 8), created: la(2027, 1, 2, 9))
        XCTAssertThrowsError(try plain.updateCart(wantsCart: true, driverNote: nil, cartRulesAcknowledged: false, at: la(2027, 1, 3, 9)))
        XCTAssertFalse(plain.wantsCart)
        try plain.updateCart(wantsCart: true, driverNote: " Sam drives ", cartRulesAcknowledged: true, at: la(2027, 1, 3, 9))
        XCTAssertTrue(plain.wantsCart)
        XCTAssertEqual(plain.cartDriverNote, "Sam drives")
        XCTAssertEqual(plain.changeHistory.suffix(2).map(\.kind), [.cartRulesAcknowledged, .cartChanged])
    }

    func testRescheduleRecordsPlainSummary() throws {
        var r = try make(start: la(2027, 1, 9, 8, 10), created: la(2027, 1, 2, 9))
        try r.reschedule(to: la(2027, 1, 9, 9, 0), at: la(2027, 1, 3, 9))
        XCTAssertEqual(r.changeHistory.last?.summary, "Time moved from Sat 8:10 AM to Sat 9:00 AM")
        XCTAssertEqual(r.changeHistory.last?.kind, .timeChanged)
        XCTAssertEqual(r.status, .changed)
        let count = r.changeHistory.count
        try r.reschedule(to: la(2027, 1, 9, 9, 0), at: la(2027, 1, 3, 10))
        XCTAssertEqual(r.changeHistory.count, count, "no change records nothing")
    }

    func testPartyChangeAndCancelRecordHistory() throws {
        var r = try make(start: la(2027, 1, 9, 8), created: la(2027, 1, 2, 9))
        try r.updateParty(names: ["Sam", "Jo"], size: 3, at: la(2027, 1, 3, 9))
        XCTAssertEqual(r.changeHistory.last?.kind, .partyChanged)
        XCTAssertTrue(r.changeHistory.last!.summary.contains("from 2 to 3 players"))
        XCTAssertThrowsError(try r.updateParty(names: [], size: 5, at: la(2027, 1, 3, 9)))
        try r.cancel(at: la(2027, 1, 4, 9))
        XCTAssertEqual(r.status, .cancelled)
        XCTAssertEqual(r.changeHistory.last?.kind, .cancelled)
        XCTAssertThrowsError(try r.reschedule(to: la(2027, 1, 9, 10), at: la(2027, 1, 5, 9))) {
            XCTAssertEqual($0 as? TeeTimeReservationError, .alreadyCancelled)
        }
    }

    func testCancellationDeadlineIs24HoursNormallyAnd3HoursForSameDayBooking() throws {
        let start = la(2027, 1, 9, 8)
        let early = try make(start: start, created: la(2027, 1, 2, 14))
        XCTAssertEqual(early.changeDeadline(), la(2027, 1, 8, 8))
        let sameDay = try make(start: start, created: la(2027, 1, 9, 6, 30))
        XCTAssertTrue(sameDay.bookedForSameDayPlay)
        XCTAssertEqual(sameDay.changeDeadline(), la(2027, 1, 9, 5))
        let dayBefore = try make(start: start, created: la(2027, 1, 8, 23, 59))
        XCTAssertFalse(dayBefore.bookedForSameDayPlay)
    }

    func testSpokaneTimeAcrossDaylightSavingChange() throws {
        // 2027 US spring-forward is Sun Mar 14, 2:00 AM. Play Mar 14 at 10:00 PDT: 24 real hours earlier is Sat 9:00 AM PST on the wall clock.
        let start = la(2027, 3, 14, 10)
        let r = try make(start: start, created: la(2027, 3, 10, 9))
        XCTAssertEqual(SpokaneTime.fullDayTime(start), "Sun Mar 14, 10:00 AM")
        XCTAssertEqual(r.changeDeadline().timeIntervalSince(start), -24 * 3600)
        XCTAssertEqual(SpokaneTime.fullDayTime(r.changeDeadline()), "Sat Mar 13, 9:00 AM")
    }

    func testPSTandPDTDisplayTimes() {
        // 1_800_000_000 is 2027-01-15 08:00:00 UTC, which is midnight PST.
        XCTAssertEqual(SpokaneTime.timeOnly(Date(timeIntervalSince1970: 1_800_000_000)), "12:00 AM")
        XCTAssertEqual(SpokaneTime.timeOnly(la(2027, 7, 4, 12)), "12:00 PM")
        XCTAssertEqual(SpokaneTime.fullDayTime(la(2027, 7, 4, 12)), "Sun Jul 4, 12:00 PM")
    }

    func testConfirmationCardLinesAndOrder() throws {
        let created = la(2027, 1, 2, 9)
        var r = try make(start: la(2027, 1, 9, 8, 10), created: created, cart: true, ack: true)
        try r.reschedule(to: la(2027, 1, 9, 9, 0), at: la(2027, 1, 3, 9))
        let card = TeeTimeConfirmationCard(reservation: r, now: la(2027, 1, 5, 9))
        XCTAssertEqual(card.value(for: "Confirmation code"), "No code saved yet")
        XCTAssertEqual(card.value(for: "Tee time"), "Sat Jan 9, 9:00 AM")
        XCTAssertEqual(card.value(for: "Party"), "2 players: Sam")
        XCTAssertEqual(card.value(for: "Payment"), "Card on file")
        XCTAssertEqual(card.value(for: "Check-in"), "Arrive by 8:30 AM (suggested)")
        XCTAssertEqual(card.value(for: "Cancel or change by"), "Fri Jan 8, 9:00 AM (24 hours before)")
        XCTAssertEqual(card.cartReminder, CartRule.notConfirmedText)
        XCTAssertTrue(card.historyLines.first!.hasSuffix("Time moved from Sat 8:10 AM to Sat 9:00 AM"))
        XCTAssertTrue(card.historyLines.last!.contains("Saved Downriver"))
    }

    func testCardAfterDeadlineAndForSameDayAndCancelled() throws {
        let r = try make(start: la(2027, 1, 9, 8), created: la(2027, 1, 9, 5))
        let late = TeeTimeConfirmationCard(reservation: r, now: la(2027, 1, 9, 6))
        XCTAssertTrue(late.value(for: "Cancel or change by")!.contains("has passed"))
        XCTAssertTrue(late.value(for: "Cancel or change by")!.contains("509-327-5269"))
        let sameDay = TeeTimeConfirmationCard(reservation: r, now: la(2027, 1, 9, 4, 30))
        XCTAssertTrue(sameDay.value(for: "Cancel or change by")!.contains("3 hours before, as booked for same-day play"))
        XCTAssertNil(sameDay.cartReminder)
        var cancelled = r
        try cancelled.cancel(at: la(2027, 1, 9, 5, 45))
        let card = TeeTimeConfirmationCard(reservation: cancelled, now: la(2027, 1, 9, 6))
        XCTAssertNil(card.value(for: "Check-in"))
        XCTAssertEqual(card.value(for: "Status"), "Cancelled in this app")
    }

    func testBookUpcomingAndPast() throws {
        let now = la(2027, 1, 9, 12)
        let past = try TeeTimeReservation.create(id: "p", course: .esmeralda, start: la(2027, 1, 8, 8), partySize: 1, now: la(2027, 1, 1, 8))
        let soon = try TeeTimeReservation.create(id: "s", course: .esmeralda, start: la(2027, 1, 10, 8), partySize: 1, now: la(2027, 1, 1, 8))
        let later = try TeeTimeReservation.create(id: "l", course: .indianCanyon, start: la(2027, 1, 12, 8), partySize: 4, now: la(2027, 1, 1, 8))
        var cancelled = try TeeTimeReservation.create(id: "c", course: .downriver, start: la(2027, 1, 11, 8), partySize: 2, now: la(2027, 1, 1, 8))
        try cancelled.cancel(at: la(2027, 1, 2, 8))
        var book = TeeTimeBook()
        [later, past, cancelled, soon].forEach { book.add($0) }
        XCTAssertEqual(book.upcoming(now: now).map(\.id), ["s", "l"])
        XCTAssertEqual(book.past(now: now).map(\.id), ["c", "p"])
        XCTAssertEqual(book.next(now: now)?.id, "s")
        XCTAssertTrue(try book.update(id: "s") { try $0.reschedule(to: self.la(2027, 1, 13, 8), at: now) })
        XCTAssertEqual(book.upcoming(now: now).map(\.id), ["l", "s"])
        XCTAssertFalse(try book.update(id: "nope") { _ in })
    }

    func testBookFindsTheReservationForARoundDay() throws {
        var book = TeeTimeBook()
        book.add(try make(start: la(2027, 1, 9, 8), created: la(2027, 1, 2, 9)))
        XCTAssertEqual(book.reservation(course: .downriver, playedOn: la(2027, 1, 9, 17))?.id, "r1")
        XCTAssertNil(book.reservation(course: .esmeralda, playedOn: la(2027, 1, 9, 8)))
        XCTAssertNil(book.reservation(course: .downriver, playedOn: la(2027, 1, 10, 8)))
    }

    func testStoreRoundTripAtomicClearAndCorruptFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("teetime-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TeeTimeBookStore(url: dir.appendingPathComponent("sub/tee-times.json"))
        XCTAssertNil(try store.load())
        var book = TeeTimeBook()
        book.add(try make(start: la(2027, 1, 9, 8), created: la(2027, 1, 2, 9), cart: true, ack: true, code: "X1"))
        try store.save(book)
        XCTAssertEqual(try store.load(), book)
        try store.clear()
        XCTAssertNil(try store.load())
        try FileManager.default.createDirectory(at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.url)
        XCTAssertThrowsError(try store.load()) { XCTAssertEqual($0 as? LocalStoreError, .unreadable) }
        try store.clear()
    }
}
