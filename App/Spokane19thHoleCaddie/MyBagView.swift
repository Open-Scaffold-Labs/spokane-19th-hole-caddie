import SpokaneGolfCore
import SwiftUI

/// My Bag: club editor with logged averages, miss tendency, the shot log, round history and a way into Swing Coach.
struct MyBagView: View {
    @Environment(AppSessionModel.self) private var model
    @Environment(GolferSession.self) private var session

    var body: some View {
        if session.showsStrokesGainedDetail {
            StrokesGainedScreen(
                previewSamples: Binding(
                    get: { session.previewSampleStrokesGainedRounds },
                    set: { session.previewSampleStrokesGainedRounds = $0 }
                ),
                close: { session.showsStrokesGainedDetail = false }
            )
        } else {
            bagContent
        }
    }

    private var bagContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                YardageHeader(title: "My Bag", subtitle: "\(session.profile.bag.count) clubs · typical miss \(session.profile.typicalMiss.displayName.lowercased())")
                StrokesGainedSummaryCard(
                    previewSamples: Binding(
                        get: { session.previewSampleStrokesGainedRounds },
                        set: { session.previewSampleStrokesGainedRounds = $0 }
                    ),
                    open: { session.showsStrokesGainedDetail = true }
                )
                tendencyCard
                VStack(alignment: .leading, spacing: 8) {
                    CardTitle(text: "Clubs")
                    BagEditorView(idPrefix: "bag", showsLoggedAverages: true)
                }
                .sheetCard()
                shotLog
                history
                swingHistoryCard
                Button {
                    session.showSwing()
                } label: {
                    Label("Try Swing Coach", systemImage: "figure.golf")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.yardage(.secondary, fillsWidth: true))
                .accessibilityIdentifier("bag.swingCoach")
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .floatingTabBarClearance()
        .screenRoot("bag.root")
    }

    // MARK: Swing history

    /// Count and newest score of the swings saved on this phone. Hidden while Competition Mode is on, like Swing Coach.
    private var swingHistoryCard: some View {
        let rows = model.swingCoach.history
        return VStack(alignment: .leading, spacing: 6) {
            CardTitle(text: "Swing history")
            if session.competitionMode {
                Text("Swing history is hidden while Competition Mode is on.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("bag.swingHistoryHidden")
            } else if let newest = rows.first {
                Text("\(rows.count) saved \(rows.count == 1 ? "swing" : "swings") · newest score \(newest.score)")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.ink)
                    .accessibilityIdentifier("bag.swingHistorySummary")
                Text("Saved on this phone only.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                Button {
                    session.showSwing()
                } label: {
                    Text("Open swing history")
                        .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt)
                }
                .buttonStyle(.yardage(.secondary, fillsWidth: true))
                .accessibilityIdentifier("bag.swingHistoryOpen")
            } else {
                Text("No saved swings yet. Import a swing video in Swing Coach and its readings are kept here, on this phone.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("bag.swingHistoryEmpty")
            }
        }
        .sheetCard()
        .task { await model.swingCoach.refreshHistory() }
    }

    // MARK: Tendencies

    private var tendencyCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardTitle(text: "Miss tendency")
            if session.competitionMode {
                Text("Tendencies are hidden while Competition Mode is on. Shots are still logged.")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("bag.tendenciesHidden")
            } else {
                Text("You say you miss \(session.profile.typicalMiss.displayName.lowercased()).")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.ink)
                let lines = session.tendencies.summaryLines(competitionMode: false)
                if lines.isEmpty {
                    Text("Log shots by voice or text and your own averages show up here.")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                        .accessibilityIdentifier("bag.noTendencies")
                } else {
                    ForEach(lines, id: \.self) { line in
                        Text(line)
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                    }
                }
            }
        }
        .sheetCard()
    }

    // MARK: Shot log

    private var shotLog: some View {
        let shots = Array(session.activeShots.suffix(15).reversed())
        return VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Shot log")
            if shots.isEmpty {
                Text("No shots logged yet. Try the Voice Caddie on the Play tab.")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("bag.noShots")
            } else {
                ForEach(shots, id: \.entry.id) { item in
                    HStack(alignment: .firstTextBaseline) {
                        Text("Hole \(item.shot.hole)")
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                            .frame(width: 56, alignment: .leading)
                        Text(item.shot.summary.isEmpty ? "Shot" : item.shot.summary)
                            .font(YardageBook.body)
                            .foregroundStyle(YardageBook.ink)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("bag.shot")
                }
                Button("Undo last entry") { _ = session.undoLast() }
                    .buttonStyle(.yardage(.quiet))
                    .accessibilityIdentifier("bag.undoLast")
            }
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bag.shotLog")
    }

    // MARK: History

    private var history: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Round history")
            if session.history.isEmpty {
                Text("Finished rounds show up here.")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("bag.noHistory")
            } else {
                ForEach(session.history) { summary in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary.line)
                            .font(YardageBook.body)
                            .foregroundStyle(YardageBook.ink)
                        Text(summary.endedAt.formatted(date: .abbreviated, time: .omitted))
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .sheetCard()
    }
}
