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
    var usesSideRail: Bool = false
    @State private var visitedTabs: Set<GolferSession.Tab> = []

    var body: some View {
        @Bindable var session = session
        switch mode {
        case .singlePane:
            if session.selectedTab == .profile {
                // Profile sits outside the tab bar; its Back button returns to the section the golfer came from.
                content(for: .profile, layout: .compact)
            } else {
                // Solid opaque matte Yardage Book bottom bar instead of the translucent system tab bar (no glass or blur).
                // Each section keeps its state the way TabView kept it: sections stay alive once opened.
                // The bar sits in a VStack below the content rather than in a bottom safe-area inset: inside the root
                // GeometryReader the inset did not shrink the sections, so on the short closed Duo the bar covered
                // Home's "Start round" button. Here each section ends exactly at the top of the bar.
                VStack(spacing: 0) {
                    ZStack {
                        ForEach(GolferSession.Tab.barTabs) { tab in
                            if visitedTabs.contains(tab) || session.selectedTab == tab {
                                content(for: tab, layout: .compact)
                                    .opacity(session.selectedTab == tab ? 1 : 0)
                                    .allowsHitTesting(session.selectedTab == tab)
                                    .accessibilityHidden(session.selectedTab != tab)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if !(usesSideRail && session.selectedTab == .play) {
                        MatteTabBar(selection: $session.selectedTab)
                    }
                }
                .onAppear { visitedTabs.insert(session.selectedTab) }
                .onChange(of: session.selectedTab) { _, tab in visitedTabs.insert(tab) }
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
        case .play: PlayView(layout: usesSideRail ? .compactWithSideRail : .compact)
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

/// Solid matte bottom tab bar for compact widths: paper background (#F6F5F2), hairline top border, no Material or blur.
/// Buttons keep the tab titles as accessibility labels and the tab.* identifiers the sidebar uses.
struct MatteTabBar: View {
    @Binding var selection: GolferSession.Tab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(GolferSession.Tab.barTabs) { tab in
                let selected = selection == tab
                Button {
                    selection = tab
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: selected ? filledImage(tab) : tab.systemImage)
                            .font(.system(size: 21, weight: .medium))
                            .frame(height: 24)
                        Text(tab.title)
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(selected ? YardageBook.booked : YardageBook.ink)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                .accessibilityIdentifier(tab.identifier)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
        .background(YardageBook.paper.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) {
            Rectangle().fill(YardageBook.hairline).frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tabbar.matte")
    }

    private func filledImage(_ tab: GolferSession.Tab) -> String {
        switch tab {
        case .home: return "house.fill"
        case .bag: return "bag.fill"
        case .nineteenth: return "person.2.fill"
        default: return tab.systemImage
        }
    }
}
