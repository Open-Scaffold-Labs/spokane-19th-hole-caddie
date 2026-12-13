import Foundation
import SpokaneGolfCore

/// A full-pane form shown on Home in place of the page. Held by GolferSession so fold and unfold never lose it.
enum InlineFlow: Equatable {
    /// nil id = a new tee time.
    case teeTimeEditor(id: String?)
    case feedback(FeedbackOffer)
    case bookingAttempt
}

/// A visit the golfer can say something about.
struct FeedbackOffer: Equatable {
    let course: SpokaneCourse
    let playedOn: Date
    let reservationID: String?
}
