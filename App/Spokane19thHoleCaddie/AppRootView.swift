import SpokaneGolfCore
import SwiftUI

/// Window geometry in points. Read from the window's own layout, never from `UIScreen`.
private struct WindowMetrics: Hashable {
    var width: Double
    var height: Double
    var leadingInset: Double
    var trailingInset: Double
}

private extension ScenePhase {
    var listeningPhase: VoiceListeningPolicy.Phase {
        switch self {
        case .active: return .active
        case .inactive: return .inactive
        case .background: return .background
        @unknown default: return .inactive
        }
    }
}

/// The one view above the layout switch. It reads the window size, picks single pane or two panes with
/// `DuoLayoutRules`, and shows onboarding or the main tabs. All state lives in `AppSessionModel` and `GolferSession`,
/// so folding and unfolding the iPhone Duo never loses anything.
struct AppRootView: View {
    @Environment(AppSessionModel.self) private var model
    @Environment(GolferSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @SceneStorage("spokane.session") private var sessionData = Data()
    @State private var didRestore = false
    /// The full-screen satellite map, presented from here so a layout switch never dismisses it.
    @State private var satelliteFullScreen = SurveyFullScreenPresenter()

    var body: some View {
        let filmActive = !session.showsOnboarding && session.selectedTab == .swing && !model.swingCoachLocked
        GeometryReader { proxy in
            // The reader sits inside the safe area, so add the insets back to get the full window width.
            let metrics = WindowMetrics(
                width: Double(proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing),
                height: Double(proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom),
                leadingInset: Double(proxy.safeAreaInsets.leading),
                trailingInset: Double(proxy.safeAreaInsets.trailing)
            )
            let mode = DuoLayoutRules.layoutMode(
                forWindowWidth: metrics.width,
                trailingSafeInset: metrics.trailingInset,
                leadingSafeInset: metrics.leadingInset
            )
            let usesSideRail = DuoLayoutRules.usesSideControlRail(windowWidth: metrics.width, windowHeight: metrics.height)
            Group {
                if session.showsOnboarding {
                    OnboardingFlowView(mode: mode)
                } else {
                    MainTabView(mode: mode, windowWidth: proxy.size.width, usesSideRail: usesSideRail)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 0)
                    .background((filmActive ? Color.black : YardageBook.paper).ignoresSafeArea(edges: .top))
                    .accessibilityHidden(true)
            }
            .onChange(of: metrics, initial: true) { _, new in
                model.handleWindowResize(width: new.width, trailingSafeInset: new.trailingInset, leadingSafeInset: new.leadingInset)
            }
        }
        .background((filmActive ? Color.black : YardageBook.paper).ignoresSafeArea())
        .statusBarHidden(filmActive)
        .environment(satelliteFullScreen)
        // Own the presentation above the compact / open layout switch. Folding must not restart capture.
        .fullScreenCover(isPresented: Binding(
            get: { model.swingCoach.showCamera && !model.swingCoachLocked },
            set: { model.swingCoach.showCamera = $0 }
        )) {
            StudioCamera(coach: model.swingCoach)
        }
        .fullScreenCover(item: $satelliteFullScreen.request) { request in
            SurveySatelliteFullScreenView(layer: request.layer, title: request.title, attribution: request.attribution)
        }
        .onAppear {
            guard !didRestore else { return }
            didRestore = true
            if AppSessionModel.isUITestingReset {
                // The scene's saved session is the only app-model state to clear; the golfer session resets itself.
                sessionData = Data()
                session.applyLaunchArguments()
            } else if !sessionData.isEmpty {
                model.restore(from: sessionData)
            } else {
                session.applyLaunchArguments()
            }
            session.handleBecameActive()
        }
        .onChange(of: model.state) { _, _ in
            sessionData = model.encodedState()
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // Leaving the foreground (inactive or background) closes the microphone.
            session.voice.appPhaseChanged(phase.listeningPhase)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { session.handleBecameActive() }
        }
    }
}
