import SpokaneGolfCore
import SwiftUI

/// My Bag: club editor with logged averages, miss tendency, the shot log, round history and a way into Swing Coach.
struct MyBagView: View {
    @Environment(AppSessionModel.self) private var model
    @Environment(GolferSession.self) private var session

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                YardageHeader(title: "My Bag", subtitle: "\(session.profile.bag.count) clubs · typical miss \(session.profile.typicalMiss.displayName.lowercased())")
                tendencyCard
                VStack(alignment: .leading, spacing: 8) {
                    CardTitle(text: "Clubs")
                    BagEditorView(idPrefix: "bag", showsLoggedAverages: true)
                }
                .sheetCard()
                shotLog
                history
                Button {
                    model.selectCaddieMode(.swingCoach)
                    session.selectedTab = .play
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
