import SwiftUI
import SpokaneGolfCore

/// The hole card on its own: header, hole picker, facts and notes in one scrolling column.
struct CaddieHoleCardView: View {
    var body: some View {
        ScrollView {
            CaddieHoleCardContent(showsHeader: true)
                .padding(16)
        }
        .scrollIndicators(.hidden)
    }
}

/// The hole card body, without a scroll view, so Play can place it under the Voice Caddie.
struct CaddieHoleCardContent: View {
    @Environment(AppSessionModel.self) private var model
    @Environment(CourseSurveyModel.self) private var surveys
    var showsHeader = true

    /// The generic par sketch steps aside once the real hole is on screen.
    private var surveyLoaded: Bool {
        if case .loaded = surveys.state(course: model.selectedCourse, hole: model.selectedHole) { return true }
        return false
    }

    var body: some View {
        let course = model.selectedCourse
        let hole = course.hole(model.selectedHole) ?? course.holes[0]

        VStack(alignment: .leading, spacing: 16) {
            if showsHeader {
                VStack(alignment: .leading, spacing: 6) {
                    YardageHeader(title: "The Caddie", subtitle: course.displayName)
                    if let par = hole.par, !surveyLoaded {
                        HoleIllustrationView(par: par)
                    }
                }
            } else if let par = hole.par, !surveyLoaded {
                HoleIllustrationView(par: par)
            }
            // The surveyed map and green, when the server has them (phase 8). Falls back to the sketch above
            // silently when offline, unsigned, or unsurveyed; explains itself for Competition Mode and budget.
            CourseSurveySectionView(course: course, hole: model.selectedHole)

            holeSelector(selected: hole.number)
            holeDetails(hole)
            caddieNotes(hole)

            if hole.needsCityConfirmation {
                Text(SpokaneCourse.pendingCityScorecardNote)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
            Text(SpokaneCourse.dataAttribution)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
    }

    private func holeSelector(selected: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Hole")
                .font(YardageBook.heading())
                .foregroundStyle(YardageBook.ink)
            // A non-lazy grid (3 rows of 6) so all 18 hole buttons always exist, even when scrolled out of view.
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(0..<3, id: \.self) { row in
                    GridRow {
                        ForEach(1...6, id: \.self) { column in
                            holeButton(row * 6 + column, selected: selected)
                        }
                    }
                }
            }
        }
    }

    private func holeButton(_ number: Int, selected: Int) -> some View {
        Button {
            model.selectHole(number)
        } label: {
            Text("\(number)")
                .font(.system(.body, weight: .semibold))
                .monospacedDigit()
                .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt)
                .frame(minWidth: DuoLayoutRules.minTouchTargetPt)
                .foregroundStyle(number == selected ? YardageBook.sheet : YardageBook.ink)
                .background(number == selected ? YardageBook.booked : YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Hole \(number)")
        .accessibilityAddTraits(number == selected ? .isSelected : [])
    }

    private func holeDetails(_ hole: HoleInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Hole \(hole.number)")
                .font(YardageBook.heading(.title3))
                .foregroundStyle(YardageBook.ink)
            HStack(spacing: 24) {
                fact("Par", hole.par.map(String.init) ?? "—")
                fact("Stroke index", hole.strokeIndex.map(String.init) ?? "—")
            }
            HStack(spacing: 24) {
                ForEach(Tee.allCases, id: \.self) { tee in
                    fact("\(tee.displayName) tee", hole.yards[tee].map { "\($0) yd" } ?? "—")
                }
            }
            let calc = model.playsLikeCalculator
            if model.competitionMode {
                Text(PlaysLikeCalculator.competitionModeNote)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("competition-mode-note")
            } else if let delta = calc.elevationDeltaFeet(for: hole), let adjust = calc.adjustment(for: hole) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 24) {
                        fact("Elevation", String(format: "%+.0f ft", delta))
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("elevation-row")
                        fact("Plays like", adjust == 0 ? "Even" : "\(adjust > 0 ? "+" : "")\(adjust) yd")
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("plays-like-row")
                    }
                    Text(PlaysLikeCalculator.elevationProvenance)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
            }
        }
        .sheetCard()
    }

    private func caddieNotes(_ hole: HoleInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Caddie notes · \(CaddieSampleNotes.sampleLabel)")
                .font(YardageBook.heading())
                .foregroundStyle(YardageBook.ink)
            Text("\(CaddieSampleNotes.pin(for: hole)) (\(CaddieSampleNotes.sampleLabel))")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.ink)
            Text("\(CaddieSampleNotes.clubTendency(for: hole)) (\(CaddieSampleNotes.sampleLabel))")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.quietInk)
        }
        .sheetCard()
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            Text(value)
                .font(.system(.title3, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(YardageBook.ink)
        }
    }
}
