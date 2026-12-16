import XCTest
import SpokaneGolfCore
@testable import Spokane19thHoleCaddie

/// Phase 8 course surveys: the Play-tab model's gating and fallbacks, against a scripted server. No network.
@MainActor
final class CourseSurveyModelTests: XCTestCase {
    /// Replies by URL path (the model asks for the map and the green concurrently, so order is not guaranteed).
    final class PathTransport: SpokaneHTTPTransport, @unchecked Sendable {
        private let lock = NSLock()
        private(set) var paths: [String] = []
        var mapReply: (status: Int, body: String) = (500, "{}")
        var greenReply: (status: Int, body: String) = (500, "{}")

        func send(_ request: SpokaneHTTPRequest) async throws -> SpokaneHTTPResponse {
            let path = request.url.path
            lock.withLock { paths.append(path) }
            let reply = path.hasSuffix("/map") ? mapReply : greenReply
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
        XCTAssertEqual(Set(transport.paths), ["/api/v1/courses/downriver/surveys/holes/7/map",
                                              "/api/v1/courses/downriver/surveys/holes/7/green"])
        // A second load serves the in-memory entry: no new requests.
        await model.load(course: .downriver, hole: 7, competitionMode: false)
        XCTAssertEqual(transport.paths.count, 2)
        // A different hole is its own entry.
        await model.load(course: .downriver, hole: 8, competitionMode: false)
        XCTAssertEqual(transport.paths.count, 4)
    }

    func testBudgetExhaustedFallsBackWithItsReason() async {
        let transport = PathTransport()
        transport.mapReply = (503, errorBody("surveys_budget_exhausted", "The monthly survey budget is spent."))
        let model = makeModel(transport)
        await model.load(course: .downriver, hole: 7, competitionMode: false)
        XCTAssertEqual(model.state(course: .downriver, hole: 7), .unavailable(reason: .budgetExhausted))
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
}
