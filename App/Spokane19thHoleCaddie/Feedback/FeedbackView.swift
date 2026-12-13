import SpokaneGolfCore
import SwiftUI

/// "How was your visit?" offered after a round. Skippable, never blocking.
struct FeedbackOfferCard: View {
    @Environment(GolferSession.self) private var session
    let offer: FeedbackOffer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "How was your visit?")
            Text("Tell us how booking, check-in and pace went at \(offer.course.displayName). \(FeedbackLimits.privacyNote)")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Answer") {
                    session.inlineFlow = .feedback(offer)
                    session.selectedTab = .home
                }
                .buttonStyle(.yardage(.primary))
                .accessibilityIdentifier("feedback.offer.answer")
                Button("Skip") { session.feedbackOffer = nil }
                    .buttonStyle(.yardage(.secondary))
                    .accessibilityIdentifier("feedback.offer.skip")
            }
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feedback.offer.card")
    }
}

/// The split feedback form. Every question is optional.
struct FeedbackView: View {
    @Environment(GolferSession.self) private var session
    let offer: FeedbackOffer

    @State private var acceptable: AcceptableTimeAnswer = .didNotTry
    @State private var understood: Bool?
    @State private var cartUsed = false
    @State private var cartClear: Bool?
    @State private var ratings: [FeedbackArea: Int?] = [:]
    @State private var pace: ActualPaceAnswer?
    @State private var playAgain: Bool?
    @State private var comment = ""
    @State private var errorText: String?

    private let yesNoSkip: [(value: Bool?, title: String)] = [(true, "Yes"), (false, "No"), (nil, "Skip")]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            YardageHeader(title: "How was your visit?", subtitle: offer.course.displayName)
            Text(FeedbackLimits.privacyNote)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
                .accessibilityIdentifier("feedback.privacy")
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(text: "Booking and arrival")
                Text("Did you get a tee time that worked for you?")
                    .font(YardageBook.caption).foregroundStyle(YardageBook.quietInk)
                SegmentedButtons(label: "Got an acceptable tee time",
                                 options: AcceptableTimeAnswer.allCases.map { (value: $0, title: $0.displayName) }, selection: $acceptable)
                    .accessibilityIdentifier("feedback.acceptable")
                Text("Did you know the policies before you arrived?")
                    .font(YardageBook.caption).foregroundStyle(YardageBook.quietInk)
                SegmentedButtons(label: "Understood policies before arrival", options: yesNoSkip, selection: $understood)
                    .accessibilityIdentifier("feedback.understood")
                SwitchRow(title: "We used a cart", isOn: cartUsed, identifier: "feedback.cartUsed") {
                    cartUsed.toggle()
                    if !cartUsed { cartClear = nil }
                }
                if cartUsed {
                    Text("Were the cart rules clear?")
                        .font(YardageBook.caption).foregroundStyle(YardageBook.quietInk)
                    SegmentedButtons(label: "Cart rules were clear", options: yesNoSkip, selection: $cartClear)
                        .accessibilityIdentifier("feedback.cartClear")
                }
            }
            .sheetCard()
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(text: "Rate each part (1 to 5)")
                ForEach(FeedbackArea.allCases, id: \.self) { area in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(area.displayName).font(YardageBook.caption).foregroundStyle(YardageBook.quietInk)
                        SegmentedButtons(label: area.displayName, options: (1...5).map { (value: Optional($0), title: "\($0)") },
                                         selection: ratingBinding(area))
                            .accessibilityIdentifier("feedback.rating.\(area.rawValue)")
                    }
                }
            }
            .sheetCard()
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(text: "Pace and the future")
                Text("Compared with what you expected, the round was")
                    .font(YardageBook.caption).foregroundStyle(YardageBook.quietInk)
                ForEach(ActualPaceAnswer.allCases, id: \.self) { answer in
                    ChoiceRow(title: answer.displayName, isSelected: pace == answer, identifier: "feedback.pace.\(answer.rawValue)") {
                        pace = answer
                    }
                }
                Text("Would you play here again?")
                    .font(YardageBook.caption).foregroundStyle(YardageBook.quietInk)
                SegmentedButtons(label: "Would play again", options: yesNoSkip, selection: $playAgain)
                    .accessibilityIdentifier("feedback.playAgain")
                LabeledField(label: "Anything else? (up to 500 characters)", placeholder: "Optional", text: $comment, identifier: "feedback.comment")
            }
            .sheetCard()
            if let errorText {
                Text(errorText)
                    .font(YardageBook.text(.subheadline, weight: .semibold))
                    .foregroundStyle(YardageBook.now)
                    .accessibilityIdentifier("feedback.error")
            }
            Button("Save on this phone") { save() }
                .buttonStyle(.yardage(.primary, fillsWidth: true))
                .accessibilityIdentifier("feedback.save")
            Button("Skip for now") { close() }
                .buttonStyle(.yardage(.secondary, fillsWidth: true))
                .accessibilityIdentifier("feedback.skip")
        }
    }

    private func ratingBinding(_ area: FeedbackArea) -> Binding<Int?> {
        Binding(get: { ratings[area] ?? nil }, set: { ratings[area] = .some($0) })
    }

    private func save() {
        do {
            var chosen: [FeedbackArea: Int] = [:]
            for (area, value) in ratings { if let value { chosen[area] = value } }
            let item = try RoundFeedback(
                course: offer.course, playedOn: offer.playedOn, createdAt: Date(), reservationID: offer.reservationID,
                gotAcceptableTeeTime: acceptable, understoodPoliciesBeforeArrival: understood, cartUsed: cartUsed,
                cartRulesWereClear: cartUsed ? cartClear : nil, ratings: chosen, actualPaceVsExpected: pace,
                wouldPlayAgain: playAgain, comment: comment
            )
            session.mutateFeedback { $0.add(item) }
            close()
        } catch FeedbackError.commentTooLong(let count) {
            errorText = "Your comment is \(count) characters. The limit is \(FeedbackLimits.commentLimit)."
        } catch {
            errorText = "That could not be saved. Check your answers and try again."
        }
    }

    private func close() {
        session.feedbackOffer = nil
        session.inlineFlow = nil
    }
}

