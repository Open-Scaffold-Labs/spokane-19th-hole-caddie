import SwiftUI

@main
struct Spokane19thHoleCaddieApp: App {
    /// One shared session model for the whole window. Fold and unfold never create a new one.
    @State private var model: AppSessionModel
    @State private var session: GolferSession
    /// The Shared tab's model: sign-in, the followed outing and the offline score queue. Inert in a build with no
    /// server address (the shipped app), so the tab hides itself there.
    @State private var shared: SharedOutingModel
    /// The Play tab's course-survey model (phase 8): surveyed hole maps and greens. Same inert-without-a-server
    /// rule as Shared; the survey section stays hidden there.
    @State private var surveys: CourseSurveyModel

    init() {
        let model = AppSessionModel()
        _model = State(initialValue: model)
        let session = GolferSession(app: model)
        _session = State(initialValue: session)
        let tokens = KeychainTokenStore()
        let shared = SpokaneSyncServices.makeSharedOutingModel(
            outboxURL: LocalDataLocations.scoreOutboxURL,
            tokens: tokens
        )
        _shared = State(initialValue: shared)
        let surveys = SpokaneSyncServices.makeCourseSurveyModel(tokens: tokens)
        _surveys = State(initialValue: surveys)
        // Scores on the golfer's own card (quick scoring, Voice Caddie) also flow to the followed shared outing.
        session.sharedScoreSink = { scores, course, putts in shared.mirrorOwnCard(scores, course: course, putts: putts) }
        // Starting a round warms the course's survey cache on the server, so the first hole map is usually there
        // by the time the golfer reaches for it. Weak capture: the sink must not keep the session alive.
        session.roundStartSurveySink = { [weak session] course in
            Task { await surveys.prefetch(course: course, competitionMode: session?.competitionMode ?? false) }
        }
    }

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environment(model)
                .environment(session)
                .environment(shared)
                .environment(surveys)
        }
    }
}
