import Foundation
import Observation
import SpokaneGolfCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Course surveys (phase 8): the two read calls the proxy exposes, and the model that feeds the Play-tab renderers.
// The provider credential never touches the phone — the app calls our own server, which holds the key.
//
// License posture (TEAM.md, phase 8): survey data is display-only, kept in memory for the session and never written
// to disk, logged, or sent anywhere else. The server enforces the ≤20 h cache and the monthly budget; the client
// treats `surveys_budget_exhausted` as "back to the baked sketches until next month", not an error to wave at the
// golfer.

extension SpokaneAPIClient {
    private static func requireHole(_ hole: Int) throws {
        guard (1...18).contains(hole) else { throw SpokaneAPIError.invalidResponse }
    }

    /// The bundled hole survey: tee/green/centerline plus green surface, fairway, bunkers and water (any section
    /// may be nil when the provider has nothing for it). 404 `surveys_no_data` surfaces as a server error like any
    /// other refusal; the model below maps it to "no survey for this hole".
    func surveyHoleMap(course: SpokaneCourse, hole: Int) async throws -> SyncSurveyHoleMap {
        try Self.requireHole(hole)
        return try await send("GET", "/api/v1/courses/\(course.rawValue)/holes/\(hole)/map",
                              body: Optional<SyncSurveyHoleMap>.none, authorized: true).data
    }

    /// The 3D green grid for one hole.
    func surveyGreen(course: SpokaneCourse, hole: Int) async throws -> SyncSurveyGreen {
        try Self.requireHole(hole)
        return try await send("GET", "/api/v1/courses/\(course.rawValue)/holes/\(hole)/green",
                              body: Optional<SyncSurveyGreen>.none, authorized: true).data
    }

    /// The lidar elevation profile along the hole, for the "+14 ft" tags on the satellite view.
    func surveyElevation(course: SpokaneCourse, hole: Int) async throws -> SyncSurveyElevation {
        try Self.requireHole(hole)
        return try await send("GET", "/api/v1/courses/\(course.rawValue)/holes/\(hole)/elevation",
                              body: Optional<SyncSurveyElevation>.none, authorized: true).data
    }

    /// Asks the server to warm all 18 holes of a course into its cache (202 Accepted; the walk runs server-side,
    /// paced and budget-guarded, and repeated calls while one runs are a no-op there).
    @discardableResult
    func surveyPrefetch(course: SpokaneCourse) async throws -> SyncSurveyPrefetchStatus {
        try await send("POST", "/api/v1/courses/\(course.rawValue)/prefetch",
                       body: Optional<SyncSurveyPrefetchStatus>.none, authorized: true).data
    }
}

/// Loads and holds the survey for the hole on screen. One entry per course+hole, in memory only, for the life of
/// the app process (never persisted). Competition Mode locks the whole feature at this provider level: when it is
/// on, no survey request is even attempted, so the round stays flat-GPS by construction rather than by courtesy.
@MainActor
@Observable
final class CourseSurveyModel {
    enum State: Equatable {
        /// No `SpokaneAPIBaseURL`, or not signed in: survey maps are simply absent, the sketch carries the hole.
        case notConfigured
        case competitionLocked
        case loading
        case loaded(SyncSurveyHoleMap, SyncSurveyGreen?)
        /// The hole has no survey, the phone is offline, or the month's survey budget is spent. Quiet fallback.
        case unavailable(reason: UnavailableReason)
    }

    enum UnavailableReason: Equatable {
        case noData
        case offline
        case budgetExhausted
        case disabled
        /// The server has surveys switched on but cannot use them (for example its survey credential was rejected).
        case misconfigured
        case other
    }

    struct Key: Hashable {
        let course: SpokaneCourse
        let hole: Int
    }

    private let client: SpokaneAPIClient?
    private var cache: [Key: State] = [:]
    /// Elevation profiles ride alongside a loaded map. Optional extra: a missing one only drops the height tags.
    private var elevations: [Key: SyncSurveyElevation] = [:]
    /// Courses already asked to warm their cache this session. The server dedupes too, but a golfer flipping between
    /// holes should not re-POST on every appear.
    private var prefetched: Set<SpokaneCourse> = []

    init(client: SpokaneAPIClient?) {
        self.client = client
    }

    var isConfigured: Bool {
        #if DEBUG
        if SurveyFixture.directory != nil { return true }
        #endif
        return client != nil && client?.isSignedIn == true
    }

    /// The elevation profile for a loaded hole, when the server had one.
    func elevation(course: SpokaneCourse, hole: Int) -> SyncSurveyElevation? {
        elevations[Key(course: course, hole: hole)]
    }