/// "I couldn't get a time": logs a booking try that did not work out.
struct BookingAttemptView: View {
    @Environment(GolferSession.self) private var session
    @State private var course: SpokaneCourse
    @State private var dateWanted = Date().addingTimeInterval(3 * 86_400)
    @State private var partySize = 2
    @State private var outcome: BookingAttemptOutcome = .couldNotFindTime
    @State private var note = ""
    @State private var errorText: String?

    init(defaultCourse: SpokaneCourse) {
        _course = State(initialValue: defaultCourse)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            YardageHeader(title: "Tell us how booking went", subtitle: "Kept on this phone only")
            Text(FeedbackLimits.privacyNote)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            VStack(alignment: .leading, spacing: 4) {
                CardTitle(text: "Course")
                ForEach(SpokaneCourse.allCases, id: \.self) { option in
                    ChoiceRow(title: option.displayName, isSelected: option == course, identifier: "attempt.course.\(option.rawValue)") {
                        course = option
                    }
                }
            }
            .sheetCard()
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(text: "What happened")
                ForEach(BookingAttemptOutcome.allCases, id: \.self) { option in
                    ChoiceRow(title: option.displayName, isSelected: option == outcome, identifier: "attempt.outcome.\(option.rawValue)") {
                        outcome = option
                    }
                }
                Text("Date you wanted")
                    .font(YardageBook.caption).foregroundStyle(YardageBook.quietInk)
                DatePicker("Date you wanted", selection: $dateWanted, displayedComponents: [.date])
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.timeZone, SpokaneTime.timeZone)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("attempt.date")
                Text("Players")
                    .font(YardageBook.caption).foregroundStyle(YardageBook.quietInk)
                SegmentedButtons(label: "Players", options: [(1, "1"), (2, "2"), (3, "3"), (4, "4")], selection: $partySize)
                    .accessibilityIdentifier("attempt.partySize")
                LabeledField(label: "Note (optional)", placeholder: "What did you try?", text: $note, identifier: "attempt.note")
            }
            .sheetCard()
            if let errorText {
                Text(errorText)
                    .font(YardageBook.text(.subheadline, weight: .semibold))
                    .foregroundStyle(YardageBook.now)
                    .accessibilityIdentifier("attempt.error")
            }
            Button("Save on this phone") { save() }
                .buttonStyle(.yardage(.primary, fillsWidth: true))
                .accessibilityIdentifier("attempt.save")
            Button("Close") { session.inlineFlow = nil }
                .buttonStyle(.yardage(.secondary, fillsWidth: true))
                .accessibilityIdentifier("attempt.close")
        }
    }

    private func save() {
        do {
            let attempt = try BookingAttempt(course: course, dateWanted: dateWanted, partySize: partySize, outcome: outcome, note: note, loggedAt: Date())
            session.mutateFeedback { $0.add(attempt) }
            session.inlineFlow = nil
        } catch FeedbackError.commentTooLong(let count) {
            errorText = "Your note is \(count) characters. The limit is \(FeedbackLimits.commentLimit)."
        } catch {
            errorText = "That could not be saved."
        }
    }
}
