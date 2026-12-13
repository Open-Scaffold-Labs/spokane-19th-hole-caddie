import SwiftUI
import SpokaneGolfCore

/// Window geometry in points. Read from the window's own layout, never from `UIScreen`.
private struct WindowMetrics: Hashable {
    var width: Double
    var leadingInset: Double
    var trailingInset: Double
}

struct RootWorkspaceView: View {
    @Environment(AppSessionModel.self) private var model
    @SceneStorage("spokane.session") private var sessionData = Data()
    @State private var didRestore = false

    var body: some View {
        GeometryReader { proxy in
            // The reader sits inside the safe area, so add the insets back to get the full window width.
            let metrics = WindowMetrics(
                width: Double(proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing),
                leadingInset: Double(proxy.safeAreaInsets.leading),
                trailingInset: Double(proxy.safeAreaInsets.trailing)
            )
            let mode = DuoLayoutRules.layoutMode(
                forWindowWidth: metrics.width,
                trailingSafeInset: metrics.trailingInset,
                leadingSafeInset: metrics.leadingInset
            )
            workspace(mode: mode, availableWidth: proxy.size.width)
                .onChange(of: metrics, initial: true) { _, new in
                    model.handleWindowResize(width: new.width, trailingSafeInset: new.trailingInset, leadingSafeInset: new.leadingInset)
                }
        }
        .background(YardageBook.paper.ignoresSafeArea())
        .onAppear {
            guard !didRestore else { return }
            didRestore = true
            if AppSessionModel.isUITestingReset {
                // The app keeps no UserDefaults state; the scene's saved session is the only thing to clear.
                sessionData = Data()
                model.applyLaunchArguments()
            } else if !sessionData.isEmpty {
                model.restore(from: sessionData)
            } else {
                model.applyLaunchArguments()
            }
        }
        .onChange(of: model.state) { _, _ in
            sessionData = model.encodedState()
        }
    }

    /// Pane frames come from `DuoLayoutRules` in window coordinates. This view sits inside the safe area, so its x origin
    /// is the leading inset, which is also where the leading pane starts. Sheets and dialogs must anchor inside one pane
    /// and never straddle the hinge; v1 has none.
    private func workspace(mode: LayoutMode, availableWidth: CGFloat) -> some View {
        let leadingWidth: CGFloat?
        let bandWidth: CGFloat
        let trailingWidth: CGFloat?
        switch mode {
        case .singlePane:
            leadingWidth = nil
            bandWidth = 0
            trailingWidth = nil
        case let .twoPane(leading, _, trailing):
            leadingWidth = CGFloat(leading.width)
            bandWidth = CGFloat(trailing.minX - leading.maxX)
            trailingWidth = CGFloat(trailing.width)
        }
        let isTwoPane = leadingWidth != nil
        let caddieVisible = isTwoPane || model.selectedPane == .caddie
        // Swing Coach replaces the hole card inside The Caddie. On the open Duo it uses both panes (frame on the left,
        // coach on the right), so The 19th Hole steps aside until the golfer switches back to the hole card.
        let swingActive = model.caddieMode == .swingCoach
        let showSwing = swingActive && caddieVisible
        let showCaddie = caddieVisible && !swingActive
        let showNineteenth = isTwoPane ? !swingActive : model.selectedPane == .nineteenthHole
        let swingLayout: SwingCoachView.Layout = isTwoPane
            ? .twoPane(leadingWidth: leadingWidth ?? 0, bandWidth: bandWidth, trailingWidth: trailingWidth ?? 0)
            : .compact

        // The same three children are used in both modes; only the container layout changes, so no view state is lost.
        let layout = isTwoPane ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(ZStackLayout())

        return VStack(spacing: 0) {
            header(isTwoPane: isTwoPane)
                .frame(width: leadingWidth ?? availableWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            ZStack(alignment: .topLeading) {
                layout {
                    CaddieHoleCardView()
                        .frame(width: leadingWidth)
                        .opacity(showCaddie ? 1 : 0)
                        .allowsHitTesting(showCaddie)
                        .accessibilityHidden(!showCaddie)

                    // Keep-out band: the 40 pt fold gutter plus a 20 pt margin each side. Nothing interactive lives here.
                    Rectangle()
                        .fill(YardageBook.hairline)
                        .frame(width: 1)
                        .frame(width: bandWidth)
                        .opacity(isTwoPane ? 1 : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    NineteenthHoleView()
                        .frame(width: trailingWidth)
                        .opacity(showNineteenth ? 1 : 0)
                        .allowsHitTesting(showNineteenth)
                        .accessibilityHidden(!showNineteenth)
                }

                // Always in the tree (hidden when not in use) so its scroll and picker state survive pane switches.
                SwingCoachView(layout: swingLayout)
                    .opacity(showSwing ? 1 : 0)
                    .allowsHitTesting(showSwing)
                    .accessibilityHidden(!showSwing)
            }
        }
    }

    private func header(isTwoPane: Bool) -> some View {
        let paneBinding = Binding<SessionPane>(
            get: { model.selectedPane },
            set: { model.selectPane($0) }
        )
        return VStack(alignment: .leading, spacing: 8) {
            SpokaneCoursePicker()
            Text(model.activeRound.map { "\($0.title) · \(Round.sampleLabel)" } ?? "No sample round for this course")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            if !isTwoPane {
                SegmentedButtons(
                    label: "Workspace",
                    options: [(SessionPane.caddie, "The Caddie"), (SessionPane.nineteenthHole, "The 19th Hole")],
                    selection: paneBinding
                )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