    /// False when this build carries no server address (the shipped, local-only plist).
    var hasServerAddress: Bool { client != nil }

    /// Diagnostic identity for the section's `.task(id:)`: changes when the golfer signs in or out, so the hole
    /// reloads instead of keeping a stale "not signed in" state.
    var signInMarker: String? { client?.identity?.golferId }

    /// Best-effort cache warm at round start: fire-and-forget, silent on failure (a prefetch that cannot run
    /// changes nothing — hole loads fall back to fetching one by one). Competition Mode sends nothing, the same
    /// provider-level lock as `load`.
    func prefetch(course: SpokaneCourse, competitionMode: Bool) async {
        guard !competitionMode, let client, client.isSignedIn, !prefetched.contains(course) else { return }
        prefetched.insert(course)
        _ = try? await client.surveyPrefetch(course: course)
    }

    func state(course: SpokaneCourse, hole: Int) -> State {
        cache[Key(course: course, hole: hole)] ?? (isConfigured ? .loading : .notConfigured)
    }

    /// Ensures the survey for this hole is loaded (or explains why it cannot be). Safe to call on every appear:
    /// finished entries return at once, and a failure is retried only after the golfer changes holes and back.
    func load(course: SpokaneCourse, hole: Int, competitionMode: Bool) async {
        guard !competitionMode else {
            cache[Key(course: course, hole: hole)] = .competitionLocked
            return
        }
        #if DEBUG
        // Simulator screenshots only: survey payloads read from a folder outside the repo (never committed, never
        // in a release build). Still behind the Competition Mode guard above.
        if let fixture = SurveyFixture.load(course: course, hole: hole) {
            let key = Key(course: course, hole: hole)
            cache[key] = .loaded(fixture.map, fixture.green)
            elevations[key] = fixture.elevation
            return
        }
        #endif
        guard let client, client.isSignedIn else {
            cache[Key(course: course, hole: hole)] = .notConfigured
            return
        }
        let key = Key(course: course, hole: hole)
        switch cache[key] {
        case .loaded, .loading: return
        default: break
        }
        cache[key] = .loading
        do {
            async let mapCall = client.surveyHoleMap(course: course, hole: hole)
            async let greenCall = client.surveyGreen(course: course, hole: hole)
            async let elevationCall = client.surveyElevation(course: course, hole: hole)
            let map = try await mapCall
            // A hole can have a map but no green grid; the map still renders without the green card.
            let green = try? await greenCall
            elevations[key] = try? await elevationCall
            cache[key] = .loaded(map, green)
        } catch let error as SpokaneAPIError {
            cache[key] = .unavailable(reason: Self.reason(for: error))
        } catch {
            cache[key] = .unavailable(reason: .other)
        }
    }

    private static func reason(for error: SpokaneAPIError) -> UnavailableReason {
        switch error {
        case .offline: return .offline
        case .notConfigured, .notSignedIn: return .disabled
        case let .server(_, code, _):
            switch code {
            case "surveys_no_data": return .noData
            case "surveys_budget_exhausted": return .budgetExhausted
            case "surveys_disabled": return .disabled
            case "surveys_misconfigured": return .misconfigured
            default: return .other
            }
        case .invalidResponse, .unsupportedSchema: return .other
        }
    }
}

#if DEBUG
/// DEBUG-only survey payloads for simulator screenshots: set SPOKANE_SURVEY_FIXTURE_DIR in the launch environment to
/// a folder holding `<course>-<hole>-map.json`, `-green.json` and `-elevation.json` (each the `data` object the
/// server returns). The folder lives outside the repository and is deleted after the run: survey data is licensed
/// for display only and is never committed or bundled.
enum SurveyFixture {
    static var directory: String? {
        guard let path = ProcessInfo.processInfo.environment["SPOKANE_SURVEY_FIXTURE_DIR"], !path.isEmpty else { return nil }
        return path
    }

    static func load(course: SpokaneCourse, hole: Int) -> (map: SyncSurveyHoleMap, green: SyncSurveyGreen?, elevation: SyncSurveyElevation?)? {
        guard let directory else { return nil }
        func read<T: Decodable>(_ suffix: String, as type: T.Type) -> T? {
            let path = "\(directory)/\(course.rawValue)-\(hole)-\(suffix).json"
            guard let bytes = FileManager.default.contents(atPath: path) else { return nil }
            return try? SpokaneSync.decoder().decode(type, from: bytes)
        }
        guard let map = read("map", as: SyncSurveyHoleMap.self) else { return nil }
        return (map, read("green", as: SyncSurveyGreen.self), read("elevation", as: SyncSurveyElevation.self))
    }
}
#endif
