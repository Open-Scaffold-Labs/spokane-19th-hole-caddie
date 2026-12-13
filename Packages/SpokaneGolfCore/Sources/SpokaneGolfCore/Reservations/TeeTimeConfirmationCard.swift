import Foundation

public struct TeeTimeCardRow: Equatable, Sendable {
    public let label: String
    public let value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// Display lines for a saved tee time. Pure: the same reservation and clock always give the same lines.
public struct TeeTimeConfirmationCard: Equatable, Sendable {
    public let title: String
    public let rows: [TeeTimeCardRow]
    /// The course cart rule, present only when the reservation wants a cart.
    public let cartReminder: String?
    /// Plain-language change history, newest first.
    public let historyLines: [String]

    public init(reservation: TeeTimeReservation, now: Date, cartRules: [SpokaneCourse: CartRule] = CoursePolicyData.cartRules) {
        let pack = CoursePolicyPack.pack(for: reservation.course, cartRules: cartRules)
        title = reservation.course.displayName
        var rows = [
            TeeTimeCardRow(label: "Course", value: reservation.course.displayName),
            TeeTimeCardRow(label: "Tee time", value: SpokaneTime.fullDayTime(reservation.start)),
            TeeTimeCardRow(label: "Confirmation code", value: reservation.confirmationCode ?? "No code saved yet"),
            TeeTimeCardRow(label: "Party", value: Self.partyText(reservation)),
            TeeTimeCardRow(label: "Payment", value: reservation.paymentStatus.displayName),
        ]
        if reservation.status == .cancelled {
            rows.append(TeeTimeCardRow(label: "Status", value: "Cancelled in this app"))
        } else {
            rows.append(TeeTimeCardRow(label: "Check-in",
                                       value: "Arrive by \(SpokaneTime.timeOnly(reservation.arriveBy(checkIn: pack.checkIn))) (suggested)"))
            let deadline = reservation.changeDeadline(rules: pack.booking)
            let hours = pack.booking.noticeHours(bookedSameDay: reservation.bookedForSameDayPlay)
            let basis = reservation.bookedForSameDayPlay ? "\(hours) hours before, as booked for same-day play" : "\(hours) hours before"
            if now <= deadline {
                rows.append(TeeTimeCardRow(label: "Cancel or change by", value: "\(SpokaneTime.fullDayTime(deadline)) (\(basis))"))
            } else {
                rows.append(TeeTimeCardRow(label: "Cancel or change by",
                                           value: "\(SpokaneTime.fullDayTime(deadline)) has passed. Call the pro shop: \(pack.proShop.phone). A no-show fee can apply."))
            }
        }
        if reservation.wantsCart {
            rows.append(TeeTimeCardRow(label: "Cart", value: reservation.cartDriverNote.map { "Wanted. Driver: \($0)" } ?? "Wanted"))
        }
        if let note = reservation.note { rows.append(TeeTimeCardRow(label: "Note", value: note)) }
        self.rows = rows
        cartReminder = reservation.wantsCart ? pack.cartRule.statement : nil
        // Newest first; entries made at the same moment keep the order they were recorded in, reversed.
        historyLines = reservation.changeHistory.enumerated()
            .sorted { $0.element.at != $1.element.at ? $0.element.at > $1.element.at : $0.offset > $1.offset }
            .map(\.element)
            .map { "\(SpokaneTime.fullDayTime($0.at)): \($0.summary)" }
    }

    private static func partyText(_ reservation: TeeTimeReservation) -> String {
        let count = "\(reservation.partySize) \(reservation.partySize == 1 ? "player" : "players")"
        return reservation.partyNames.isEmpty ? count : "\(count): \(reservation.partyNames.joined(separator: ", "))"
    }

    public func value(for label: String) -> String? { rows.first { $0.label == label }?.value }
}
