import CoreImage
import CoreImage.CIFilterBuiltins
import SpokaneGolfCore
import SwiftUI

/// The Shared tab of the 19th Hole: the outing this phone follows, seen exactly as the group sees it.
///
/// What you can do here mirrors the web screen: sign in, start or join an outing with its code, invite the group
/// with the join link or its QR code, score the card the server lets you score (your own, or anyone's when you
/// started the outing), clear a score with a confirmation (the server keeps a tombstone), read the locked terms,
/// the leaderboard, the score history and the settlement, and — as the creator — finish the outing for everyone.
/// All wording about locks, records and finality is the server's own trust model, shown, not reinvented. While this
/// tab is on screen in the foreground the outing re-reads itself every few seconds, like the Android tab does.
struct SharedOutingView: View {
    @Environment(SharedOutingModel.self) private var shared
    @Environment(GolferSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase

    @State private var email = ""
    @State private var password = ""
    @State private var name = ""
    @State private var isRegistering = false
    @State private var joinEntry = ""
    @State private var hole = ScoreRules.holeRange.lowerBound
    @State private var clearCandidate: ClearCandidate?
    @State private var confirmLeave = false
    @State private var confirmSignOut = false
    @State private var confirmFinalize = false

    /// A score someone is about to clear, kept until they confirm.
    private struct ClearCandidate: Identifiable {
        let golferId: String
        let name: String
        let hole: Int
        var id: String { "\(golferId)-\(hole)" }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                YardageHeader(title: "Shared outing", subtitle: "One group, one scorecard, the same terms for everyone")
                if let notice = shared.notice { noticeCard(notice) }
                if !shared.isAvailable {
                    unavailableCard
                } else if !shared.isSignedIn {
                    signInCard
                } else if let view = shared.view {
                    headerCard(view)
                    playersCard(view)
                    inviteCard(view)
                    scoringCard(view)
                    gamesCard(view)
                    leaderboardCard(view)
                    settleCard(view)
                    historyCard(view)
                    accountCard
                } else {
                    noOutingCard
                    accountCard
                }
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .floatingTabBarClearance()
        .accessibilityIdentifier("shared.root")
        .task { await shared.appear() }
        .task(id: scenePhase) {
            // The live-leaderboard poll, as on Android: only while this tab is up and the app is in the foreground.
            // `refresh` is a no-op when there is nothing to follow or nobody is signed in, and it refuses to overlap
            // itself, so a slow answer simply skips a beat.
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(SharedOutingModel.pollIntervalSeconds))
                guard !Task.isCancelled else { break }
                await shared.refresh()
            }
        }
    }

    // MARK: Notice and unavailable

    private func noticeCard(_ notice: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(notice)
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            IconButton(systemName: "xmark", label: "Dismiss message", identifier: "shared.notice.dismiss") {
                shared.dismissNotice()
            }
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shared.notice")
    }

    /// Shown only if the screen ever renders in a build with no server address (the hub normally hides the tab).
    private var unavailableCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Shared outings")
            Text("Sharing is not turned on in this version of the app. Your rounds, games and tabs stay on this phone.")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.quietInk)
        }
        .sheetCard()
    }

    // MARK: Sign in and register

    private var signInCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: isRegistering ? "Create your account" : "Sign in to share")
            Text("One account keeps scores, games and the tab in step with your group.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            if isRegistering {
                LabeledField(label: "Your name", placeholder: "Dale", text: $name, identifier: "shared.register.name")
            }
            LabeledField(label: "Email", placeholder: "you@example.com", text: $email, identifier: "shared.account.email", keyboard: .email)
            passwordField
            if isRegistering {
                Button("Create account") {
                    Task { await shared.register(name: name, email: email, password: password) }
                }
                .buttonStyle(.yardage(.primary, fillsWidth: true))
                .disabled(shared.isBusy)
                .accessibilityIdentifier("shared.register.submit")
                Button("I already have an account") { isRegistering = false }
                    .buttonStyle(.yardage(.quiet))
                    .accessibilityIdentifier("shared.register.cancel")
            } else {
                Button("Sign in") {
                    Task { await shared.signIn(email: email, password: password) }
                }
                .buttonStyle(.yardage(.primary, fillsWidth: true))
                .disabled(shared.isBusy)
                .accessibilityIdentifier("shared.signIn")
                Button("New here? Create an account") { isRegistering = true }
                    .buttonStyle(.yardage(.quiet))
                    .accessibilityIdentifier("shared.register.start")
            }
        }
        .sheetCard()
        .accessibilityIdentifier("shared.signInCard")
        .onAppear {
            if name.isEmpty { name = session.profile.name }
        }
    }

    /// LabeledField has no secure variant, so the password row copies its look with a SecureField.
    private var passwordField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Password")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            SecureField("Password", text: $password)
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.ink)
                .textContentType(isRegistering ? .newPassword : .password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .frame(minHeight: DuoLayoutRules.minTouchTargetPt)
                .background(YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                .accessibilityLabel("Password")
                .accessibilityIdentifier("shared.account.password")
        }
    }

    // MARK: No outing yet

    private var noOutingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "No shared outing yet")
            Text("Start one and hand the code to your group, or join with the code from whoever started it. Everyone sees the same scores, games and tab.")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.quietInk)
            Button("Start an outing at \(startCourse.displayName)") {
                Task { await shared.createOuting(course: startCourse) }
            }
            .buttonStyle(.yardage(.primary, fillsWidth: true))
            .disabled(shared.isBusy)
            .accessibilityIdentifier("shared.create")
            HStack(spacing: 8) {
                TextField("Outing code", text: $joinEntry)
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.ink)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 12)
                    .frame(minHeight: DuoLayoutRules.minTouchTargetPt)
                    .background(YardageBook.paper, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                    .accessibilityLabel("Outing code")
                    .accessibilityIdentifier("shared.join.field")
                Button("Join") {
                    Task { await shared.join(codeText: joinEntry) }
                }
                .buttonStyle(.yardage(.secondary))
                .disabled(OutingCode(joinEntry) == nil || shared.isBusy)
                .accessibilityIdentifier("shared.join")
            }
        }
        .sheetCard()
        .accessibilityIdentifier("shared.empty")
    }

    /// A new outing starts at the live round's course when there is one, else the golfer's home course.
    private var startCourse: SpokaneCourse {
        session.liveRound?.course ?? session.homeCourse
    }

    // MARK: The outing

    private func headerCard(_ view: SyncOutingView) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(OutingCode(view.outing.code)?.display ?? view.outing.code)
                        .font(YardageBook.text(.title2, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(YardageBook.ink)
                        .accessibilityIdentifier("shared.code")
                    Text("\(view.outing.courseName) · started by \(shared.name(for: view.outing.createdByGolferId))")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
                Spacer(minLength: 0)
                IconButton(systemName: "arrow.clockwise", label: "Refresh the outing", enabled: !shared.isRefreshing && !shared.isBusy, identifier: "shared.refresh") {
                    Task { await shared.refresh() }
                }
            }
            statusLine(view)
            if confirmLeave {
                confirmPanel(
                    title: "Remove this outing from this phone?",
                    message: "The outing itself is untouched and keeps every score it has. Rejoin any time with the code.",
                    confirmText: "Remove", confirmIdentifier: "shared.leave.confirm",
                    cancelText: "Keep it", cancelIdentifier: "shared.leave.cancel"
                ) {
                    shared.leaveOuting()
                    confirmLeave = false
                } cancel: {
                    confirmLeave = false
                }
            } else {
                Button("Remove from this phone") { confirmLeave = true }
                    .buttonStyle(.yardage(.quiet))
                    .accessibilityIdentifier("shared.leave.start")
            }
        }
        .sheetCard()
        .accessibilityIdentifier("shared.header")
    }

    private func statusLine(_ view: SyncOutingView) -> some View {
        let text: String
        if view.outing.status == .final {
            text = "Finished — the settlement is final."
        } else if view.outing.gamesLocked == true {
            text = "Open — the games locked at the first score."
        } else {
            text = "Open — the person who started it can still set the games."
        }
        return Text(text)
            .font(YardageBook.caption)
            .foregroundStyle(YardageBook.quietInk)
            .accessibilityIdentifier("shared.status")
    }

    private func playersCard(_ view: SyncOutingView) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Players")
            ForEach(view.players) { player in
                HStack {
                    Text(player.name)
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.ink)
                    if player.golferId == view.outing.createdByGolferId {
                        Text("· started the outing")
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                    }
                    Spacer(minLength: 0)
                    if player.golferId == shared.myGolferId {
                        Text("You")
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                    }
                }
            }
            Text("Everyone who joined with the code. Players join from their own phones.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
        .sheetCard()
        .accessibilityIdentifier("shared.players")
    }

    // MARK: Inviting the group

    /// The join link and its QR code, like the web's and Android's invite cards. The link is the server address,
    /// /join/, and the code; the page there walks a friend in on any phone, app or no app.
    private func inviteCard(_ view: SyncOutingView) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Invite your group")
            if let link = shared.joinLink {
                JoinQRCodeView(text: link.absoluteString)
                    .accessibilityElement()
                    .accessibilityLabel("QR code that opens the join link")
                    .accessibilityIdentifier("shared.invite.qr")
                Text(link.absoluteString)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.ink)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("shared.invite.link")
                ShareLink(
                    item: link,
                    subject: Text("Join my Spokane 19th Hole outing"),
                    message: Text("Join my outing \(OutingCode(view.outing.code)?.display ?? view.outing.code): \(link.absoluteString)")
                ) {
                    Label("Share the join link", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.yardage(.secondary))
                .accessibilityIdentifier("shared.invite.share")
                Text("Friends can scan this code, or type the outing code in the 19th Hole tab.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
        }
        .sheetCard()
        .accessibilityIdentifier("shared.invite")
    }
}

