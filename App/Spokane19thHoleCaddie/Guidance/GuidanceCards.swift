import SpokaneGolfCore
import SwiftUI

/// First-visit prep for a course the golfer has no logged round at.
struct FirstVisitCard: View {
    let course: SpokaneCourse
    var idPrefix = "firstVisit"

    var body: some View {
        let guide = FirstVisitGuide(course: course)
        VStack(alignment: .leading, spacing: 6) {
            CardTitle(text: "First time at \(course.displayName)?")
            ForEach(Array(guide.lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(idPrefix).card")
    }
}

/// What to know about the hole after the one on screen. Says so plainly when the course has no details for it.
struct NextHoleCard: View {
    let course: SpokaneCourse
    let afterHole: Int

    var body: some View {
        let guidance = NextHoleGuidance(course: course, afterHole: afterHole)
        VStack(alignment: .leading, spacing: 4) {
            CardTitle(text: guidance.title)
            ForEach(Array(guidance.lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(YardageBook.caption)
                    .foregroundStyle(guidance.state == .noDetails ? YardageBook.quietInk : YardageBook.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("play.nextHole.card")
    }
}

/// A compact pace read-out during a live round, with a place to note a delay the golfer was told about.
/// Information only. The clock ticks once a minute.
struct PaceCard: View {
    @Environment(GolferSession.self) private var session
    let round: LiveRound

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 60)) { context in
            let tracker = PaceTracker(roundStart: round.startedAt, notice: session.paceNotice)
            let status = tracker.status(currentHole: session.currentHole, holesCompleted: round.golferHolesPlayed, now: context.date)
            VStack(alignment: .leading, spacing: 6) {
                CardTitle(text: "Pace")
                Text(status.sentence)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("play.pace.sentence")
                Text("Time so far \(PaceTracker.durationText(status.elapsedMinutes)). Typical round \(PaceTracker.durationText(status.targetMinutes)) (\(CheckInGuidance.notPublishedLabel)).")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                HStack(spacing: 8) {
                    Text(delayText)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.ink)
                        .accessibilityIdentifier("play.pace.delay")
                    Spacer(minLength: 0)
                    Button("−5") { adjust(-5) }
                        .buttonStyle(.yardage(.secondary))
                        .accessibilityLabel("Reduce the delay by 5 minutes")
                        .accessibilityIdentifier("play.pace.delayMinus")
                    Button("+5") { adjust(5) }
                        .buttonStyle(.yardage(.secondary))
                        .accessibilityLabel("Add 5 minutes of delay")
                        .accessibilityIdentifier("play.pace.delayPlus")
                }
            }
            .sheetCard()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("play.pace.card")
        }
    }

    private var delayText: String {
        let minutes = session.paceNotice?.delayMinutes ?? 0
        return minutes == 0 ? "Told about a delay? Add it here." : "Told about a delay of \(minutes) minutes"
    }

    private func adjust(_ delta: Int) {
        let current = session.paceNotice?.delayMinutes ?? 0
        session.setPaceNotice(minutes: min(max(current + delta, 0), PaceNotice.allowedRange.upperBound))
    }
}

/// The Play tab's guidance block: pace and next hole during a round, first-visit prep before one.
struct PlayGuidanceCards: View {
    @Environment(AppSessionModel.self) private var model
    @Environment(GolferSession.self) private var session

    var body: some View {
        if let round = session.liveRound {
            PaceCard(round: round)
            NextHoleCard(course: round.course, afterHole: model.selectedHole)
        } else {
            if let offer = session.feedbackOffer { FeedbackOfferCard(offer: offer) }
            if FirstVisitGuide.isFirstVisit(course: model.selectedCourse, history: session.history) {
                FirstVisitCard(course: model.selectedCourse, idPrefix: "play.firstVisit")
            }
        }
    }
}
