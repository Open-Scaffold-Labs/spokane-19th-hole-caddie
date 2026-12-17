import XCTest
import SpokaneGolfCore
@testable import Spokane19thHoleCaddie

/// Phase 8 course surveys: the Play-tab model's gating and fallbacks, against a scripted server. No network.
@MainActor
final class CourseSurveyModelTests: XCTestCase {
    /// Replies by URL path (the model asks for the map and the green concurrently, so order is not guaranteed).
    final class PathTransport: SpokaneHTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var requests: [SpokaneHTTPRequest] = []
        var mapReply: (status: Int, body: String) = (500, "{}")
        var greenReply: (status: Int, body: String) = (500, "{}")
        var elevationReply: (status: Int, body: String) = (500, "{}")
        var prefetchReply: (status: Int, body: String) = (500, "{}")

        var paths: [String] { lock.withLock { requests.map(\.url.path) } }

        func send(_ request: SpokaneHTTPRequest) async throws -> SpokaneHTTPResponse {
            let reply = lock.withLock { () -> (status: Int, body: String) in
                requests.append(request)
                if request.url.path.hasSuffix("/map") { return mapReply }
                if request.url.path.hasSuffix("/green") { return greenReply }
                if request.url.path.hasSuffix("/elevation") { return elevationReply }
                return prefetchReply
            }
            return SpokaneHTTPResponse(status: reply.status, body: Data(reply.body.utf8))
        }
    }

    private let config = SpokaneAPIConfiguration(baseURLString: "https://api.example.org/")!
    private let session = SpokaneStoredSession(token: String(repeating: "T", count: 43), golferId: "g1", tenantId: "t1")

    private func makeModel(_ transport: PathTransport, signedIn: Bool = true) -> CourseSurveyModel {
        let tokens = InMemoryTokenStore(session: signedIn ? session : nil)
        return CourseSurveyModel(client: SpokaneAPIClient(configuration: config, tokens: tokens, transport: transport))
    }

    private func envelope(_ data: String) -> String {
        #"{"schemaVersion":1,"data":\#(data)}"#
    }

    private func errorBody(_ code: String, _ message: String) -> String {
        #"{"schemaVersion":1,"error":{"code":"\#(code)","message":"\#(message)"}}"#
    }

    private var mapBody: String {
        envelope(#"""
        {
          "get_hole": { "par": 4, "yards": 401,
            "tee": { "latitude": 47.686972, "longitude": -117.465858 },
            "green": { "front": null, "center": { "latitude": 47.683735, "longitude": -117.466116 }, "back": null, "depthYards": 27 },
            "centerline": [
              { "latitude": 47.686972, "longitude": -117.465858 },
              { "latitude": 47.683735, "longitude": -117.466116 }
            ] },
          "get_green_shape": null, "get_fairway": null, "get_bunkers": null, "get_water": null,
          "attribution": ["© OpenStreetMap contributors"],
          "fetchedAt": "2026-12-17T05:32:41.123Z", "cached": false
        }
        """#)
    }

    private var greenBody: String {
        envelope(#"""
        {
          "grid": { "rows": 2, "columns": 2,
            "cellSizeM": { "east": 0.75, "north": 0.75 },
            "cornersLngLat": { "nw": [0,0], "ne": [0,0], "se": [0,0], "sw": [0,0] },
            "heightsCm": [[10, 11], [9, 10]], "greenMask": ["11", "11"], "downsampleFactor": 1 },
          "outline": null, "reliefOnGreenFt": 1.1,
          "attribution": ["© OpenStreetMap contributors"],
          "fetchedAt": "2026-12-17T05:32:41.123Z", "cached": true
        }
        """#)
    }

    func testCompetitionModeLocksTheProviderWithoutARequest() async {
        let transport = PathTransport()
        let model = makeModel(transport)
        await model.load(course: .downriver, hole: 7, competitionMode: true)
        XCTAssertEqual(model.state(course: .downriver, hole: 7), .competitionLocked)
        XCTAssertTrue(transport.paths.isEmpty)
    }

    func testNoServerOrNoSignInMeansQuietAbsence() async {
        let unsigned = makeModel(PathTransport(), signedIn: false)
        await unsigned.load(course: .downriver, hole: 7, competitionMode: false)
        XCTAssertEqual(unsigned.state(course: .downriver, hole: 7), .notConfigured)

        let noClient = CourseSurveyModel(client: nil)
        await noClient.load(course: .downriver, hole: 7, competitionMode: false)
        XCTAssertEqual(noClient.state(course: .downriver, hole: 7), .notConfigured)
    }

    func testLoadedSurveysAreCachedPerHole() async {
        let transport = PathTransport()
        transport.mapReply = (200, mapBody)
        transport.greenReply = (200, greenBody)
        let model = makeModel(transport)
        await model.load(course: .downriver, hole: 7, competitionMode: false)
        guard case let .loaded(map, green) = model.state(course: .downriver, hole: 7) else {
            return XCTFail("expected loaded, got \(model.state(course: .downriver, hole: 7))")
        }
        XCTAssertEqual(map.hole?.par, 4)
        XCTAssertEqual(green?.grid.rows, 2)
        XCTAssertEqual(Set(transport.paths), ["/api/v1/courses/downriver/holes/7/map",
                                              "/api/v1/courses/downriver/holes/7/green",
                                              "/api/v1/courses/downriver/holes/7/elevation"])
        // A second load serves the in-memory entry: no new requests.
        await model.load(course: .downriver, hole: 7, competitionMode: false)
        XCTAssertEqual(transport.paths.count, 3)
        // A different hole is its own entry.
        await model.load(course: .downriver, hole: 8, competitionMode: false)
        XCTAssertEqual(transport.paths.count, 6)
        // The elevation call failed (scripted 500): the map still loads, only the height tags are missing.
        XCTAssertNil(model.elevation(course: .downriver, hole: 7))
    }

    func testElevationProfileLoadsAlongsideTheMap() async {
        let transport = PathTransport()
        transport.mapReply = (200, mapBody)
        transport.elevationReply = (200, envelope(#"""
        { "tee": { "elevationFt": 1786.1 }, "greenCenter": { "elevationFt": 1800.3 }, "netChangeFt": 14.2,
          "profile": [ { "yards": 0, "ftFromTee": 0 }, { "yards": 400, "ftFromTee": 14.2 } ],
          "attribution": ["Elevation: public lidar"], "fetchedAt": "2026-12-17T05:32:41.123Z", "cached": false }
        """#))
        let model = makeModel(transport)
        await model.load(course: .downriver, hole: 7, competitionMode: false)
        XCTAssertEqual(model.elevation(course: .downriver, hole: 7)?.callouts().first?.label, "+14 ft")
    }

    func testServerWithoutTheElevationRouteStillShowsTheMapAndGreen() async {
        let transport = PathTransport()
        transport.mapReply = (200, mapBody)
        transport.greenReply = (200, greenBody)
        transport.elevationReply = (404, errorBody("not_found", "Not found."))
        let model = makeModel(transport)
        await model.load(course: .downriver, hole: 7, competitionMode: false)
        guard case let .loaded(map, green) = model.state(course: .downriver, hole: 7) else {
            return XCTFail("expected loaded, got \(model.state(course: .downriver, hole: 7))")
        }
        XCTAssertEqual(map.hole?.par, 4)
        XCTAssertNotNil(green)
        XCTAssertNil(model.elevation(course: .downriver, hole: 7))
    }

    func testBudgetExhaustedFallsBackWithItsReason() async {
        let transport = PathTransport()
        transport.mapReply = (503, errorBody("surveys_budget_exhausted", "The monthly survey budget is spent."))
        let model = makeModel(transport)
        await model.load(course: .downriver, hole: 7, competitionMode: false)
        XCTAssertEqual(model.state(course: .downriver, hole: 7), .unavailable(reason: .budgetExhausted))
    }

    func testMisconfiguredServerIsItsOwnReasonNotTurnedOff() async {
        let transport = PathTransport()
        transport.mapReply = (500, errorBody("surveys_misconfigured", "Course surveys are not configured correctly."))
        let model = makeModel(transport)
        await model.load(course: .downriver, hole: 7, competitionMode: false)
        XCTAssertEqual(model.state(course: .downriver, hole: 7), .unavailable(reason: .misconfigured))
    }

    func testDisabledServerKeepsTheTurnedOffReason() async {
        let transport = PathTransport()
        transport.mapReply = (404, errorBody("surveys_disabled", "Course surveys are turned off."))
        let model = makeModel(transport)
        await model.load(course: .downriver, hole: 7, competitionMode: false)
        XCTAssertEqual(model.state(course: .downriver, hole: 7), .unavailable(reason: .disabled))
    }

    func testHoleWithoutSurveyIsQuietNoData() async {
        let transport = PathTransport()
        transport.mapReply = (404, errorBody("surveys_no_data", "No survey for this hole."))
        let model = makeModel(transport)
        await model.load(course: .esmeralda, hole: 3, competitionMode: false)
        XCTAssertEqual(model.state(course: .esmeralda, hole: 3), .unavailable(reason: .noData))
    }

    func testAGreenFailureStillLeavesTheMap() async {
        let transport = PathTransport()
        transport.mapReply = (200, mapBody)
        transport.greenReply = (404, errorBody("surveys_no_data", "No green survey for this hole."))
        let model = makeModel(transport)
        await model.load(course: .downriver, hole: 7, competitionMode: false)
        guard case let .loaded(_, green) = model.state(course: .downriver, hole: 7) else {
            return XCTFail("expected loaded, got \(model.state(course: .downriver, hole: 7))")
        }
        XCTAssertNil(green)
    }

    // MARK: Prefetch (phase 10)

    func testPrefetchPostsOncePerCoursePerSession() async {
        let transport = PathTransport()
        transport.prefetchReply = (202, envelope(#"{"state":"running","done":0,"total":36,"failed":0}"#))
        let model = makeModel(transport)
        await model.prefetch(course: .downriver, competitionMode: false)
        await model.prefetch(course: .downriver, competitionMode: false)
        await model.prefetch(course: .esmeralda, competitionMode: false)
        let posts = transport.requests.filter { $0.method == "POST" }.map(\.url.path)
        XCTAssertEqual(posts, ["/api/v1/courses/downriver/prefetch",
                               "/api/v1/courses/esmeralda/prefetch"])
    }

    func testPrefetchIsSilentWhenLockedOfflineOrUnconfigured() async {
        let locked = makeModel(PathTransport())
        await locked.prefetch(course: .downriver, competitionMode: true)

        let unsignedTransport = PathTransport()
        let unsigned = makeModel(unsignedTransport, signedIn: false)
        await unsigned.prefetch(course: .downriver, competitionMode: false)

        let noClient = CourseSurveyModel(client: nil)
        await noClient.prefetch(course: .downriver, competitionMode: false)

        XCTAssertTrue(unsignedTransport.requests.isEmpty)
    }

    func testPrefetchFailureIsSwallowedAndNotRetried() async {
        let transport = PathTransport()
        transport.prefetchReply = (503, errorBody("surveys_budget_exhausted", "The monthly survey budget is spent."))
        let model = makeModel(transport)
        await model.prefetch(course: .downriver, competitionMode: false)
        await model.prefetch(course: .downriver, competitionMode: false)
        XCTAssertEqual(transport.requests.count, 1)
        // A failed prefetch must not poison the per-hole loads.
        XCTAssertEqual(model.state(course: .downriver, hole: 1), .loading)
    }
}
