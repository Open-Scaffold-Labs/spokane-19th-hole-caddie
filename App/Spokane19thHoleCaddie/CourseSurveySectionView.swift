import SwiftUI
import SpokaneGolfCore

/// The survey block on the hole card: the real hole map and 3D green when the server has them, a quiet note when
/// Competition Mode or the monthly budget rules them out, and nothing at all when the phone is offline or the hole
/// has no survey — the generic sketch above carries the hole in those cases.
struct CourseSurveySectionView: View {
    @Environment(CourseSurveyModel.self) private var surveys
    @Environment(GolferSession.self) private var session

    let course: SpokaneCourse
    let hole: Int

    var body: some View {
        let state = surveys.state(course: course, hole: hole)
        Group {
            switch state {
            case .loaded(let map, let green):
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        CardTitle(text: "Hole map · surveyed")
                        SurveyHoleMapView(map: map)
                        SurveyAttributionFooter(attribution: map.attribution, cached: map.cached, fetchedAt: map.fetchedAt)
                    }
                    .sheetCard()
                    if let green {
                        VStack(alignment: .leading, spacing: 10) {
                            CardTitle(text: "The green · surveyed")
                            SurveyGreenView(green: green)
                            SurveyAttributionFooter(attribution: green.attribution, cached: green.cached, fetchedAt: green.fetchedAt)
                        }
                        .sheetCard()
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
            case .notConfigured, .unavailable:
                EmptyView()
            }
        }
        .task(id: SurveyTaskKey(course: course, hole: hole, competition: session.competitionMode)) {
            await surveys.load(course: course, hole: hole, competitionMode: session.competitionMode)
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
