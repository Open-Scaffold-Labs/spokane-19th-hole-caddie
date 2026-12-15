import SpokaneGolfCore
import SwiftUI

enum NineteenthMode: Hashable {
    case myRound, shared, sample
}

/// The 19th Hole tab: the golfer's own games and tab for the live round, the shared outing with friends (in builds
/// that talk to a server), plus the fictional sample rounds from v1.
struct NineteenthHoleHubView: View {
    @Environment(AppSessionModel.self) private var model
    @Environment(GolferSession.self) private var session
    @Environment(SharedOutingModel.self) private var shared

    var body: some View {
        @Bindable var session = session
        // The Shared tab only exists when this build can reach a server; the shipped local app never shows it.
        let tabs: [(NineteenthMode, String)] = shared.isAvailable
            ? [(.myRound, "My round"), (.shared, "Shared"), (.sample, "Sample rounds")]
            : [(.myRound, "My round"), (.sample, "Sample rounds")]
        VStack(spacing: 0) {
            UnderlineTabs(
                label: "19th Hole view",
                options: tabs,
                selection: $session.nineteenthMode
            )
            .padding(.horizontal, 16)
            .padding(.top, 8)
            switch session.nineteenthMode {
            case .myRound:
                MyRoundGamesView()
            case .shared:
                if shared.isAvailable {
                    SharedOutingView()
                } else {
                    MyRoundGamesView()
                }
            case .sample:
                VStack(alignment: .leading, spacing: 4) {
                    SpokaneCoursePicker()
                    Text(model.activeRound.map { "\($0.title) · \(Round.sampleLabel)" } ?? "No sample round for this course")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                NineteenthHoleView()
            }
        }
        .screenRoot("nineteenth.root")
    }
}

/// Games hub, quick hole scoring shared with Voice Caddie, live leaderboard, outing code and settle the tab.
struct MyRoundGamesView: View {
    @Environment(AppSessionModel.self) private var model
    @Environment(GolferSession.self) private var session
    @State private var newPlayerName = ""
    @State private var outingEntry = ""
    @State private var playerPendingRemovalID: String?
    @State private var playerPendingRemovalName = ""
    @State private var scorePendingClearID: String?
    @State private var scorePendingClearName = ""
    @State private var scorePendingClearHole: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                YardageHeader(title: "The 19th Hole", subtitle: session.liveRound?.course.displayName ?? "Games, scores and the tab")
                if let round = session.liveRound {
                    playersCard(round)
                    scoringCard(round)
                    gamesCard(round)
                    leaderboardCard(round)
                    settleCard(round)
                    outingCard(round)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        CardTitle(text: "No round in progress")
                        Text("Start a round to add players, keep score, play a game and settle the tab.")
                            .font(YardageBook.body)
                            .foregroundStyle(YardageBook.quietInk)
                        Button("Start round at \(session.homeCourse.displayName)") { session.startRound(course: session.homeCourse) }
                            .buttonStyle(.yardage(.primary, fillsWidth: true))
                            .accessibilityIdentifier("nineteenth.startRound")
                    }
                    .sheetCard()
                    gamesPreview
                }
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .floatingTabBarClearance()
        .accessibilityIdentifier("nineteenth.myRound")
    }

    // MARK: Players

    private func playersCard(_ round: LiveRound) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Players")
            ForEach(round.players) { player in
                HStack {
                    Text(player.name)
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.ink)
                    Spacer(minLength: 0)
                    if player.id != LiveRound.golferID {
                        IconButton(systemName: "xmark", label: "Remove \(player.name)", identifier: "nineteenth.removePlayer.\(player.id)") {
                            playerPendingRemovalID = player.id
                            playerPendingRemovalName = player.name
                        }
                    } else {
                        Text("You")
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                    }
                }
            }
            if let id = playerPendingRemovalID {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Remove \(playerPendingRemovalName)?")
                        .font(YardageBook.text(.subheadline, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                    Text("Their scores and any Wolf picks with them are removed, and the tab is recalculated.")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                    HStack(spacing: 8) {
                        Button("Remove player") {
                            session.mutateRound { $0.removePlayer(id: id) }
                            playerPendingRemovalID = nil
                            playerPendingRemovalName = ""
                        }
                        .buttonStyle(.yardage(.destructive))
                        .accessibilityIdentifier("nineteenth.confirmRemovePlayer")
                        Button("Keep player") {
                            playerPendingRemovalID = nil
                            playerPendingRemovalName = ""
                        }
                        .buttonStyle(.yardage(.secondary))
                        .accessibilityIdentifier("nineteenth.keepPlayer")
                    }
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(YardageBook.now).frame(width: 3) }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("nineteenth.removePlayerConfirmation")
            }
            if round.canAddPlayer {
                HStack(spacing: 8) {
                    TextField("Add a player", text: $newPlayerName)
                        .font(YardageBook.body)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .frame(minHeight: DuoLayoutRules.minTouchTargetPt)
                        .background(YardageBook.paper, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                        .accessibilityIdentifier("nineteenth.addPlayerName")
                    Button("Add") {
                        let name = newPlayerName
                        newPlayerName = ""
                        session.mutateRound { $0.addPlayer(name: name) }
                    }
                    .buttonStyle(.yardage(.secondary))
                    .disabled(newPlayerName.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("nineteenth.addPlayer")
                }
            }
        }
        .sheetCard()
    }

    // MARK: Scoring

    private func scoringCard(_ round: LiveRound) -> some View {
        let hole = model.selectedHole
        let par = round.course.hole(hole)?.par
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                IconButton(systemName: "chevron.left", label: "Previous hole", enabled: hole > ScoreRules.holeRange.lowerBound, identifier: "nineteenth.prevHole") {
                    session.selectHole(hole - 1)
                }
                Spacer(minLength: 0)
                Text("Hole \(hole) · Par \(par.map(String.init) ?? "—")")
                    .font(YardageBook.heading())
                    .foregroundStyle(YardageBook.ink)
                    .accessibilityIdentifier("nineteenth.holeTitle")
                Spacer(minLength: 0)
                IconButton(systemName: "chevron.right", label: "Next hole", enabled: hole < ScoreRules.holeRange.upperBound, identifier: "nineteenth.nextHole") {
                    session.selectHole(hole + 1)
                }
            }
            ForEach(round.players) { player in
                let strokes = round.score(player: player.id, hole: hole)
                HStack(spacing: 6) {
                    Text(player.name)
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                    Spacer(minLength: 0)
                    IconButton(systemName: "minus", label: "Fewer strokes for \(player.name)", enabled: (strokes ?? 0) > ScoreRules.strokeRange.lowerBound, identifier: "nineteenth.score.\(player.id).less") {
                        session.adjustScore(player: player.id, hole: hole, delta: -1)
                    }
                    Text(strokes.map(String.init) ?? "–")
                        .font(.system(.title3, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(YardageBook.ink)
                        .frame(minWidth: 32)
                        .accessibilityLabel(strokes.map { "\($0) strokes" } ?? "No score")
                        .accessibilityIdentifier("nineteenth.score.\(player.id).value")
                    IconButton(systemName: "plus", label: "More strokes for \(player.name)", enabled: (strokes ?? 0) < ScoreRules.strokeRange.upperBound, identifier: "nineteenth.score.\(player.id).more") {
                        session.adjustScore(player: player.id, hole: hole, delta: 1)
                    }
                    if player.id != LiveRound.golferID {
                        IconButton(systemName: "xmark", label: "Clear \(player.name)'s score", enabled: strokes != nil, identifier: "nineteenth.score.\(player.id).clear") {
                            scorePendingClearID = player.id
                            scorePendingClearName = player.name
                            scorePendingClearHole = hole
                        }
                    }
                }
            }
            if let id = scorePendingClearID, let pendingHole = scorePendingClearHole {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Clear \(scorePendingClearName)'s hole \(pendingHole) score?")
                        .font(YardageBook.text(.subheadline, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                    Text("The hole goes back to no score and the games recalculate.")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                    HStack(spacing: 8) {
                        Button("Clear score") {
                            session.clearScore(player: id, hole: pendingHole)
                            scorePendingClearID = nil
                            scorePendingClearName = ""
                            scorePendingClearHole = nil
                        }
                        .buttonStyle(.yardage(.destructive))
                        .accessibilityIdentifier("nineteenth.confirmClearScore")
                        Button("Keep score") {
                            scorePendingClearID = nil
                            scorePendingClearName = ""
                            scorePendingClearHole = nil
                        }
                        .buttonStyle(.yardage(.secondary))
                        .accessibilityIdentifier("nineteenth.keepScore")
                    }
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(YardageBook.now).frame(width: 3) }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("nineteenth.clearScoreConfirmation")
            }
            Text("Your score here and your voice scores share one history, so Undo works on both.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
        .sheetCard()
    }

    // MARK: Games

    private var gamesPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Games")
            ForEach(GameKind.allCases) { kind in
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.displayName + (session.profile.favoriteGames.contains { $0.kind == kind } ? " · favorite" : ""))
                        .font(YardageBook.text(.subheadline, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                    Text(kind.summary)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
            }
        }
        .sheetCard()
    }

    private func gamesCard(_ round: LiveRound) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(text: "Games")
            Text("Friendly games, tallied in whole dollars and cents. No payments are made in this app.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            ForEach(GameKind.allCases) { kind in
                gameBlock(kind, round: round)
                if kind != GameKind.allCases.last { Divider() }
            }
        }
        .sheetCard()
    }

    private func gameBlock(_ kind: GameKind, round: LiveRound) -> some View {
        let setup = round.games.first { $0.kind == kind }
        let isFavorite = session.profile.favoriteGames.contains { $0.kind == kind }
        return VStack(alignment: .leading, spacing: 8) {
            SwitchRow(
                title: kind.displayName + (isFavorite ? " · favorite" : ""),
                subtitle: kind.summary,
                isOn: setup != nil,
                identifier: "nineteenth.game.\(kind.rawValue)"
            ) {
                let stake = session.profile.favoriteGames.first { $0.kind == kind }?.stakeCents
                session.mutateRound { $0.setGame(GameSetup(kind: kind, stakeCents: stake), on: setup == nil) }
            }
            if let setup {
                stakeRow(setup)
                basisLabel(round, kind: kind)
                if kind == .nassau { nassauControls(setup, round: round) }
                if kind == .wolf { wolfControls(round) }
                let outcome = round.outcome(for: setup)
                if let message = outcome.message {
                    Text(message)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.now)
                        .accessibilityIdentifier("nineteenth.message.\(kind.rawValue)")
                }
                if let summary = outcome.summary { summaryView(summary, kind: kind) }
            }
        }
    }

    /// Every money-moving block says how it is scored: gross until the official stroke indexes are in, and how many
    /// handicap strokes are waiting.
    private func basisLabel(_ round: LiveRound, kind: GameKind) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(round.scoringBasisLabel)
                .font(YardageBook.text(.footnote, weight: .semibold))
                .foregroundStyle(YardageBook.ink)
                .accessibilityIdentifier("nineteenth.basis.\(kind.rawValue)")
            if let pending = round.pendingStrokesLine {
                Text(pending)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("nineteenth.pending.\(kind.rawValue)")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func stakeRow(_ setup: GameSetup) -> some View {
        let step = setup.kind == .wolf ? 25 : 100
        return HStack(spacing: 8) {
            Text(setup.kind == .wolf ? "Per point" : (setup.kind == .skins ? "Per skin" : (setup.kind == .nassau ? "Per bet" : "Stake")))
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            Spacer(minLength: 0)
            IconButton(systemName: "minus", label: "Lower \(setup.kind.displayName) stake", enabled: setup.stakeCents > 0, identifier: "nineteenth.stake.\(setup.kind.rawValue).less") {
                session.mutateRound { $0.setStake(setup.stakeCents - step, for: setup.kind) }
            }
            Text(centsToDollarsString(setup.stakeCents))
                .font(YardageBook.text(.body, weight: .semibold))
                .monospacedDigit()
                .frame(minWidth: 64)
                .accessibilityIdentifier("nineteenth.stake.\(setup.kind.rawValue).value")
            IconButton(systemName: "plus", label: "Raise \(setup.kind.displayName) stake", enabled: setup.stakeCents < StakeRules.maxCents, identifier: "nineteenth.stake.\(setup.kind.rawValue).more") {
                session.mutateRound { $0.setStake(setup.stakeCents + step, for: setup.kind) }
            }
        }
    }

    private func nassauControls(_ setup: GameSetup, round: LiveRound) -> some View {
        let modeBinding = Binding<Int>(
            get: {
                switch setup.pressMode {
                case .off: return 0
                case .manual: return 1
                case .auto: return 2
                }
            },
            set: { value in
                let mode: NassauPressMode = value == 0 ? .off : (value == 1 ? .manual : .auto(downBy: 2))
                session.mutateRound { $0.setGame(GameSetup(kind: .nassau, stakeCents: setup.stakeCents, pressMode: mode), on: true) }
            }
        )
        let hole = model.selectedHole
        return VStack(alignment: .leading, spacing: 6) {
            SegmentedButtons(label: "Presses", options: [(0, "No presses"), (1, "Manual"), (2, "Auto at 2 down")], selection: modeBinding)
            if setup.pressMode == .manual {
                HStack(spacing: 8) {
                    Button("Press from hole \(hole)") {
                        session.mutateRound { $0.addManualPress(startHole: hole, segment: hole <= 9 ? .front : .back) }
                    }
                    .buttonStyle(.yardage(.secondary))
                    .accessibilityIdentifier("nineteenth.nassau.press")
                    if !round.manualPresses.isEmpty {
                        Button("Remove last press") { session.mutateRound { $0.removeLastManualPress() } }
                            .buttonStyle(.yardage(.quiet))
                            .accessibilityIdentifier("nineteenth.nassau.unpress")
                    }
                }
                Text("\(round.manualPresses.count) \(round.manualPresses.count == 1 ? "press" : "presses") called")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
        }
    }

    private func wolfControls(_ round: LiveRound) -> some View {
        let hole = model.selectedHole
        guard round.players.count >= 4, let config = try? WolfConfig(playerIDs: round.players.map(\.id), stakeCentsPerPoint: 100) else {
            return AnyView(EmptyView())
        }
        let wolfID = config.wolf(for: hole)
        let wolfName = round.names[wolfID] ?? wolfID
        let decision = round.wolfDecisions[hole]
        return AnyView(
            VStack(alignment: .leading, spacing: 6) {
                Text("Hole \(hole): \(wolfName) is the wolf")
                    .font(YardageBook.text(.subheadline, weight: .semibold))
                    .foregroundStyle(YardageBook.ink)
                    .accessibilityIdentifier("nineteenth.wolf.who")
                ForEach(round.players.filter { $0.id != wolfID }) { player in
                    ChoiceRow(
                        title: "Partner with \(player.name)", detail: nil,
                        isSelected: decision == .partner(player.id), identifier: "nineteenth.wolf.partner.\(player.id)"
                    ) {
                        session.mutateRound { $0.wolfDecisions[hole] = .partner(player.id) }
                    }
                }
                ChoiceRow(title: "Lone wolf", detail: "Win 3 points, lose 1 to each other player.", isSelected: decision == .loneWolf, identifier: "nineteenth.wolf.lone") {
                    session.mutateRound { $0.wolfDecisions[hole] = .loneWolf }
                }
                ChoiceRow(title: "Blind lone wolf", detail: "Called before the tee shots. Points double.", isSelected: decision == .blindLoneWolf, identifier: "nineteenth.wolf.blind") {
                    session.mutateRound { $0.wolfDecisions[hole] = .blindLoneWolf }
                }
            }
        )
    }

    private func summaryView(_ summary: LiveGameSummary, kind: GameKind) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(summary.headline)
                .font(YardageBook.text(.subheadline, weight: .semibold))
                .foregroundStyle(YardageBook.ink)
            ForEach(summary.rows) { row in
                HStack {
                    Text("\(row.isTied ? "T" : "")\(row.rank)")
                        .monospacedDigit()
                        .foregroundStyle(YardageBook.quietInk)
                        .frame(width: 28, alignment: .leading)
                    Text(row.displayName)
                    Spacer(minLength: 0)
                    Text(row.primaryText)
                        .monospacedDigit()
                        .fontWeight(.semibold)
                    Text(centsToDollarsString(summary.netCents[row.playerID] ?? 0))
                        .monospacedDigit()
                        .foregroundStyle(YardageBook.quietInk)
                        .frame(minWidth: 70, alignment: .trailing)
                }
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.ink)
            }
            Text(summary.isSettled ? "Final" : "In progress. Only finished or clinched bets move money.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nineteenth.summary.\(kind.rawValue)")
    }

    // MARK: Leaderboard and tab

    private func leaderboardCard(_ round: LiveRound) -> some View {
        let entries = round.leaderboard()
        return VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Live leaderboard")
            Text("Gross strokes against par. \(ScoringBasis.pendingExplanation).")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(entries) { entry in
                    GridRow {
                        Text("\(entry.isTied ? "T" : "")\(entry.rank)")
                            .monospacedDigit()
                            .foregroundStyle(YardageBook.quietInk)
                            .gridColumnAlignment(.leading)
                        Text(entry.name)
                            .gridColumnAlignment(.leading)
                        Text("Thru \(entry.thru)")
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                        Text(entry.toParString)
                            .monospacedDigit()
                            .fontWeight(.semibold)
                    }
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.ink)
                }
            }
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nineteenth.leaderboard")
    }

    private func settleCard(_ round: LiveRound) -> some View {
        let lines = round.settleTheTabLines()
        return VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Settle the tab")
            if round.games.isEmpty {
                Text("Turn on a game to start a tab.")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.quietInk)
            } else if lines.isEmpty {
                Text("Nobody owes anything yet.")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("nineteenth.settle.empty")
            } else {
                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .font(YardageBook.text(.body, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                }
            }
            Text("Netted across every game so each person pays or collects as few times as possible. A friendly tally only.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nineteenth.settle")
    }

    // MARK: Outing code

    private func outingCard(_ round: LiveRound) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Outing code")
            if let code = round.outingCode {
                Text(code.display)
                    .font(YardageBook.text(.title2, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(YardageBook.ink)
                    .accessibilityIdentifier("nineteenth.outing.code")
                Button("Clear code") { session.mutateRound { $0.outingCode = nil } }
                    .buttonStyle(.yardage(.secondary))
                    .accessibilityIdentifier("nineteenth.outing.clear")
            } else {
                Button("Make a code") { session.mutateRound { $0.outingCode = OutingCode.generate() } }
                    .buttonStyle(.yardage(.secondary))
                    .accessibilityIdentifier("nineteenth.outing.generate")
                HStack(spacing: 8) {
                    TextField("Or type one", text: $outingEntry)
                        .font(YardageBook.body)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .frame(minHeight: DuoLayoutRules.minTouchTargetPt)
                        .background(YardageBook.paper, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                        .accessibilityIdentifier("nineteenth.outing.field")
                    Button("Save") {
                        if let code = OutingCode(outingEntry) {
                            session.mutateRound { $0.outingCode = code }
                            outingEntry = ""
                        }
                    }
                    .buttonStyle(.yardage(.secondary))
                    .disabled(OutingCode(outingEntry) == nil)
                    .accessibilityIdentifier("nineteenth.outing.save")
                }
            }
            Text("Saved on this phone only. Sharing a round with friends comes in a later version.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
        .sheetCard()
    }
}
