import SwiftUI

@main
struct Spokane19thHoleCaddieApp: App {
    /// One shared session model for the whole window. Fold and unfold never create a new one.
    @State private var model = AppSessionModel()

    var body: some Scene {
        WindowGroup {
            RootWorkspaceView()
                .environment(model)
        }
    }
}
