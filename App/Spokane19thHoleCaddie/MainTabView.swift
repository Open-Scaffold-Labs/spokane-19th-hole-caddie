import SpokaneGolfCore
import SwiftUI

/// Five tabs: Home, Play, Swing, 19th Hole, My Bag. Profile is not a tab; it opens from the button at the top of Home.
/// Below 760 pt wide it is a standard bottom tab bar. At 760 pt and up it is two panes: a sidebar of the five sections
/// on the leading side and the chosen section on the trailing side, either side of the 80 pt fold keep-out band. The
/// Swing tab uses both panes.
struct MainTabView: View {
    @Environment(AppSessionModel.self) private var model
    @Environment(GolferSession.self) private var session
    let mode: LayoutMode
    let windowWidth: CGFloat

    var body: some View {
        @Bindable var session = session
        switch mode {
        case .singlePane:
            if session.selectedTab == .profile {
                // Profile sits outside the tab bar; its Back button returns to the section the golfer came from.
                content(for: .profile, layout: .compact)
            } else {
                TabView(selection: $session.selectedTab) {
                    ForEach(GolferSession.Tab.barTabs) { tab in
                        content(for: tab, layout: .compact)
                            .floatingTabBarClearance()
                            .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                            .tag(tab)
                    }
                }
                .tint(YardageBook.booked)
                .toolbarBackground(YardageBook.sheet, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
            }
        case let .twoPane(leading, _, trailing):
            twoPane(leading: leading, trailing: trailing)
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(for tab: GolferSession.Tab, layout: SwingCoachView.Layout) -> some View {
        switch tab {
        case .home: HomeView()
        case .play: PlayView()
        case .swing: SwingTabView(layout: layout)
        case .nineteenth: NineteenthHoleHubView()
        case .bag: MyBagView()
        case .profile: ProfileView()
        }
    }

    // MARK: Two panes

    private func twoPane(leading: PaneFrame, trailing: PaneFrame) -> some View {
        let band = CGFloat(trailing.minX - leading.maxX)
        let swingFullWidth = session.selectedTab == .swing && !model.swingCoachLocked
        let playFullWidth = session.selectedTab == .play
        return Group {
            if swingFullWidth {
                // Swing Coach uses both panes: the frame on the leading side, the coach on the trailing side. The
                // sections list sits at the top of the leading pane, wholly left of the fold band, so the golfer can
                // always leave the Swing tab.
                SwingCoachView(
                    layout: .twoPane(leadingWidth: CGFloat(leading.width), bandWidth: band, trailingWidth: CGFloat(trailing.width)),
                    showsSections: true
                )
                .screenRoot("swing.root")
            } else if playFullWidth {
                // Play uses both panes on Duo open: full-bleed satellite hole map + HUD on the leading side, matte-paper
                // Yardage Book side rail (Green Maps, Wind, Score, Voice Caddie, Tools) on the trailing side.
                PlayView(
                    layout: .twoPane(leadingWidth: CGFloat(leading.width), bandWidth: band, trailingWidth: CGFloat(trailing.width))
                )
            } else {
                HStack(spacing: 0) {
                    SidebarView()
                        .frame(width: CGFloat(leading.width))
                    // Keep-out band: the 40 pt fold gutter plus a 20 pt margin each side. Nothing interactive lives here.
                    Rectangle()
                        .fill(YardageBook.hairline)
                        .frame(width: 1)
                        .frame(width: band)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    content(for: session.selectedTab, layout: .compact)
                        .frame(width: CGFloat(trailing.width))
                }
            }
        }
    }
}

/// Leading pane in two-pane mode: the five sections as large buttons plus where the golfer is right now.
/// Profile is not listed; it opens from the button at the top of Home, as on iPhone.
struct SidebarView: View {
    @Environment(AppSessionModel.self) private var model
    @Environment(GolferSession.self) private var session

    var body: some View {
        @Bindable var session = session
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                YardageHeader(title: "Spokane 19th Hole & Caddie", subtitle: "Hello, \(session.profile.displayFirstName)")
                VStack(spacing: 6) {
                    ForEach(GolferSession.Tab.barTabs) { tab in
                        let selected = session.selectedTab == tab
                        Button {
                            session.selectedTab = tab
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: tab.systemImage)
                                    .frame(width: 24)
                                Text(tab.title)
                                    .font(YardageBook.text(.body, weight: selected ? .semibold : .regular))
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(selected ? YardageBook.sheet : YardageBook.ink)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
                            .background(selected ? YardageBook.booked : YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tab.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier(tab.identifier)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.liveRound == nil ? "No round in progress" : "Round in progress")
                        .font(YardageBook.text(.subheadline, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                    Text("\(model.selectedCourse.displayName) · Hole \(model.selectedHole)")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                    Text(session.competitionMode ? "Competition Mode is on" : "Competition Mode is off")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
                .sheetCard()
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .screenRoot("sidebar.root")
    }
}
