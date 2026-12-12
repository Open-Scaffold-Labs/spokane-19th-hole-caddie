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
            workspace(mode: mode, leadingInset: metrics.leadingInset, availableWidth: proxy.size.width)
                .onChange(of: metrics, initial: true) { _, new in
                    model.handleWindowResize(width: new.width, trailingSafeInset: new.trailingInset, leadingSafeInset: new.leadingInset)
                }
        }
        .background(YardageBook.paper.ignoresSafeArea())
        .onAppear {
            guard !didRestore else { return }
            didRestore = true
            if !sessionData.isEmpty { model.restore(from: sessionData) }
        }
        .onChange(of: model.state) { _, _ in
            sessionData = model.encodedState()
        }
    }

    private func workspace(mode: LayoutMode, leadingInset: Double, availableWidth: CGFloat) -> some View {
        let isTwoPane: Bool
        let leftWidth: CGFloat?
        let gutterWidth: CGFloat
        let rightWidth: CGFloat?
        switch mode {
        case .singlePane:
            isTwoPane = false
            leftWidth = nil
            gutterWidth = 0
            rightWidth = nil
        case let .twoPane(left, gutter, right):
            isTwoPane = true
            leftWidth = CGFloat(left)
            gutterWidth = CGFloat(gutter)
            rightWidth = CGFloat(right)
        }
        let rawInsets = DuoLayoutRules.foldContentInsets(for: mode, leadingSafeInset: leadingInset)
        let foldInsets = (left: CGFloat(rawInsets.left), right: CGFloat(rawInsets.right))
        let showCaddie = isTwoPane || model.selectedPane == .caddie
        let showNineteenth = isTwoPane || model.selectedPane == .nineteenthHole

        // The same three children are used in both modes; only the container layout changes, so no view state is lost.
        let layout = isTwoPane ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(ZStackLayout())

        return VStack(spacing: 0) {
            header(isTwoPane: isTwoPane)
                .padding(.trailing, foldInsets.left)
                .frame(width: leftWidth ?? availableWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            layout {
                CaddieHoleCardView()
                    .padding(.trailing, foldInsets.left)
                    .frame(width: leftWidth)
                    .opacity(showCaddie ? 1 : 0)
                    .allowsHitTesting(showCaddie)
                    .accessibilityHidden(!showCaddie)

                Rectangle()
                    .fill(YardageBook.hairline)
                    .frame(width: 1)
                    .frame(width: gutterWidth)
                    .opacity(isTwoPane ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                NineteenthHoleView()
                    .padding(.leading, foldInsets.right)
                    .frame(width: rightWidth)
                    .opacity(showNineteenth ? 1 : 0)
                    .allowsHitTesting(showNineteenth)
                    .accessibilityHidden(!showNineteenth)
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
                Picker("Workspace", selection: paneBinding) {
                    Text("The Caddie").tag(SessionPane.caddie)
                    Text("The 19th Hole").tag(SessionPane.nineteenthHole)
                }
                .pickerStyle(.segmented)
                .frame(minHeight: DuoLayoutRules.minTouchTargetPt)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}
