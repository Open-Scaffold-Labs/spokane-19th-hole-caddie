import SpokaneGolfCore
import SwiftUI

/// Strokes Gained & Putting: total strokes gained against a chosen benchmark, the four-category diverging bars,
/// the putting breakdown and ball-striking rates. Matte paper and carbon ink; all figures use tabular digits.
struct StrokesGainedView: View {
    @Environment(GolferSession.self) private var session
    @Binding var previewSamples: Bool
    @State private var benchmark: StrokesGainedBenchmark?

    private var chosenBenchmark: StrokesGainedBenchmark { benchmark ?? session.defaultStrokesGainedBenchmark }

    private var showsSamples: Bool { previewSamples && !session.hasRealStrokesGainedData }

    private var rounds: [RoundPerformance] {
        showsSamples ? SampleStrokesGainedRounds.rounds : session.recordedPerformances
    }

    private var summary: RoundPerformanceSummary {
        StrokesGainedEngine.summary(rounds: rounds, benchmark: chosenBenchmark)
    }

    var body: some View {
        let summary = self.summary
        VStack(alignment: .leading, spacing: 16) {
            if summary.hasData {
                if showsSamples {
                    Text("\(SampleStrokesGainedRounds.sampleLabel) · 3 sample rounds at Downriver, Indian Canyon and Qualchan")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                        .accessibilityIdentifier("sg.sampleBanner")
                }
                totalCard(summary)
                benchmarkCard
                puttingCard(summary)
                ballStrikingCard(summary)
            } else {
                emptyCard
                benchmarkCard
            }
            if !session.hasRealStrokesGainedData {
                sampleToggle
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sg.root")
    }

    // MARK: Total and bars

    private func totalCard(_ s: RoundPerformanceSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "Strokes gained")
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(StrokesGainedEngine.formatSigned(s.sgTotalPerRound))
                    .font(YardageBook.heading(.largeTitle).monospacedDigit())
                    .foregroundStyle(YardageBook.ink)
                    .accessibilityIdentifier("sg.total")
                Text("per round vs \(chosenBenchmark.displayName)")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
            Text(roundsLine(s))
                .font(YardageBook.caption.monospacedDigit())
                .foregroundStyle(YardageBook.quietInk)
                .accessibilityIdentifier("sg.roundsLine")
            StrokesGainedBars(summary: s)
                .padding(.top, 4)
        }
        .sheetCard()
    }

    private func roundsLine(_ s: RoundPerformanceSummary) -> String {
        var line = "\(s.roundsCounted) \(s.roundsCounted == 1 ? "round" : "rounds") · \(s.holesCounted) holes"
        if s.includesLiveRound { line += " · includes the round in progress" }
        return line
    }

    // MARK: Benchmark