/// A join-link QR code drawn by the system (CoreImage, error correction M like the web's and Android's encoders),
/// dark modules on white with a quiet zone, scaled without smoothing so the modules stay crisp.
private struct JoinQRCodeView: View {
    let text: String

    var body: some View {
        if let code = Self.makeCode(text: text) {
            Image(decorative: code, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: 168, height: 168)
                .padding(12)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private static func makeCode(text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

// MARK: - Cards for the followed outing

private extension SharedOutingView {
    // MARK: Scoring

    func scoringCard(_ view: SyncOutingView) -> some View {
        let par = view.outing.courseSlug.hole(hole)?.par
        let open = view.outing.status == .open
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                IconButton(systemName: "chevron.left", label: "Previous hole", enabled: hole > ScoreRules.holeRange.lowerBound, identifier: "shared.prevHole") {
                    hole -= 1
                }
                Spacer(minLength: 0)
                Text("Hole \(hole) · Par \(par.map(String.init) ?? "—")")
                    .font(YardageBook.heading())
                    .foregroundStyle(YardageBook.ink)
                    .accessibilityIdentifier("shared.holeTitle")
                Spacer(minLength: 0)
                IconButton(systemName: "chevron.right", label: "Next hole", enabled: hole < ScoreRules.holeRange.upperBound, identifier: "shared.nextHole") {
                    hole += 1
                }
            }
            ForEach(view.players) { player in
                scoreRow(player, view: view, open: open)
            }
            if let candidate = clearCandidate {
                confirmPanel(
                    title: "Clear \(candidate.name)'s hole \(candidate.hole) score?",
                    message: "It stops counting on the leaderboard and the tab right away. The clear is recorded in the outing's score history, and re-entering the hole brings the score back.",
                    confirmText: "Clear score", confirmIdentifier: "shared.clear.confirm",
                    cancelText: "Keep score", cancelIdentifier: "shared.clear.cancel"
                ) {
                    Task { await shared.clearScore(hole: candidate.hole, for: candidate.golferId) }
                    clearCandidate = nil
                } cancel: {
                    clearCandidate = nil
                }
                .accessibilityIdentifier("shared.clear.panel")
            }
            if let queuedLine = shared.queuedLine {
                Text("Waiting for a connection: \(queuedLine). These go up on their own.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("shared.queued")
            }
            if !open {
                Text("The outing is finished, so its scores are settled.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            } else if !shared.iAmCreator {
                Text("You score your own card. \(shared.name(for: view.outing.createdByGolferId)) started the outing and can score anyone's.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
        }
        .sheetCard()
        .accessibilityIdentifier("shared.scoring")
    }

    private func scoreRow(_ player: SyncOutingPlayer, view: SyncOutingView, open: Bool) -> some View {
        let strokes = shared.score(golferId: player.golferId, hole: hole)
        let editable = open && shared.canScore(player.golferId) && !shared.isBusy
        return HStack(spacing: 6) {
            Text(player.name)
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(YardageBook.ink)
            Spacer(minLength: 0)
            IconButton(systemName: "minus", label: "Fewer strokes for \(player.name)", enabled: editable && (strokes ?? 0) > ScoreRules.strokeRange.lowerBound, identifier: "shared.score.\(player.golferId).less") {
                changeScore(player: player, delta: -1, course: view.outing.courseSlug)
            }
            Text(strokes.map(String.init) ?? "–")
                .font(.system(.title3, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(YardageBook.ink)
                .frame(minWidth: 32)
                .accessibilityLabel(strokes.map { "\($0) strokes" } ?? "No score")
                .accessibilityIdentifier("shared.score.\(player.golferId).value")
            IconButton(systemName: "plus", label: "More strokes for \(player.name)", enabled: editable && (strokes ?? 0) < ScoreRules.strokeRange.upperBound, identifier: "shared.score.\(player.golferId).more") {
                changeScore(player: player, delta: 1, course: view.outing.courseSlug)
            }
            if strokes != nil {
                IconButton(systemName: "xmark", label: "Clear \(player.name)'s score", enabled: editable, identifier: "shared.score.\(player.golferId).clear") {
                    clearCandidate = ClearCandidate(golferId: player.golferId, name: player.name, hole: hole)
                }
            }
        }
    }

    /// Same rule as the local card: the first plus on an unscored hole records par; later taps move one stroke.
    private func changeScore(player: SyncOutingPlayer, delta: Int, course: SpokaneCourse) {
        let current = shared.score(golferId: player.golferId, hole: hole)
        guard current != nil || delta > 0 else { return }
        let par = course.hole(hole)?.par ?? 4
        let next = (current.map { $0 + delta }) ?? par
        let clamped = min(max(next, ScoreRules.strokeRange.lowerBound), ScoreRules.strokeRange.upperBound)
        Task { await shared.saveScore(hole: hole, strokes: clamped, for: player.golferId) }
    }

    // MARK: Games

    func gamesCard(_ view: SyncOutingView) -> some View {
        let editBlock = shared.gamesEditBlock
        let editable = editBlock == nil && !shared.isBusy
        return VStack(alignment: .leading, spacing: 12) {
            CardTitle(text: "Games")
            Text("\(view.outing.scoringBasisLabel). Friendly games, tallied in whole dollars and cents. No payments are made in this app.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            if let editBlock {
                Text(editBlock)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("shared.games.block")
            }
            ForEach(GameKind.allCases) { kind in
                gameRow(kind, view: view, editable: editable)
                if kind != GameKind.allCases.last { Divider() }
            }
        }
        .sheetCard()
        .accessibilityIdentifier("shared.games")
    }

    private func gameRow(_ kind: GameKind, view: SyncOutingView, editable: Bool) -> some View {
        let current = view.games.first { $0.gameKind == kind }
        let on = current?.enabled ?? false
        let settlement = view.settlement.games.first { $0.gameKind == kind }
        return VStack(alignment: .leading, spacing: 8) {
            SwitchRow(title: kind.displayName, subtitle: kind.summary, isOn: on, identifier: "shared.game.\(kind.rawValue)", isEnabled: editable) {
                saveGame(kind, current: current) { stake in
                    SyncGameInput(
                        gameKind: kind,
                        stakeCents: stake,
                        enabled: !on,
                        skinsCarryover: kind == .skins ? (current?.skinsCarryover ?? true) : nil,
                        nassauAutoPress: kind == .nassau ? (current?.nassauAutoPress ?? false) : nil
                    )
                }
            }
            if on {
                stakeRow(kind, current: current, editable: editable)
                if kind == .skins {
                    SwitchRow(title: "Ties carry the skin", subtitle: nil, isOn: current?.skinsCarryover ?? true, identifier: "shared.game.skins.carryover", isEnabled: editable) {
                        saveGame(kind, current: current) { stake in
                            SyncGameInput(
                                gameKind: .skins,
                                stakeCents: stake,
                                enabled: true,
                                skinsCarryover: !(current?.skinsCarryover ?? true),
                                nassauAutoPress: nil
                            )
                        }
                    }
                }
                if kind == .nassau {
                    SwitchRow(title: "Auto press at 2 down", subtitle: nil, isOn: current?.nassauAutoPress ?? false, identifier: "shared.game.nassau.autoPress", isEnabled: editable) {
                        saveGame(kind, current: current) { stake in
                            SyncGameInput(
                                gameKind: .nassau,
                                stakeCents: stake,
                                enabled: true,
                                skinsCarryover: nil,
                                nassauAutoPress: !(current?.nassauAutoPress ?? false)
                            )
                        }
                    }
                }
                if let settlement {
                    Text(shared.gameStatusLine(settlement))
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                        .accessibilityIdentifier("shared.game.status.\(kind.rawValue)")
                }
            }
        }
    }

    /// Sends one game's change through the model. `stake` is the game's current stake (or the default for a game that
    /// was off), so toggles never accidentally zero it.
    private func saveGame(_ kind: GameKind, current: SyncOutingGame?, make: (Int) -> SyncGameInput) {
        let stake = current?.stakeCents ?? GamePreference.defaultStakeCents(for: kind)
        let input = make(stake)
        Task { await shared.saveGame(input) }
    }

    private func stakeRow(_ kind: GameKind, current: SyncOutingGame?, editable: Bool) -> some View {
        let stake = current?.stakeCents ?? GamePreference.defaultStakeCents(for: kind)
        let step = kind == .wolf ? 25 : 100
        return HStack(spacing: 8) {
            Text(kind == .wolf ? "Per point" : (kind == .skins ? "Per skin" : (kind == .nassau ? "Per bet" : "Stake")))
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            Spacer(minLength: 0)
            IconButton(systemName: "minus", label: "Lower \(kind.displayName) stake", enabled: editable && stake > 0, identifier: "shared.stake.\(kind.rawValue).less") {
                saveGame(kind, current: current) { _ in
                    SyncGameInput(
                        gameKind: kind,
                        stakeCents: min(max(stake - step, 0), StakeRules.maxCents),
                        enabled: true,
                        skinsCarryover: kind == .skins ? (current?.skinsCarryover ?? true) : nil,
                        nassauAutoPress: kind == .nassau ? (current?.nassauAutoPress ?? false) : nil
                    )
                }
            }
            Text(centsToDollarsString(stake))
                .font(YardageBook.text(.body, weight: .semibold))
                .monospacedDigit()
                .frame(minWidth: 64)
                .accessibilityIdentifier("shared.stake.\(kind.rawValue).value")
            IconButton(systemName: "plus", label: "Raise \(kind.displayName) stake", enabled: editable && stake < StakeRules.maxCents, identifier: "shared.stake.\(kind.rawValue).more") {
                saveGame(kind, current: current) { _ in
                    SyncGameInput(
                        gameKind: kind,
                        stakeCents: min(stake + step, StakeRules.maxCents),
                        enabled: true,
                        skinsCarryover: kind == .skins ? (current?.skinsCarryover ?? true) : nil,
                        nassauAutoPress: kind == .nassau ? (current?.nassauAutoPress ?? false) : nil
                    )
                }
            }
        }
    }

    // MARK: Leaderboard, settlement, history

    func leaderboardCard(_ view: SyncOutingView) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Leaderboard")
            if view.leaderboard.isEmpty {
                Text("No scores yet. The first score locks the games.")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("shared.leaderboard.empty")
            } else {
                Text("Gross strokes against par. \(view.outing.scoringBasisLabel).")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 6) {
                    ForEach(view.leaderboard) { row in
                        GridRow {
                            Text("\(row.isTied ? "T" : "")\(row.rank)")
                                .monospacedDigit()
                                .foregroundStyle(YardageBook.quietInk)
                                .gridColumnAlignment(.leading)
                            Text(row.golferId == shared.myGolferId ? "\(row.name) · you" : row.name)
                                .gridColumnAlignment(.leading)
                            Text("Thru \(row.thru)")
                                .font(YardageBook.caption)
                                .foregroundStyle(YardageBook.quietInk)
                            Text(SharedOutingModel.toParString(row.toPar))
                                .monospacedDigit()
                                .fontWeight(.semibold)
                        }
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.ink)
                    }
                }
            }
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shared.leaderboard")
    }

    func settleCard(_ view: SyncOutingView) -> some View {
        let transfers = shared.transferLines
        return VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Settle the tab")
            if !view.games.contains(where: { $0.enabled }) {
                Text("Turn on a game to start a tab.")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.quietInk)
            } else if transfers.isEmpty {
                Text("Nobody owes anything yet.")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("shared.settle.empty")
            } else {
                ForEach(transfers, id: \.self) { line in
                    Text(line)
                        .font(YardageBook.text(.body, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                }
            }
            ForEach(view.settlement.games, id: \.gameKind) { game in
                Text("\(game.gameKind.displayName): \(shared.gameStatusLine(game))")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
            Text(view.outing.status == .final
                 ? "Final — the settlement is stored on the outing's record and cannot change."
                 : "Netted across every game so each person pays or collects as few times as possible. A friendly tally only; no payments are made in this app.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            if view.outing.status == .open, shared.iAmCreator {
                finalizeArea(view)
            }
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shared.settle")
    }

    private func finalizeArea(_ view: SyncOutingView) -> some View {
        let voids = view.settlement.games.filter { $0.status == .needsSetup }
        let unfinished = view.settlement.games.filter { $0.status == .inProgress }
        return VStack(alignment: .leading, spacing: 8) {
            if confirmFinalize {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Finish the outing for everyone?")
                        .font(YardageBook.text(.subheadline, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                    Text("Scores and games stop changing and the settlement is stored for good. This cannot be undone.")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                    if !voids.isEmpty {
                        Text(voids.map { "\($0.gameKind.displayName) cannot settle and pays nothing." }.joined(separator: " "))
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                    }
                    if !unfinished.isEmpty {
                        Text("Not finished yet: \(unfinished.map { $0.gameKind.displayName }.joined(separator: ", ")). The server will refuse to finish until they settle.")
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                    }
                    HStack(spacing: 8) {
                        Button("Finish for good") {
                            Task { await shared.finalizeOuting() }
                            confirmFinalize = false
                        }
                        .buttonStyle(.yardage(.destructive))
                        .accessibilityIdentifier("shared.finalize.confirm")
                        Button("Keep playing") { confirmFinalize = false }
                            .buttonStyle(.yardage(.secondary))
                            .accessibilityIdentifier("shared.finalize.cancel")
                    }
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(YardageBook.now).frame(width: 3) }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("shared.finalize.panel")
            } else {
                Button("Finish the outing") { confirmFinalize = true }
                    .buttonStyle(.yardage(.secondary))
                    .disabled(shared.isBusy)
                    .accessibilityIdentifier("shared.finalize.start")
            }
        }
    }

    func historyCard(_ view: SyncOutingView) -> some View {
        let events = Array((view.scoreEvents ?? []).suffix(10).reversed())
        return VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Score history")
            if events.isEmpty {
                Text("Every entry, correction, clear and restore lands here. Nobody can change or delete the record.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            } else {
                ForEach(events.indices, id: \.self) { index in
                    HStack(alignment: .top) {
                        Text(shared.eventLine(events[index]))
                            .font(YardageBook.body)
                            .foregroundStyle(YardageBook.ink)
                        Spacer(minLength: 8)
                        Text(events[index].createdAt, style: .time)
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                    }
                }
                Text("The newest ten. Nobody can change or delete the record.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
        }
        .sheetCard()
        .accessibilityIdentifier("shared.history")
    }

    // MARK: Account

    var accountCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Account")
            Text("Signed in as \(shared.accountEmail ?? shared.accountName ?? "your account").")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.ink)
            if confirmSignOut {
                confirmPanel(
                    title: "Sign out of shared outings?",
                    message: shared.pendingCount > 0
                        ? "\(shared.pendingCount) \(shared.pendingCount == 1 ? "score" : "scores") on this phone \(shared.pendingCount == 1 ? "has" : "have") not reached the server and will be discarded. You can sign back in any time."
                        : "You can sign back in any time. The outing keeps the scores it already has.",
                    confirmText: "Sign out", confirmIdentifier: "shared.signOut.confirm",
                    cancelText: "Stay signed in", cancelIdentifier: "shared.signOut.cancel"
                ) {
                    Task { await shared.signOut() }
                    confirmSignOut = false
                } cancel: {
                    confirmSignOut = false
                }
            } else {
                Button("Sign out") { confirmSignOut = true }
                    .buttonStyle(.yardage(.secondary))
                    .disabled(shared.isBusy)
                    .accessibilityIdentifier("shared.signOut.start")
            }
        }
        .sheetCard()
        .accessibilityIdentifier("shared.account")
    }

    // MARK: Shared pieces

    /// The inline confirm used everywhere in the app: a red-railed block, never a sheet, so nothing straddles the fold.
    func confirmPanel(title: String, message: String, confirmText: String, confirmIdentifier: String,
                      cancelText: String, cancelIdentifier: String,
                      confirm: @escaping () -> Void, cancel: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(YardageBook.text(.subheadline, weight: .semibold))
                .foregroundStyle(YardageBook.ink)
            Text(message)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            HStack(spacing: 8) {
                Button(confirmText, action: confirm)
                    .buttonStyle(.yardage(.destructive))
                    .accessibilityIdentifier(confirmIdentifier)
                Button(cancelText, action: cancel)
                    .buttonStyle(.yardage(.secondary))
                    .accessibilityIdentifier(cancelIdentifier)
            }
        }
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Rectangle().fill(YardageBook.now).frame(width: 3) }
        .accessibilityElement(children: .contain)
    }
}
