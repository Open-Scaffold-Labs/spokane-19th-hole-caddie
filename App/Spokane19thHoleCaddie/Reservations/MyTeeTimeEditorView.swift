import SpokaneGolfCore
import SwiftUI

/// Save or edit a tee time from the City's confirmation. Inline in the pane (no sheet), single column.
struct MyTeeTimeEditorView: View {
    @Environment(GolferSession.self) private var session
    let reservationID: String?

    @State private var course: SpokaneCourse
    @State private var start: Date
    @State private var code: String
    @State private var names: String
    @State private var partySize: Int
    @State private var payment: TeeTimePaymentStatus
    @State private var wantsCart: Bool
    @State private var driverNote: String
    @State private var acknowledged = false
    @State private var errorText: String?
    @State private var isConfirmingCancel = false

    init(reservationID: String?, existing: TeeTimeReservation?, defaultCourse: SpokaneCourse) {
        self.reservationID = reservationID
        _course = State(initialValue: existing?.course ?? defaultCourse)
        _start = State(initialValue: existing?.start ?? Date().addingTimeInterval(3 * 86_400))
        _code = State(initialValue: existing?.confirmationCode ?? "")
        _names = State(initialValue: existing?.partyNames.joined(separator: ", ") ?? "")
        _partySize = State(initialValue: existing?.partySize ?? 2)
        _payment = State(initialValue: existing?.paymentStatus ?? .notSure)
        _wantsCart = State(initialValue: existing?.wantsCart ?? false)
        _driverNote = State(initialValue: existing?.cartDriverNote ?? "")
    }

    private var existing: TeeTimeReservation? { reservationID.flatMap { session.teeTimes.reservation(id: $0) } }
    private var isLocked: Bool { existing?.status == .cancelled }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            YardageHeader(title: existing == nil ? "Save your tee time" : "Edit tee time", subtitle: "Kept on this phone only")
            courseCard
            timeCard
            detailsCard
            cartCard
            CoursePolicyCard(course: course, idPrefix: "reservation.policy")
            if let errorText {
                Text(errorText)
                    .font(YardageBook.text(.subheadline, weight: .semibold))
                    .foregroundStyle(YardageBook.now)
                    .accessibilityIdentifier("reservation.error")
            }
            Button("Save tee time") { save() }
                .buttonStyle(.yardage(.primary, fillsWidth: true))
                .disabled(isLocked)
                .accessibilityIdentifier("reservation.save")
            if existing != nil, !isLocked { cancelRow }
            Button("Close without saving") { session.inlineFlow = nil }
                .buttonStyle(.yardage(.secondary, fillsWidth: true))
                .accessibilityIdentifier("reservation.close")
        }
    }

    // MARK: Cards

    private var courseCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            CardTitle(text: "Course")
            if existing != nil {
                Text(course.displayName).font(YardageBook.body).foregroundStyle(YardageBook.ink)
            } else {
                ForEach(SpokaneCourse.allCases, id: \.self) { option in
                    ChoiceRow(title: option.displayName, isSelected: option == course, identifier: "reservation.course.\(option.rawValue)") {
                        course = option
                        acknowledged = false
                    }
                }
            }
        }
        .sheetCard()
    }

    private var timeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Date and time")
            DatePicker("Tee time", selection: $start, displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.wheel)
                .labelsHidden()
                .environment(\.timeZone, SpokaneTime.timeZone)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("reservation.dateTime")
            Text("Shown in Spokane time: \(SpokaneTime.fullDayTime(start))")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
        .sheetCard()
    }

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "Your booking")
            LabeledField(label: "Confirmation code (optional)", placeholder: "From the City's confirmation", text: $code, identifier: "reservation.code")
            Text("Players")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            SegmentedButtons(label: "Players", options: [(1, "1"), (2, "2"), (3, "3"), (4, "4")], selection: $partySize)
                .accessibilityIdentifier("reservation.partySize")
            LabeledField(label: "Names (optional, separated by commas)", placeholder: "You, a friend", text: $names, identifier: "reservation.names")
            Text("Payment")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            ForEach(TeeTimePaymentStatus.allCases, id: \.self) { option in
                ChoiceRow(title: option.displayName, isSelected: option == payment, identifier: "reservation.payment.\(option.rawValue)") {
                    payment = option
                }
            }
            Text("This app never shows prices or fees.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
        .sheetCard()
    }

    private var cartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "Cart")
            SwitchRow(title: "I want a cart", subtitle: "Read the cart rules before you save.", isOn: wantsCart, identifier: "reservation.wantsCart") {
                wantsCart.toggle()
                if !wantsCart { acknowledged = false }
            }
            if wantsCart {
                let notice = CartBookingNotice(course: course)
                CartNoticeView(notice: notice)
                SwitchRow(title: notice.acknowledgementLabel, isOn: acknowledged, identifier: "reservation.cartAcknowledged") {
                    acknowledged.toggle()
                }
                LabeledField(label: "Who will drive (optional)", placeholder: "Name", text: $driverNote, identifier: "reservation.driverNote")
            }
        }
        .sheetCard()
    }

    private var cancelRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isConfirmingCancel {
                Text("This marks the tee time cancelled in this app only. Cancel with the City too if you have not already.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.now)
                HStack(spacing: 8) {
                    Button("Mark cancelled") { cancelReservation() }
                        .buttonStyle(.yardage(.destructive))
                        .accessibilityIdentifier("reservation.cancelConfirm")
                    Button("Keep it") { isConfirmingCancel = false }
                        .buttonStyle(.yardage(.secondary))
                        .accessibilityIdentifier("reservation.cancelKeep")
                }
            } else {
                Button("Mark as cancelled") { isConfirmingCancel = true }
                    .buttonStyle(.yardage(.destructive, fillsWidth: true))
                    .accessibilityIdentifier("reservation.cancel")
            }
        }
    }

    // MARK: Actions

    private var parsedNames: [String] {
        names.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func save() {
        let now = Date()
        do {
            if let id = reservationID, existing != nil {
                try session.mutateTeeTimes { book in
                    _ = try book.update(id: id) { reservation in
                        try reservation.reschedule(to: start, at: now)
                        try reservation.updateParty(names: parsedNames, size: partySize, at: now)
                        try reservation.updateCart(wantsCart: wantsCart, driverNote: driverNote, cartRulesAcknowledged: acknowledged, at: now)
                        try reservation.setConfirmationCode(code, at: now)
                        try reservation.setPaymentStatus(payment, at: now)
                    }
                }
            } else {
                let created = try TeeTimeReservation.create(
                    course: course, start: start, confirmationCode: code, partyNames: parsedNames, partySize: partySize,
                    wantsCart: wantsCart, cartDriverNote: driverNote, paymentStatus: payment, cartRulesAcknowledged: acknowledged, now: now
                )
                session.mutateTeeTimes { $0.add(created) }
            }
            session.inlineFlow = nil
        } catch let error as TeeTimeReservationError {
            errorText = error.message
        } catch {
            errorText = "That tee time could not be saved."
        }
    }

    private func cancelReservation() {
        guard let id = reservationID else { return }
        do {
            try session.mutateTeeTimes { book in
                _ = try book.update(id: id) { try $0.cancel(at: Date()) }
            }
            session.inlineFlow = nil
        } catch {
            errorText = "That tee time could not be changed."
        }
    }
}
