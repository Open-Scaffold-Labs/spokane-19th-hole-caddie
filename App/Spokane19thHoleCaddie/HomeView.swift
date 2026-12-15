import SpokaneGolfCore
import SwiftUI

/// Home: greeting, setup checklist, quick-start round on the home course, the most recent round, and quick jumps.
struct HomeView: View {
    @Environment(AppSessionModel.self) private var model
    @Environment(GolferSession.self) private var session

    var body: some View {
        if let flow = session.inlineFlow {
            ScrollView {
                InlineFlowView(flow: flow)
                    .padding(16)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .floatingTabBarClearance()
            .screenRoot("home.root")
        } else {
            homeContent
        }
    }

    private var homeContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                profileButton
                YardageHeader(title: greeting, subtitle: "Spokane municipal golf")
                checklist
                roundCard
                HomeGolferExtras()
                recentRound
                shortcuts
                if let warning = session.storageWarning {
                    Text(warning)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.now)
                        .accessibilityIdentifier("home.storageWarning")
                }
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .floatingTabBarClearance()
        .screenRoot("home.root")
    }

    /// Opens Profile. Profile is not a tab, so this sits at the top of Home with a 44 pt tap target.
    private var profileButton: some View {
        HStack {
            Spacer(minLength: 0)
            Button {
                session.openProfile()
            } label: {
                Label("Profile", systemImage: "person.crop.circle")
            }
            .buttonStyle(.yardage(.secondary))
            .accessibilityLabel("Profile")
            .accessibilityIdentifier("home.profileButton")
        }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let part = hour < 12 ? "Good morning" : (hour < 17 ? "Good afternoon" : "Good evening")
        return "\(part), \(session.profile.displayFirstName)"
    }

    // MARK: Checklist

    @ViewBuilder
    private var checklist: some View {
        let items = SetupChecklist.items(for: session.profile)
        let remaining = items.filter { !$0.isDone }.count
        if remaining > 0 {
            VStack(alignment: .leading, spacing: 4) {
                CardTitle(text: "Get set up")
                Text("\(remaining) of \(items.count) left")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("home.checklistCount")
                ForEach(items) { item in
                    Button {
                        perform(item.kind)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(item.isDone ? YardageBook.arrived : YardageBook.quietInk)
                                .accessibilityHidden(true)
                            Text(item.title)
                                .font(YardageBook.body)
                                .foregroundStyle(item.isDone ? YardageBook.quietInk : YardageBook.ink)
                                .strikethrough(item.isDone)
                            Spacer(minLength: 0)
                            if !item.isDone {
                                Image(systemName: "chevron.right")
                                    .font(.system(.footnote, weight: .semibold))
                                    .foregroundStyle(YardageBook.booked)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityValue(item.isDone ? "Done" : "To do")
                    .accessibilityIdentifier("home.check.\(item.kind.rawValue)")
                }
            }
            .sheetCard()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.checklist")
        }
    }

    private func perform(_ kind: SetupChecklistItem.Kind) {
        switch kind {
        case .profile:
            if session.profile.onboarding.wasSkipped || !session.profile.onboarding.isComplete {
                session.rerunOnboarding()
            } else {
                session.openProfile()
            }
        case .bag: session.selectedTab = .bag
        case .homeCourse: session.openProfile()
        case .firstRound:
            if session.isRoundActive { session.selectedTab = .play } else { session.startRound(course: session.homeCourse) }
        case .voiceCaddie: session.selectedTab = .play
        }
    }

    // MARK: Round

    private var roundCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let round = session.liveRound {
                CardTitle(text: "Round in progress")
                Text("\(round.course.displayName) · Hole \(model.selectedHole) · \(round.golferHolesPlayed) \(round.golferHolesPlayed == 1 ? "hole" : "holes") scored")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.quietInk)
                Button("Back to your round") { session.selectedTab = .play }
                    .buttonStyle(.yardage(.primary, fillsWidth: true))
                    .accessibilityIdentifier("home.resumeRound")
            } else {
                let course = session.homeCourse
                CardTitle(text: session.profile.homeCourse == nil ? "Start a round" : "Your home course")
                Text(course.displayName)
                    .font(YardageBook.text(.title3, weight: .semibold))
                    .foregroundStyle(YardageBook.ink)
                Text(session.profile.homeCourse == nil ? "Pick a home course in Profile to have it ready here." : "Ready when you are. Your caddie and scorecard open on hole 1.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                Button("Start round at \(course.displayName)") { session.startRound(course: course) }
                    .buttonStyle(.yardage(.primary, fillsWidth: true))
                    .accessibilityIdentifier("home.startRound")
            }
        }
        .sheetCard()
    }

    @ViewBuilder
    private var recentRound: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardTitle(text: "Recent round")
            if let latest = session.history.first {
                Text(latest.line)
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.ink)
                    .accessibilityIdentifier("home.recentRound")
                Text(latest.endedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            } else {
                Text("No rounds yet. Your first one shows up here.")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("home.noRounds")
            }
        }
        .sheetCard()
    }

    private var shortcuts: some View {
        HStack(spacing: 8) {
            Button {
                session.showSwing()
            } label: {
                Label("Try Swing Coach", systemImage: "figure.golf")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.yardage(.secondary, fillsWidth: true))
            .accessibilityIdentifier("home.swingCoach")
            Button {
                session.selectedTab = .bag
            } label: {
                Label("My Bag", systemImage: "bag")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.yardage(.secondary, fillsWidth: true))
            .accessibilityIdentifier("home.myBag")
        }
    }
}
