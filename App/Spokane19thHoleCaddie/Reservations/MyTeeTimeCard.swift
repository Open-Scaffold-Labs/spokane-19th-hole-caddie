import SpokaneGolfCore
import SwiftUI

/// Home: the next saved tee time as a confirmation card with its change history, or a prompt to save one.
struct MyTeeTimeCard: View {
    @Environment(GolferSession.self) private var session
    @State private var showsHistory = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "My tee time")
            if let reservation = session.teeTimes.next(now: Date()) {
                let card = TeeTimeConfirmationCard(reservation: reservation, now: Date())
                ForEach(Array(card.rows.enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(row.label)
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                        Text(row.value)
                            .font(YardageBook.body)
                            .foregroundStyle(YardageBook.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
                if let reminder = card.cartReminder {
                    Text(reminder)
                        .font(YardageBook.text(.subheadline, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("home.myTeeTime.cartReminder")
                }
                Text("This is your own note of the City's confirmation. The app never contacts the booking system.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                Button {
                    showsHistory.toggle()
                } label: {
                    HStack {
                        Text("History (\(card.historyLines.count))")
                            .font(YardageBook.text(.subheadline, weight: .semibold))
                        Spacer(minLength: 0)
                        Image(systemName: showsHistory ? "chevron.up" : "chevron.down").accessibilityHidden(true)
                    }
                    .foregroundStyle(YardageBook.booked)
                    .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.myTeeTime.history.toggle")
                if showsHistory {
                    ForEach(Array(card.historyLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 8) {
                    Button("Edit") { session.inlineFlow = .teeTimeEditor(id: reservation.id) }
                        .buttonStyle(.yardage(.secondary))
                        .accessibilityIdentifier("home.myTeeTime.edit")
                    Button("Save another") { session.inlineFlow = .teeTimeEditor(id: nil) }
                        .buttonStyle(.yardage(.quiet))
                        .accessibilityIdentifier("home.myTeeTime.new")
                }
            } else {
                Text("Keep your confirmation code, party and cart choice in one place, with the cancellation deadline worked out for you.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                Button("Save your tee time") { session.inlineFlow = .teeTimeEditor(id: nil) }
                    .buttonStyle(.yardage(.primary, fillsWidth: true))
                    .accessibilityIdentifier("home.myTeeTime.save")
            }
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.myTeeTime.card")
    }
}
