import Foundation
import XCTest
@testable import SpokaneGolfCore

/// Framing math and elevation tags for the satellite hole view. Synthetic coordinates only: no survey data is
/// committed to this public repo.
final class SurveyHoleFrameTests: XCTestCase {
    private let tee = SyncSurveyPoint(latitude: 47.68, longitude: -117.47)

    private func east(of point: SyncSurveyPoint, meters: Double) -> SyncSurveyPoint {
        SurveyProjection(reference: point, rotationRadians: 0).unproject(SurveyXY(x: meters, y: 0))
    }

    func testUnprojectInvertsProject() {
        let projection = SurveyProjection(reference: tee, rotationRadians: 1.1)
        let point = SyncSurveyPoint(latitude: 47.683, longitude: -117.466)
        let back = projection.unproject(projection.project(point))
        XCTAssertEqual(back.latitude, point.latitude, accuracy: 1e-9)
        XCTAssertEqual(back.longitude, point.longitude, accuracy: 1e-9)
    }

    func testHeadingFollowsTheHole() {
        let green = east(of: tee, meters: 400)
        XCTAssertEqual(SurveyHoleFrame.make(tee: tee, green: green, shapes: []).headingDegrees, 90, accuracy: 0.01)
        let north = SyncSurveyPoint(latitude: 47.683, longitude: -117.47)
        XCTAssertEqual(SurveyHoleFrame.make(tee: tee, green: north, shapes: []).headingDegrees, 0, accuracy: 0.01)
        let west = east(of: tee, meters: -300)
        XCTAssertEqual(SurveyHoleFrame.make(tee: tee, green: west, shapes: []).headingDegrees, 270, accuracy: 0.01)
    }

    func testFrameCoversTheHoleWithPaddingAndCentresOnIt() {
        let green = east(of: tee, meters: 400)
        let frame = SurveyHoleFrame.make(tee: tee, green: green, shapes: [], paddingMeters: 20)
        XCTAssertEqual(frame.lengthMeters, 440, accuracy: 0.5)
        XCTAssertEqual(frame.widthMeters, 40, accuracy: 0.5)
        let middle = east(of: tee, meters: 200)
        XCTAssertEqual(frame.center.latitude, middle.latitude, accuracy: 1e-7)
        XCTAssertEqual(frame.center.longitude, middle.longitude, accuracy: 1e-7)
    }

    func testPointAlongTheLineAndArcRadius() throws {
        let green = east(of: tee, meters: 400)
        let mid = try XCTUnwrap(SurveyHoleFrame.point(along: [tee, green], meters: 100))
        let local = SurveyProjection(reference: tee, rotationRadians: 0)
        XCTAssertEqual(local.project(mid).x, 100, accuracy: 0.01)
        XCTAssertEqual(SurveyHoleFrame.point(along: [tee, green], meters: 9_999), green)

        let frame = SurveyHoleFrame.make(tee: tee, green: green, shapes: [])
        let arc = frame.arc(yards: 150, around: green, toward: tee)
        XCTAssertEqual(arc.count, 25)
        for point in arc {
            XCTAssertEqual(local.project(point).distance(to: local.project(green)), 150 * 0.9144, accuracy: 0.05)
        }
        XCTAssertTrue(frame.arc(yards: 500, around: green, toward: tee).isEmpty)
    }

    func testElevationCalloutsKeepTheGreenAndOnlyMeaningfulExtremes() throws {
        let json = """
        { "tee": { "elevationFt": 1000 }, "greenCenter": { "elevationFt": 1014 }, "netChangeFt": 14.2,
          "profile": [ { "yards": 0, "ftFromTee": 0 }, { "yards": 100, "ftFromTee": -6.4 }, { "yards": 200, "ftFromTee": 2 },
                       { "yards": 300, "ftFromTee": null }, { "yards": 400, "ftFromTee": 14.2 } ],
          "attribution": ["Elevation: public lidar"], "fetchedAt": "2026-12-17T18:00:00Z", "cached": false }
        """
        let elevation = try SpokaneSync.decoder().decode(SyncSurveyElevation.self, from: Data(json.utf8))
        let tags = elevation.callouts()
        XCTAssertEqual(tags.map(\.kind), [.green, .low])
        XCTAssertEqual(tags.map(\.label), ["+14 ft", "-6 ft"])
        XCTAssertEqual(tags.last?.yardsFromTee, 100)
    }
}
