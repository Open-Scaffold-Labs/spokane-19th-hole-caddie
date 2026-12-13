import Foundation

public enum TeeTimePaymentStatus: String, Codable, CaseIterable, Sendable {
    case cardOnFile, paidInFull, payAtCounter, notSure

    public var displayName: String {
        switch self {
        case .cardOnFile: return "Card on file"
        case .paidInFull: return "Paid in full"
        case .payAtCounter: return "Pay at the counter"
        case .notSure: return "Not sure"
        }
    }
}

public enum TeeTimeStatus: String, Codable, Sendable {
    case booked, changed, cancelled

    public var displayName: String {
        switch self {
        case .booked: return "Booked"
        case .changed: return "Changed"
        case .cancelled: return "Cancelled"
        }
    }
}

public enum TeeTimeChangeKind: String, Codable, Sendable {
    case created, timeChanged, partyChanged, cartChanged, cancelled, noteAdded, cartRulesAcknowledged
}

public struct TeeTimeChange: Equatable, Codable, Sendable, Identifiable {
    public let id: String
    public let at: Date
    public let kind: TeeTimeChangeKind
    public let summary: String

    public init(id: String = UUID().uuidString, at: Date, kind: TeeTimeChangeKind, summary: String) {
        self.id = id
        self.at = at
        self.kind = kind
        self.summary = summary
    }
}

public enum TeeTimeReservationError: Error, Equatable, Sendable {
    case partySizeOutOfRange(Int)
    case moreNamesThanPlayers
    case cartRulesNotAcknowledged
    case alreadyCancelled
}

extension TeeTimeReservationError {
    public var message: String {
        switch self {
        case .partySizeOutOfRange: return "A tee time is for 1 to 4 players."
        case .moreNamesThanPlayers: return "There are more names than players."
        case .cartRulesNotAcknowledged: return "Please read the cart rules and tick the box before saving a cart."
        case .alreadyCancelled: return "This tee time is already marked cancelled."
        }
    }
}

/// Times in this app are shown in Spokane time, whatever the phone's time zone is.
public enum SpokaneTime {
    public static let timeZone = TimeZone(identifier: "America/Los_Angeles") ?? TimeZone(secondsFromGMT: -8 * 3600)!

    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    /// "Sat 8:10 AM"
    public static func shortDayTime(_ date: Date) -> String { format(date, "EEE h:mm a") }
    /// "Sat Jan 9, 8:10 AM"
    public static func fullDayTime(_ date: Date) -> String { format(date, "EEE MMM d, h:mm a") }
    /// "8:10 AM"
    public static func timeOnly(_ date: Date) -> String { format(date, "h:mm a") }

    public static func isSameDay(_ a: Date, _ b: Date) -> Bool { calendar.isDate(a, inSameDayAs: b) }
}

/// A tee time the golfer saved from the City's confirmation. It is a private note on this phone; the app never talks to
/// the booking system and never shows prices.
public struct TeeTimeReservation: Equatable, Codable, Sendable, Identifiable {
    public static let partySizeRange = 1...4
    public static let confirmationCodeLimit = 40

    public let id: String
    public let course: SpokaneCourse
    public private(set) var start: Date
    public private(set) var confirmationCode: String?
    public private(set) var partyNames: [String]
    public private(set) var partySize: Int
    public private(set) var wantsCart: Bool
    public private(set) var cartDriverNote: String?
    public private(set) var paymentStatus: TeeTimePaymentStatus
    public private(set) var note: String?
    public private(set) var status: TeeTimeStatus
    public let createdAt: Date
    public private(set) var changeHistory: [TeeTimeChange]

    /// Checks the party and the cart acknowledgement. Used by `create` and every mutating call.
    public static func validate(partySize: Int, partyNames: [String], wantsCart: Bool, cartRulesAcknowledged: Bool) throws {
        guard partySizeRange.contains(partySize) else { throw TeeTimeReservationError.partySizeOutOfRange(partySize) }
        guard cleanNames(partyNames).count <= partySize else { throw TeeTimeReservationError.moreNamesThanPlayers }
        if wantsCart && !cartRulesAcknowledged { throw TeeTimeReservationError.cartRulesNotAcknowledged }
    }

    private static func cleanNames(_ names: [String]) -> [String] {
        names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static func cleanText(_ text: String?, limit: Int? = nil) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        if let limit, trimmed.count > limit { return String(trimmed.prefix(limit)) }
        return trimmed
    }

