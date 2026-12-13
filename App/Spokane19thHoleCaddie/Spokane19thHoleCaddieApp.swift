import SwiftUI

@main
struct Spokane19thHoleCaddieApp: App {
    /// One shared session model for the whole window. Fold and unfold never create a new one.
    @State private var model: AppSessionModel
    @State private var session: GolferSession

    init() {
        let model = AppSessionModel()
        _model = State(initialValue: model)
        _session = State(initialValue: GolferSession(app: model))
    }

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environment(model)
                .environment(session)
        }
    }
}
