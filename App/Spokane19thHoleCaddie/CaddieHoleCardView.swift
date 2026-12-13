import SwiftUI
import SpokaneGolfCore

struct CaddieHoleCardView: View {
    @Environment(AppSessionModel.self) private var model

    var body: some View {
        let course = model.selectedCourse
        let hole = course.hole(model.selectedHole) ?? course.holes[0]

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    YardageHeader(title: "The Caddie", subtitle: course.displayName)
                    if let par = hole.par {
                        HoleIllustrationView(par: par)
                    }
                }

                CaddieModeSwitcher()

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
            .padding(16)
        }
        .scrollIndicators(.hidden)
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
            competitionToggle
        }
        .sheetCard()
    }

    /// Rules-of-Golf competition mode. A button with a switch look, so the whole 44 pt row is the touch target.
    private var competitionToggle: some View {
        let isOn = model.competitionMode
        return Button {
            model.setCompetitionMode(!isOn)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Competition Mode")
                        .font(.system(.subheadline, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                    Text("Hides elevation help for tournament play")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
                Spacer(minLength: 8)
                Capsule()
                    .fill(isOn ? YardageBook.ink : YardageBook.sheet)
                    .overlay(Capsule().stroke(YardageBook.hairline, lineWidth: 1))
                    .frame(width: 44, height: 26)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle()
                            .fill(isOn ? YardageBook.sheet : YardageBook.quietInk)
                            .frame(width: 20, height: 20)
                            .padding(3)
                    }
            }
            .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Competition Mode")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("competition-mode-toggle")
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