    public static func create(
        id: String = UUID().uuidString, course: SpokaneCourse, start: Date, confirmationCode: String? = nil,
        partyNames: [String] = [], partySize: Int, wantsCart: Bool = false, cartDriverNote: String? = nil,
        paymentStatus: TeeTimePaymentStatus = .notSure, cartRulesAcknowledged: Bool = false, now: Date
    ) throws -> TeeTimeReservation {
        try validate(partySize: partySize, partyNames: partyNames, wantsCart: wantsCart, cartRulesAcknowledged: cartRulesAcknowledged)
        var reservation = TeeTimeReservation(
            id: id, course: course, start: start, confirmationCode: cleanText(confirmationCode, limit: confirmationCodeLimit),
            partyNames: cleanNames(partyNames), partySize: partySize, wantsCart: wantsCart,
            cartDriverNote: wantsCart ? cleanText(cartDriverNote, limit: 200) : nil, paymentStatus: paymentStatus, note: nil,
            status: .booked, createdAt: now, changeHistory: []
        )
        reservation.record(.created, "Saved \(course.displayName), \(SpokaneTime.fullDayTime(start)), \(partySize) \(partySize == 1 ? "player" : "players")", at: now)
        if wantsCart { reservation.record(.cartRulesAcknowledged, "Read the cart rules for \(course.displayName) and asked for a cart", at: now) }
        return reservation
    }

    private init(id: String, course: SpokaneCourse, start: Date, confirmationCode: String?, partyNames: [String], partySize: Int,
                 wantsCart: Bool, cartDriverNote: String?, paymentStatus: TeeTimePaymentStatus, note: String?,
                 status: TeeTimeStatus, createdAt: Date, changeHistory: [TeeTimeChange]) {
        self.id = id
        self.course = course
        self.start = start
        self.confirmationCode = confirmationCode
        self.partyNames = partyNames
        self.partySize = partySize
        self.wantsCart = wantsCart
        self.cartDriverNote = cartDriverNote
        self.paymentStatus = paymentStatus
        self.note = note
        self.status = status
        self.createdAt = createdAt
        self.changeHistory = changeHistory
    }

    private mutating func record(_ kind: TeeTimeChangeKind, _ summary: String, at: Date) {
        changeHistory.append(TeeTimeChange(at: at, kind: kind, summary: summary))
    }

    private func requireActive() throws {
        if status == .cancelled { throw TeeTimeReservationError.alreadyCancelled }
    }

    private mutating func markChanged() { status = .changed }

    /// Changes the start time. Records "Time moved from Sat 8:10 AM to Sat 9:00 AM". Same time records nothing.
    public mutating func reschedule(to newStart: Date, at now: Date) throws {
        try requireActive()
        guard newStart != start else { return }
        let sameWeek = abs(newStart.timeIntervalSince(start)) < 6 * 86_400
        let from = sameWeek ? SpokaneTime.shortDayTime(start) : SpokaneTime.fullDayTime(start)
        let to = sameWeek ? SpokaneTime.shortDayTime(newStart) : SpokaneTime.fullDayTime(newStart)
        start = newStart
        markChanged()
        record(.timeChanged, "Time moved from \(from) to \(to)", at: now)
    }

    public mutating func updateParty(names: [String], size: Int, at now: Date) throws {
        try requireActive()
        try Self.validate(partySize: size, partyNames: names, wantsCart: false, cartRulesAcknowledged: true)
        let cleaned = Self.cleanNames(names)
        guard size != partySize || cleaned != partyNames else { return }
        var parts: [String] = []
        if size != partySize { parts.append("Party changed from \(partySize) to \(size) \(size == 1 ? "player" : "players")") }
        if cleaned != partyNames { parts.append(cleaned.isEmpty ? "Names cleared" : "Names: \(cleaned.joined(separator: ", "))") }
        partySize = size
        partyNames = cleaned
        markChanged()
        record(.partyChanged, parts.joined(separator: ". "), at: now)
    }

    /// Turns a cart on or off. Turning it on needs `cartRulesAcknowledged`, and the acknowledgement is recorded.
    public mutating func updateCart(wantsCart newValue: Bool, driverNote: String?, cartRulesAcknowledged: Bool, at now: Date) throws {
        try requireActive()
        try Self.validate(partySize: partySize, partyNames: partyNames, wantsCart: newValue, cartRulesAcknowledged: cartRulesAcknowledged)
        let newNote = newValue ? Self.cleanText(driverNote, limit: 200) : nil
        guard newValue != wantsCart || newNote != cartDriverNote else { return }
        if newValue && !wantsCart {
            record(.cartRulesAcknowledged, "Read the cart rules for \(course.displayName)", at: now)
        }
        let summary: String
        if newValue != wantsCart {
            summary = newValue ? "Cart added" : "Cart removed"
        } else {
            summary = "Cart driver note updated"
        }
        wantsCart = newValue
        cartDriverNote = newNote
        markChanged()
        record(.cartChanged, summary, at: now)
    }