    private var benchmarkCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Compare with")
            HStack(spacing: 6) {
                ForEach(Self.benchmarkOrder) { option in
                    let selected = option == chosenBenchmark
                    Button {
                        benchmark = option
                    } label: {
                        Text(option.shortLabel)
                            .font(YardageBook.text(.subheadline, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(selected ? YardageBook.sheet : YardageBook.ink)
                            .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt)
                            .background(selected ? YardageBook.booked : YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? YardageBook.booked : YardageBook.hairline, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option == .tourPro ? "Tour pro" : (option == .scratch ? "Scratch" : "\(option.shortLabel) handicap"))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("sg.benchmark.\(option.rawValue)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("sg.benchmarkPicker")
        }
        .sheetCard()
    }

    static let benchmarkOrder: [StrokesGainedBenchmark] = [.scratch, .handicap5, .handicap10, .handicap15, .handicap20, .tourPro]

    // MARK: Putting

    private func puttingCard(_ s: RoundPerformanceSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "Putting breakdown")
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 6) {
                stat("Putts / round", StrokesGainedEngine.formatNumber(s.puttsPerRound), id: "sg.puttsPerRound")
                stat("Putts / GIR", StrokesGainedEngine.formatNumber(s.puttsPerGIR), id: "sg.puttsPerGIR")
                stat("SG: Putting", StrokesGainedEngine.formatSigned(s.sgPuttingPerRound), id: "sg.sgPutting")
                }
                HStack(alignment: .top, spacing: 6) {
                stat("1-putt", StrokesGainedEngine.formatPercent(s.onePuttRate), id: "sg.onePutt")
                stat("3-putt", StrokesGainedEngine.formatPercent(s.threePuttRate), id: "sg.threePutt")
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                }
            }
            Rectangle().fill(YardageBook.hairline).frame(height: 1)
            Text("First-putt make %")
                .font(YardageBook.text(.subheadline, weight: .semibold))
                .foregroundStyle(YardageBook.ink)
            HStack(alignment: .top, spacing: 6) {
                ForEach(s.puttBuckets) { bucket in
                    VStack(spacing: 3) {
                        Text(StrokesGainedEngine.formatPercent(bucket.makeRate))
                            .font(YardageBook.text(.headline, weight: .semibold).monospacedDigit())
                            .foregroundStyle(YardageBook.ink)
                        Text(bucket.bucket.displayName)
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                        Text("\(bucket.made)/\(bucket.attempts)")
                            .font(YardageBook.caption.monospacedDigit())
                            .foregroundStyle(YardageBook.quietInk)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("sg.bucket.\(bucket.bucket.rawValue)")
                }
            }
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sg.putting")
    }

    // MARK: Ball striking

    private func ballStrikingCard(_ s: RoundPerformanceSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "Ball-striking & scoring")
            HStack(alignment: .top, spacing: 6) {
                stat("Fairways", StrokesGainedEngine.formatPercent(s.fairwaysHitRate), id: "sg.fairways")
                stat("Greens in reg.", StrokesGainedEngine.formatPercent(s.girRate), id: "sg.gir")
                stat("Up & down", StrokesGainedEngine.formatPercent(s.scramblingRate), id: "sg.scrambling")
            }
            if session.competitionMode {
                Text("Focus area is hidden while Competition Mode is on.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("sg.focusHidden")
            } else if let focus = s.biggestOpportunity {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Focus area")
                        .font(YardageBook.text(.subheadline, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                    Text(focus)
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.ink)
                        .accessibilityIdentifier("sg.focus")
                }
            }
            Text("Strokes gained from score, putts, first-putt distance and fairway is estimated by category; the hole total is exact. Logging every shot gives the exact split.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
        .sheetCard()
    }

    private func stat(_ title: String, _ value: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(YardageBook.text(.title3, weight: .semibold).monospacedDigit())
                .foregroundStyle(YardageBook.ink)
            Text(title)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    // MARK: Empty state and samples

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardTitle(text: "Strokes gained")
            Text("No rounds with scores yet.")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.ink)
                .accessibilityIdentifier("sg.empty")
            Text("Play a round and, on each hole, add your putts, first-putt distance and fairway in Play › Score & Notes. Your strokes gained and putting stats build up here.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
        .sheetCard()
    }

    private var sampleToggle: some View {
        SwitchRow(
            title: "Preview sample rounds",
            subtitle: "Shows three fictional Spokane rounds so you can see the full analytics.",
            isOn: previewSamples,
            identifier: "sg.sampleToggle"
        ) {
            previewSamples.toggle()
        }
        .sheetCard()
    }
}

/// Four-row diverging horizontal bar chart, per round. Gains run right of the centre line, losses left.
struct StrokesGainedBars: View {
    let summary: RoundPerformanceSummary

    private var scale: Double {
        max(1.0, StrokesGainedCategory.allCases.map { abs(summary.perRound(for: $0)) }.max() ?? 1)
    }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(StrokesGainedCategory.allCases) { category in
                row(category)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sg.bars")
    }

    private func row(_ category: StrokesGainedCategory) -> some View {
        let value = summary.perRound(for: category)
        return HStack(spacing: 8) {
            Text(category.displayName)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.ink)
                .lineLimit(2)
                .frame(width: 92, alignment: .leading)
            GeometryReader { geo in
                let half = geo.size.width / 2
                let length = max(2, half * CGFloat(abs(value) / scale))
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(value >= 0 ? YardageBook.arrived : YardageBook.now)
                        .frame(width: length, height: 14)
                        .offset(x: value >= 0 ? half : half - length)
                    Rectangle()
                        .fill(YardageBook.ink)
                        .frame(width: 1)
                        .offset(x: half)
                }
                .frame(height: geo.size.height, alignment: .center)
            }
            .frame(height: 22)
            Text(StrokesGainedEngine.formatSigned(value))
                .font(YardageBook.text(.subheadline, weight: .semibold).monospacedDigit())
                .foregroundStyle(YardageBook.ink)
                .frame(width: 48, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(category.displayName) \(StrokesGainedEngine.formatSigned(value)) per round")
        .accessibilityIdentifier("sg.bar.\(category.rawValue)")
    }
}

/// Summary card at the top of My Bag. Tapping it opens the full Strokes Gained & Putting view in the same pane.
struct StrokesGainedSummaryCard: View {
    @Environment(GolferSession.self) private var session
    @Binding var previewSamples: Bool
    let open: () -> Void

    var body: some View {
        let showsSamples = previewSamples && !session.hasRealStrokesGainedData
        let rounds = showsSamples ? SampleStrokesGainedRounds.rounds : session.recordedPerformances
        let s = StrokesGainedEngine.summary(rounds: rounds, benchmark: session.defaultStrokesGainedBenchmark)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    CardTitle(text: "Strokes Gained & Putting")
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(YardageBook.quietInk)
                }
                if s.hasData {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(StrokesGainedEngine.formatSigned(s.sgTotalPerRound))
                            .font(YardageBook.heading(.title).monospacedDigit())
                            .foregroundStyle(YardageBook.ink)
                        Text("per round vs \(session.defaultStrokesGainedBenchmark.displayName)")
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                    }
                    HStack(spacing: 12) {
                        mini("Putting", StrokesGainedEngine.formatSigned(s.sgPuttingPerRound))
                        mini("Putts/rd", StrokesGainedEngine.formatNumber(s.puttsPerRound))
                        mini("GIR", StrokesGainedEngine.formatPercent(s.girRate))
                    }
                    if showsSamples {
                        Text(SampleStrokesGainedRounds.sampleLabel)
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                    }
                } else {
                    Text("Add putts, first-putt distance and fairway on each hole in Play to see strokes gained here.")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheetCard()
        .accessibilityIdentifier("bag.strokesGained")
    }

    private func mini(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(YardageBook.text(.headline, weight: .semibold).monospacedDigit())
                .foregroundStyle(YardageBook.ink)
            Text(title)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Full-pane Strokes Gained & Putting screen, shown inside My Bag (never a sheet, so nothing straddles the fold).
struct StrokesGainedScreen: View {
    @Binding var previewSamples: Bool
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button(action: close) {
                        Label("My Bag", systemImage: "chevron.left")
                            .frame(minHeight: DuoLayoutRules.minTouchTargetPt)
                    }
                    .buttonStyle(.yardage(.quiet))
                    .accessibilityIdentifier("sg.back")
                    Spacer(minLength: 0)
                }
                YardageHeader(title: "Strokes Gained & Putting", subtitle: "Where your strokes come from")
                StrokesGainedView(previewSamples: $previewSamples)
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .floatingTabBarClearance()
        .screenRoot("sg.screen")
    }
}
