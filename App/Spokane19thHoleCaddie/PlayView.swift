import SpokaneGolfCore
import SwiftUI

/// The Play tab, the on-course caddie only: course and hole, front/center/back yardages, "I'm at my ball", the Voice
/// Caddie, Competition Mode and the hole card. Swing Coach has its own tab.
struct PlayView: View {
    @Environment(AppSessionModel.self) private var model
    @Environment(GolferSession.self) private var session

    var body: some View {
        ScrollViewReader { scroller in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                YardageHeader(title: "Play", subtitle: "\(model.selectedCourse.displayName) · Hole \(model.selectedHole)")
                roundCard
                yardageCard
                VStack(alignment: .leading, spacing: 10) {
                    CompetitionModeRow()
                    if !session.competitionMode, let suggestion = session.clubSuggestion {
                        HStack(spacing: 8) {
                            Image(systemName: "lightbulb")
                                .foregroundStyle(YardageBook.booked)
                                .accessibilityHidden(true)
                            Text(suggestionLine(suggestion))
                                .font(YardageBook.body)
                                .foregroundStyle(YardageBook.ink)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("play.clubSuggestion")
                    }
                }
                .sheetCard()
                VoiceCaddieBar()
                CaddieHoleCardContent(showsHeader: false)
                    .id(Self.holeCardAnchor)
                PlayGuidanceCards()
            }
            .padding(16)
        }
        #if DEBUG
        // Screenshot runs only (SPOKANE_LAUNCH_SCROLL=hole or green): open Play already scrolled to the hole card.
        .task {
            let target = ProcessInfo.processInfo.environment["SPOKANE_LAUNCH_SCROLL"]
            guard target == "hole" || target == "green" else { return }
            try? await Task.sleep(for: .milliseconds(target == "green" ? 1500 : 600))
            scroller.scrollTo(target == "green" ? CourseSurveySectionView.greenCardAnchor : Self.holeCardAnchor, anchor: .top)
        }
        #endif
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .floatingTabBarClearance()
        .screenRoot("play.root")
    }

    private static let holeCardAnchor = "play.holeCard"

    /// "Smooth 7 iron from your logged shots", or "Smooth 7 iron. Estimated for your handicap." for a default distance.
    private func suggestionLine(_ suggestion: ClubTendencies.Recommendation) -> String {
        let club = suggestion.club.displayName.lowercased()
        return suggestion.basis == .estimatedForHandicap
            ? "Smooth \(club). \(suggestion.basis.label)."
            : "Smooth \(club) \(suggestion.basis.label)"
    }

    // MARK: Round

    private var roundCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let round = session.liveRound {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Round in progress")
                            .font(YardageBook.text(.subheadline, weight: .semibold))
                            .foregroundStyle(YardageBook.ink)
                        Text("\(round.course.displayName) · \(round.golferHolesPlayed) \(round.golferHolesPlayed == 1 ? "hole" : "holes") scored")
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                    }
                    Spacer(minLength: 0)
                    Button("End round") { session.requestEndRound() }
                        .buttonStyle(.yardage(.secondary))
                        .accessibilityIdentifier("play.endRound")
                }
                if session.isConfirmingEndRound {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("End and lock this round?")
                            .font(YardageBook.text(.subheadline, weight: .semibold))
                            .foregroundStyle(YardageBook.ink)
                        Text("Your full scorecard and games stay in round history. Scores cannot be changed after this.")
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                        HStack(spacing: 8) {
                            Button("End round") { session.confirmEndRound() }
                                .buttonStyle(.yardage(.destructive))
                                .accessibilityIdentifier("play.confirmEndRound")
                            Button("Keep playing") { session.cancelEndRound() }
                                .buttonStyle(.yardage(.secondary))
                                .accessibilityIdentifier("play.keepPlaying")
                        }
                    }
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Rectangle().fill(YardageBook.now).frame(width: 3) }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("play.endRoundConfirmation")
                }
            } else {
                SpokaneCoursePicker()
                Button("Start round at \(model.selectedCourse.displayName)") { session.startRound(course: model.selectedCourse) }
                    .buttonStyle(.yardage(.primary, fillsWidth: true))
                    .accessibilityIdentifier("play.startRound")
            }
        }
        .sheetCard()
    }

    // MARK: Yardages

    private var yardageCard: some View {
        let distances = session.displayedDistances
        return VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "Yardages to the green")
            if let distances {
                HStack(spacing: 24) {
                    yardage("Front", distances.front, id: "play.front")
                    yardage("Center", distances.center, id: "play.center")
                    yardage("Back", distances.back, id: "play.back")
                }
            } else {
                Text("No mapped green for this hole yet.")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("play.noYardage")
            }
            if let note = session.displayedDistanceNote {
                Text(note)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("play.yardageNote")
            }
            Button {
                Task {
                    let reply = await session.measureDistance()
                    session.voice.present(reply: reply)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "location")
                    Text(session.isMeasuring ? "Finding you…" : "I'm at my ball")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.yardage(.primary, fillsWidth: true))
            .disabled(session.isMeasuring)
            .accessibilityIdentifier("play.atMyBall")
            Text("Your location is used on this phone to measure yards. It is never sent anywhere.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
        .sheetCard()
    }

    private func yardage(_ label: String, _ value: Int, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            Text("\(value)")
                .font(YardageBook.text(.title, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(YardageBook.ink)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) \(value) yards")
        .accessibilityIdentifier(id)
    }
}