    public mutating func setConfirmationCode(_ code: String?, at now: Date) throws {
        try requireActive()
        let cleaned = Self.cleanText(code, limit: Self.confirmationCodeLimit)
        guard cleaned != confirmationCode else { return }
        confirmationCode = cleaned
        record(.noteAdded, cleaned == nil ? "Confirmation code removed" : "Confirmation code saved", at: now)
    }

    public mutating func setPaymentStatus(_ newStatus: TeeTimePaymentStatus, at now: Date) throws {
        try requireActive()
        guard newStatus != paymentStatus else { return }
        paymentStatus = newStatus
        record(.noteAdded, "Payment marked: \(newStatus.displayName)", at: now)
    }

    public mutating func addNote(_ text: String, at now: Date) throws {
        try requireActive()
        guard let cleaned = Self.cleanText(text, limit: 300) else { return }
        note = cleaned
        record(.noteAdded, "Note added: \(cleaned)", at: now)
    }

    public mutating func cancel(at now: Date) throws {
        try requireActive()
        status = .cancelled
        record(.cancelled, "Marked cancelled in this app. Cancel with the City too if you have not already.", at: now)
    }

    /// The reservation was made on the same Spokane calendar day as play, so the shorter same-day notice applies.
    public var bookedForSameDayPlay: Bool { SpokaneTime.isSameDay(createdAt, start) }

    /// The last moment to cancel or change without notice-period issues: 24 hours before, or 3 hours if booked for same-day play.
    public func changeDeadline(rules: BookingRules = .city) -> Date {
        start.addingTimeInterval(-Double(rules.noticeHours(bookedSameDay: bookedForSameDayPlay)) * 3600)
    }

    public func arriveBy(checkIn: CheckInGuidance = .typical) -> Date {
        start.addingTimeInterval(-Double(checkIn.suggestedArrivalMinutesBefore) * 60)
    }
}

/// All saved tee times on this phone.
public struct TeeTimeBook: Equatable, Codable, Sendable {
    public private(set) var reservations: [TeeTimeReservation]

    public init(reservations: [TeeTimeReservation] = []) {
        self.reservations = reservations
    }

    public func reservation(id: String) -> TeeTimeReservation? { reservations.first { $0.id == id } }

    public mutating func add(_ reservation: TeeTimeReservation) {
        if let index = reservations.firstIndex(where: { $0.id == reservation.id }) {
            reservations[index] = reservation
        } else {
            reservations.append(reservation)
        }
    }

    /// Applies a change to one reservation. Returns false when the id is unknown. Rethrows the reservation's own error.
    @discardableResult
    public mutating func update(id: String, _ change: (inout TeeTimeReservation) throws -> Void) throws -> Bool {
        guard let index = reservations.firstIndex(where: { $0.id == id }) else { return false }
        var copy = reservations[index]
        try change(&copy)
        reservations[index] = copy
        return true
    }

    public mutating func remove(id: String) { reservations.removeAll { $0.id == id } }

    /// Not cancelled and not yet started, soonest first.
    public func upcoming(now: Date) -> [TeeTimeReservation] {
        reservations.filter { $0.status != .cancelled && $0.start >= now }.sorted { $0.start < $1.start }
    }

    /// Already started or cancelled, most recent first.
    public func past(now: Date) -> [TeeTimeReservation] {
        reservations.filter { $0.status == .cancelled || $0.start < now }.sorted { $0.start > $1.start }
    }

    /// A saved, not-cancelled tee time at this course on the same Spokane calendar day. Used to link feedback to a booking.
    public func reservation(course: SpokaneCourse, playedOn day: Date) -> TeeTimeReservation? {
        reservations.first { $0.course == course && $0.status != .cancelled && SpokaneTime.isSameDay($0.start, day) }
    }

    public func next(now: Date) -> TeeTimeReservation? { upcoming(now: now).first }
}

public typealias TeeTimeBookStore = LocalJSONFileStore<TeeTimeBook>
