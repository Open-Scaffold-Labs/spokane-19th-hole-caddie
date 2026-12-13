import SpokaneGolfCore
import SwiftUI

/// Renders the open `InlineFlow` in place of the Home page.
struct InlineFlowView: View {
    @Environment(GolferSession.self) private var session
    let flow: InlineFlow

    var body: some View {
        switch flow {
        case let .teeTimeEditor(id):
            MyTeeTimeEditorView(reservationID: id, existing: id.flatMap { session.teeTimes.reservation(id: $0) }, defaultCourse: session.homeCourse)
        case let .feedback(offer):
            FeedbackView(offer: offer)
        case .bookingAttempt:
            BookingAttemptView(defaultCourse: session.homeCourse)
        }
    }
}

/// Everything v0.3 adds to Home, below the round card: tee time, the course "Before you go" reminders (with first-visit
/// prep for a new course), the feedback offer and the "Tell us how booking went" link.
struct HomeGolferExtras: View {
    @Environment(GolferSession.self) private var session

    var body: some View {
        let course = session.homeCourse
        MyTeeTimeCard()
        if let offer = session.feedbackOffer { FeedbackOfferCard(offer: offer) }
        if !session.isRoundActive {
            CoursePolicyCard(course: course, idPrefix: "home.policy")
            if FirstVisitGuide.isFirstVisit(course: course, history: session.history) {
                FirstVisitCard(course: course, idPrefix: "home.firstVisit")
            }
        }
        Button("Tell us how booking went") {
            session.inlineFlow = .bookingAttempt
            session.selectedTab = .home
        }
        .buttonStyle(.yardage(.secondary, fillsWidth: true))
        .accessibilityIdentifier("home.bookingFeedback")
    }
}
