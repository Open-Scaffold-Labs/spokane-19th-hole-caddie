import SpokaneGolfCore
import SwiftUI

/// "Before you go": cart rule first, then arrival, cancellation and course reminders for one course, with the booking
/// rules one tap away. Plain information; the app never books anything.
struct CoursePolicyCard: View {
    let course: SpokaneCourse
    var idPrefix = "policy"
    @State private var showsBookingRules = false

    var body: some View {
        let pack = CoursePolicyPack.pack(for: course)
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Before you go")
            Text(course.displayName)
                .font(YardageBook.text(.subheadline, weight: .semibold))
                .foregroundStyle(YardageBook.ink)
            ForEach(Array(pack.beforeYouGoLines.enumerated()), id: \.offset) { index, line in
                Text(line)
                    .font(index == 0 ? YardageBook.text(.subheadline, weight: .semibold) : YardageBook.caption)
                    .foregroundStyle(index == 0 && !pack.cartRule.isConfirmed ? YardageBook.now : YardageBook.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("\(idPrefix).line.\(index)")
            }
            Button {
                showsBookingRules.toggle()
            } label: {
                HStack {
                    Text("How booking works")
                        .font(YardageBook.text(.subheadline, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: showsBookingRules ? "chevron.up" : "chevron.down")
                        .accessibilityHidden(true)
                }
                .foregroundStyle(YardageBook.booked)
                .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("\(idPrefix).bookingRules.toggle")
            if showsBookingRules {
                ForEach(Array(pack.bookingRuleLines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(BookingRules.sourceNote)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(idPrefix).card")
    }
}

/// Shown inline the moment "I want a cart" is switched on. The cart rule is the first line.
struct CartNoticeView: View {
    let notice: CartBookingNotice

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(notice.lines.enumerated()), id: \.offset) { index, line in
                Text(line)
                    .font(index == 0 ? YardageBook.text(.subheadline, weight: .semibold) : YardageBook.caption)
                    .foregroundStyle(YardageBook.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("reservation.cartNotice.line.\(index)")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(YardageBook.paper, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.now.opacity(0.5), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reservation.cartNotice")
    }
}
