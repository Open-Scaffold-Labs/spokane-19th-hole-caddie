import SwiftUI
import SpokaneGolfCore

/// The survey block on the hole card: the real hole map and 3D green when the server has them, a quiet note when
/// Competition Mode or the monthly budget rules them out, and nothing at all when the phone is offline or the hole
/// has no survey — the generic sketch above carries the hole in those cases.
struct CourseSurveySectionView: View {
    @Environment(CourseSurveyModel.self) private var surveys
    @Environment(GolferSession.self) private var session
    @Environment(SharedOutingModel.self) private var shared

    let course: SpokaneCourse
    let hole: Int

    var body: some View {
        let state = surveys.state(course: course, hole: hole)
        VStack(alignment: .leading, spacing: 0) {
        Group {
            switch state {
            case .loaded(let map, let green):
                let elevation = surveys.elevation(course: course, hole: hole)
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        CardTitle(text: "The hole · satellite")
                        if let summary = Self.summary(map: map, elevation: elevation) {
                            Text(summary)
                                .font(YardageBook.caption)
                                .foregroundStyle(YardageBook.quietInk)
                                .accessibilityIdentifier("survey.summary")
                        }
                        if Self.showsSketch {
                            SurveyHoleMapView(map: map)
                        } else {
                            SurveySatelliteHoleView(map: map, elevation: elevation,
                                                    title: "\(course.displayName) · Hole \(hole)" +
                                                        (Self.summary(map: map, elevation: elevation).map { " · \($0)" } ?? ""))
                        }
                        SurveyAttributionFooter(attribution: map.attribution + (elevation?.attribution ?? []),
                                                cached: map.cached, fetchedAt: map.fetchedAt)
                    }
                    .sheetCard()
                    if let green {
                        VStack(alignment: .leading, spacing: 10) {
                            CardTitle(text: "The green · surveyed")
                            if !Self.showsSketch {
                                SurveySatelliteHoleView(map: map, elevation: nil, framing: .green)
                            }
                            SurveyGreenView(green: green)
                            SurveyAttributionFooter(attribution: green.attribution, cached: green.cached, fetchedAt: green.fetchedAt)
                        }
                        .sheetCard()
                        .id(Self.greenCardAnchor)
                    }
                }
            case .competitionLocked:
                noteCard("Survey maps are off in Competition Mode — flat GPS only.",
                         identifier: "survey.competitionNote")
            case .unavailable(.budgetExhausted):
                noteCard("Survey maps are paused until next month's budget. The sketch above still has your numbers.",
                         identifier: "survey.budgetNote")
            case .loading:
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Loading the surveyed hole…")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("survey.loading")
            // Diagnostic build (TestFlight 0.3.0 (5) and later): the two silent states get quiet on-card notes so a blank
            // section can be told apart from a failed load on-device. Once the silent state is identified, these
            // revert to `EmptyView()` — the sketch is meant to carry the hole in those cases.
            case .notConfigured:
                noteCard(surveys.hasServerAddress
                         ? "Survey maps: sign in on the 19th Hole tab (Shared) to load the surveyed hole."
                         : "Survey maps: this build has no clubhouse server address.",
                         identifier: "survey.notConfiguredNote")
            case .unavailable(let reason):
                noteCard(Self.unavailableText(reason), identifier: "survey.unavailableNote")
            }
        }
        // The loader hangs off its own always-present view, a sibling of the content. It used to be a modifier on the
        // Group above, whose content is `EmptyView()` for the silent states. If SwiftUI drops modifiers on an empty
        // Group, `.task` never ran there, so nothing loaded and Competition Mode never showed its lock note either.
        // A sibling always runs, whichever way that behaves.
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .task(id: SurveyTaskKey(course: course, hole: hole, competition: session.competitionMode,
                                    golfer: surveys.signInMarker ?? (shared.accountEmail ?? ""))) {
                await surveys.load(course: course, hole: hole, competitionMode: session.competitionMode)
            }
        }
    }

    static let greenCardAnchor = "survey.greenCard"

    /// The old flat sketch, for side-by-side screenshots only (DEBUG, SPOKANE_SURVEY_SKETCH=1).
    private static var showsSketch: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["SPOKANE_SURVEY_SKETCH"] == "1"
        #else
        return false
        #endif
    }

    /// "Par 5 · 506 yds · green 30 ft above the tee".
    private static func summary(map: SyncSurveyHoleMap, elevation: SyncSurveyElevation?) -> String? {
        var parts: [String] = []
        if let par = map.hole?.par { parts.append("Par \(par)") }
        if let yards = map.hole?.yards { parts.append("\(yards) yds") }
        if let net = elevation?.netChangeFt {
            let feet = Int(net.rounded())
            parts.append(feet == 0 ? "green level with the tee" : "green \(abs(feet)) ft \(feet > 0 ? "above" : "below") the tee")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Diagnostic wording for the normally-silent failure states (budget is handled above and keeps its own card).
    private static func unavailableText(_ reason: CourseSurveyModel.UnavailableReason) -> String {
        switch reason {
        case .noData:
            return "Survey maps: no survey for this hole yet — the sketch above has your numbers."
        case .offline:
            return "Survey maps: can't reach the clubhouse server from this phone."
        case .budgetExhausted:
            return "Survey maps are paused until next month's budget. The sketch above still has your numbers."
        case .disabled:
            return "Survey maps: the server has surveys turned off."
        case .misconfigured:
            return "Survey maps aren't set up correctly on the server."
        case .other:
            return "Survey maps: something went wrong loading this hole."
        }
    }

    private func noteCard(_ text: String, identifier: String) -> some View {
        Text(text)
            .font(YardageBook.caption)
            .foregroundStyle(YardageBook.quietInk)
            .accessibilityIdentifier(identifier)
    }

    /// Hole, course and Competition Mode together decide what to load; any change reloads.
    private struct SurveyTaskKey: Hashable {
        let course: SpokaneCourse
        let hole: Int
        let competition: Bool
        /// Who is signed in (nil/empty when nobody is), so signing in or out reloads the hole.
        let golfer: String
    }
}

/// Where the survey data came from, shown wherever it renders (provider terms and the ODbL require it).
struct SurveyAttributionFooter: View {
    let attribution: [String]
    let cached: Bool
    let fetchedAt: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(attribution, id: \.self) { line in
                Text(line)
            }
            Text(cached
                 ? "Served from the shared survey cache, \(fetchedAt.formatted(date: .abbreviated, time: .shortened))."
                 : "Fetched just now, \(fetchedAt.formatted(date: .abbreviated, time: .shortened)). Held for today only.")
        }
        .font(YardageBook.caption)
        .foregroundStyle(YardageBook.quietInk)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("survey.attribution")
    }
}
