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
                    Text("Illustration · not a GPS map")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }

                holeSelector(selected: hole.number)
                holeDetails(hole)
                caddieNotes(hole)

                Text(SpokaneCourse.sampleDataLabel)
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: DuoLayoutRules.minTouchTargetPt), spacing: 6)], spacing: 6) {
                ForEach(ScoreRules.holeRange, id: \.self) { number in
                    Button {
                        model.selectHole(number)
                    } label: {
                        Text("\(number)")
                            .font(.system(.body, weight: .semibold))
                            .monospacedDigit()
                            .frame(minWidth: DuoLayoutRules.minTouchTargetPt, minHeight: DuoLayoutRules.minTouchTargetPt)
                            .foregroundStyle(number == selected ? YardageBook.sheet : YardageBook.ink)
                            .background(number == selected ? YardageBook.booked : YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hole \(number)")
                    .accessibilityAddTraits(number == selected ? .isSelected : [])
                }
            }
        }
    }

    private func holeDetails(_ hole: HoleInfo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Hole \(hole.number)")
                .font(YardageBook.heading(.title3))
                .foregroundStyle(YardageBook.ink)
            HStack(spacing: 24) {
                fact("Par", "\(hole.par)")
                fact("Stroke index", "\(hole.strokeIndex)")
            }
            HStack(spacing: 24) {
                ForEach(Tee.allCases, id: \.self) { tee in
                    fact("\(tee.displayName) tee", "\(hole.yards[tee] ?? 0) yd")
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
