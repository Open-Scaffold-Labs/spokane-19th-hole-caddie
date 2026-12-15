import SwiftUI

@main
struct Spokane19thHoleCaddieApp: App {
    /// One shared session model for the whole window. Fold and unfold never create a new one.
    @State private var model: AppSessionModel
    @State private var session: GolferSession
    /// The Shared tab's model: sign-in, the followed outing and the offline score queue. Inert in a build with no
    /// server address (the shipped app), so the tab hides itself there.
    @State private var shared: SharedOutingModel

    init() {
        let model = AppSessionModel()
        _model = State(initialValue: model)
        let session = GolferSession(app: model)
        _session = State(initialValue: session)
        let shared = SpokaneSyncServices.makeSharedOutingModel(
            outboxURL: LocalDataLocations.scoreOutboxURL,
            tokens: KeychainTokenStore()
        )
        _shared = State(initialValue: shared)
        // Scores on the golfer's own card (quick scoring, Voice Caddie) also flow to the followed shared outing.
        session.sharedScoreSink = { scores, course in shared.mirrorOwnCard(scores, course: course) }
    }

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environment(model)
                .environment(session)
                .environment(shared)
        }
    }
}
