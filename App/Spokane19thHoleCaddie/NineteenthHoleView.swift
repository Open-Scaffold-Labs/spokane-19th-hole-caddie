import SwiftUI
import SpokaneGolfCore

struct NineteenthHoleView: View {
    @Environment(AppSessionModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                YardageHeader(title: "The 19th Hole", subtitle: model.activeRound?.title ?? model.selectedCourse.displayName)
                if let round = model.activeRound {
                    if round.isSampleData {
                        Text(Round.sampleLabel)
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                    }
                    scoreEntry(round)
                    settlement(round)
                    leaderboard()
                } else {
                    Text("No sample round for \(model.selectedCourse.displayName) in v1. Pick another course to see a round.")
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.quietInk)
                        .sheetCard()
                }
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: Score entry

    private func scoreEntry(_ round: Round) -> some View {
        let hole = model.selectedHole
        let publishedPar = round.course.hole(hole)?.par
        // Only the first tap's starting count; the header shows "Par —" when no source publishes the par.
        let par = publishedPar ?? 4
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                iconButton("chevron.left", label: "Previous hole", enabled: hole > ScoreRules.holeRange.lowerBound) {
                    model.selectHole(hole - 1)
                }
                Spacer(minLength: 0)
                Text("Hole \(hole) · Par \(publishedPar.map(String.init) ?? "—")")
                    .font(YardageBook.heading())
                    .foregroundStyle(YardageBook.ink)
                Spacer(minLength: 0)
                iconButton("chevron.right", label: "Next hole", enabled: hole < ScoreRules.holeRange.upperBound) {
                    model.selectHole(hole + 1)
                }
            }
            ForEach(round.players) { player in
                scoreRow(player: player, round: round, hole: hole, par: par)
            }
        }
        .sheetCard()
    }

    private func scoreRow(player: Player, round: Round, hole: Int, par: Int) -> some View {
        let strokes = round.scores[player.id]?[hole]
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(player.name)
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(YardageBook.ink)
                Text(handicapLine(player))
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
            Spacer(minLength: 0)
            // Minus does nothing until a score exists, so it is disabled rather than silently recording par.
            iconButton("minus", label: "Fewer strokes for \(player.name)",
                       enabled: (strokes ?? 0) > ScoreRules.strokeRange.lowerBound) {
                adjust(player: player, hole: hole, par: par, current: strokes, delta: -1)
            }
            Text(strokes.map { String($0) } ?? "–")
                .font(.system(.title3, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(YardageBook.ink)
                .frame(minWidth: 32)
                .accessibilityLabel(strokes.map { "\($0) strokes" } ?? "No score")
            iconButton("plus", label: "More strokes for \(player.name)",
                       enabled: (strokes ?? 0) < ScoreRules.strokeRange.upperBound) {
                adjust(player: player, hole: hole, par: par, current: strokes, delta: 1)
            }
        }
    }

    /// The first plus on an unscored hole records par (4 when no par is published); later taps move one stroke.
    /// Minus on an unscored hole is a no-op (the button is disabled).
    private func adjust(player: Player, hole: Int, par: Int, current: Int?, delta: Int) {
        guard current != nil || delta > 0 else { return }
        let next = current.map { $0 + delta } ?? par
        let clamped = min(max(next, ScoreRules.strokeRange.lowerBound), ScoreRules.strokeRange.upperBound)
        model.enterScore(player: player.id, hole: hole, strokes: clamped)
    }

    private func handicapLine(_ player: Player) -> String {
        var line = "Handicap \(player.handicap)"
        if let pending = model.pendingHandicapStrokes[player.id].flatMap(ScoringBasis.pendingLine(strokes:)) {
            line += " · \(pending)"
        }
        return line
    }

    /// Disabled buttons keep their 44 pt frame but drop to a faint outline with quiet ink.
    private func iconButton(_ systemName: String, label: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(enabled ? YardageBook.booked : YardageBook.quietInk.opacity(0.35))
                .frame(width: DuoLayoutRules.minTouchTargetPt, height: DuoLayoutRules.minTouchTargetPt)
                .background(enabled ? YardageBook.sheet : YardageBook.paper, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline.opacity(enabled ? 1 : 0.5), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    // MARK: Settlement

    private func settlement(_ round: Round) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Settled so far")
                .font(YardageBook.heading())
                .foregroundStyle(YardageBook.ink)
            nassauLines(round)
            skinsLines(round)
            Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("Player").gridColumnAlignment(.leading)
                    Text("Nassau")
                    Text("Skins")
                    Text("Total")
                }
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(round.players) { player in
                    let nassau = model.nassau?.netCents[player.id] ?? 0
                    let skins = model.skins?.netCents[player.id] ?? 0
                    GridRow {
                        Text(player.name).gridColumnAlignment(.leading)
                        moneyText(nassau)
                        moneyText(skins)
                        moneyText(nassau + skins).fontWeight(.semibold)
                    }
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.ink)
                }
            }
            Text("Only finished or clinched matches count here; matches in progress owe nothing yet. Friendly-game tally in whole dollars and cents. No payments are made in this app.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
        .sheetCard()
    }

    private func moneyText(_ cents: Int) -> Text {
        Text(centsToDollarsString(cents))
            .monospacedDigit()
    }

    @ViewBuilder
    private func nassauLines(_ round: Round) -> some View {
        if let nassau = model.nassau, let sides = round.defaultNassauSides {
            let a = names(sides.a, in: round)
            let b = names(sides.b, in: round)
            VStack(alignment: .leading, spacing: 4) {
                Text("Nassau · \(centsToDollarsString(RoundSessionStore.nassauStakeCents)) per segment · \(model.scoringBasis.label)")
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(YardageBook.ink)
                    .accessibilityIdentifier("nassau-basis")
                if !model.scoringBasis.usesNet {
                    Text(ScoringBasis.pendingExplanation)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
                ForEach(nassau.segments, id: \.segment) { result in
                    Text(segmentLine(result, a: a, b: b))
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.quietInk)
                }
            }
        } else {
            Text("Nassau needs 2 players, or 4 players as two teams.")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.quietInk)
        }
    }

    private func segmentLine(_ result: NassauMatchResult, a: String, b: String) -> String {
        let score = "\(result.holesWonA)–\(result.holesWonB)"
        let leader = result.outcome == .sideA ? a : b
        let name = result.segment.displayName
        if result.isComplete {
            return result.outcome == .halved ? "\(name): Halved \(score), final" : "\(name): \(leader) won \(score), final"
        }
        if result.isClinched {
            return "\(name): \(leader) won, clinched \(result.lead) up with \(result.holesRemaining) to play"
        }
        guard result.holesCounted > 0 else { return "\(name): not started" }
        let standing = result.outcome == .halved ? "All square" : "\(leader) \(result.lead) up"
        var line = "\(name): \(standing)"
        if let thru = result.thruHole { line += " thru \(thru)" }
        if !result.missingHoles.isEmpty {
            let holes = result.missingHoles.map(String.init).joined(separator: ", ")
            line += " · \(result.holesCounted) \(result.holesCounted == 1 ? "hole" : "holes") completed, \(result.missingHoles.count == 1 ? "hole" : "holes") \(holes) missing"
        }
        return line + " · in progress, nothing owed yet"
    }

    private func names(_ ids: [String], in round: Round) -> String {
        ids.compactMap { round.player(id: $0)?.name }.joined(separator: " & ")
    }

    @ViewBuilder
    private func skinsLines(_ round: Round) -> some View {
        if let skins = model.skins {
            VStack(alignment: .leading, spacing: 4) {
                Text("Skins · \(centsToDollarsString(RoundSessionStore.skinsStakeCents)) per skin from each player, gross")
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(YardageBook.ink)
                let won = skins.holes.filter { $0.winnerID != nil }
                if won.isEmpty {
                    Text("No skins won yet.")
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.quietInk)
                }
                ForEach(won, id: \.hole) { hole in
                    let winner = hole.winnerID.flatMap { round.player(id: $0)?.name } ?? ""
                    Text("Hole \(hole.hole): \(winner), \(hole.skins) \(hole.skins == 1 ? "skin" : "skins")")
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.quietInk)
                }
                if skins.unresolvedCarrySkins > 0 {
                    Text("Carrying \(skins.unresolvedCarrySkins) \(skins.unresolvedCarrySkins == 1 ? "skin" : "skins") (\(centsToDollarsString(skins.unresolvedCarryCents))) into the next hole")
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.ink)
                }
            }
        }
    }

    // MARK: Leaderboard

    private func leaderboard() -> some View {
        let mode = model.effectiveLeaderboardMode
        let entries = mode == .gross ? model.grossLeaderboard : model.netLeaderboard
        return VStack(alignment: .leading, spacing: 10) {
            Text("Leaderboard")
                .font(YardageBook.heading())
                .foregroundStyle(YardageBook.ink)
            if model.scoringBasis.usesNet {
                SegmentedButtons(
                    label: "Scoring",
                    options: [(LeaderboardMode.net, "Net"), (LeaderboardMode.gross, "Gross")],
                    selection: Binding(get: { model.leaderboardMode }, set: { model.selectLeaderboardMode($0) })
                )
            } else {
                // Net needs stroke indexes. Until the City publishes them only Gross is offered, labeled as such.
                SegmentedButtons(
                    label: "Scoring",
                    options: [(LeaderboardMode.gross, "Gross")],
                    selection: Binding(get: { LeaderboardMode.gross }, set: { model.selectLeaderboardMode($0) })
                )
                Text("\(model.scoringBasis.label) · \(ScoringBasis.pendingExplanation)")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("leaderboard-basis")
            }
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
    }
}
