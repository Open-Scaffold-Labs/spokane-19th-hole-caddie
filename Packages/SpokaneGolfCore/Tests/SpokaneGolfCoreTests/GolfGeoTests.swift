import XCTest
@testable import SpokaneGolfCore

final class GolfGeoTests: XCTestCase {
    func testOneDegreeOfLatitudeAtTheEquator() {
        let meters = GolfGeo.distanceMeters(from: GeoPoint(latitude: 0, longitude: 0), to: GeoPoint(latitude: 1, longitude: 0))
        XCTAssertEqual(meters, 110_574.4, accuracy: 5)
    }

    func testOneDegreeOfLongitudeAtTheEquator() {
        let meters = GolfGeo.distanceMeters(from: GeoPoint(latitude: 0, longitude: 0), to: GeoPoint(latitude: 0, longitude: 1))
        XCTAssertEqual(meters, 111_319.5, accuracy: 5)
    }

    func testKnownLongDistance() {
        // Flinders Peak to Buninyong, the classic geodesy test pair: 54972.271 m.
        let a = GeoPoint(latitude: -37.9510334, longitude: 144.4248679)
        let b = GeoPoint(latitude: -37.6528211, longitude: 143.9264955)
        XCTAssertEqual(GolfGeo.distanceMeters(from: a, to: b), 54_972.271, accuracy: 0.5)
    }

    func testSamePointAndSymmetry() {
        let a = GeoPoint(latitude: 47.6869721, longitude: -117.4658582)
        let b = GeoPoint(latitude: 47.6837365, longitude: -117.4661148)
        XCTAssertEqual(GolfGeo.distanceMeters(from: a, to: a), 0)
        XCTAssertEqual(GolfGeo.distanceMeters(from: a, to: b), GolfGeo.distanceMeters(from: b, to: a), accuracy: 0.001)
    }

    func testDownriverHoleOneTeeToGreenMatchesTheMapLine() throws {
        let hole = try XCTUnwrap(SpokaneGreenPoints.table[.downriver]?[1])
        let yards = GolfGeo.distanceYards(from: hole.tee, to: hole.green)
        // The OSM hole line bends, so the straight tee-to-green distance is a little shorter than its 436 yd length.
        XCTAssertLessThanOrEqual(yards, 436)
        XCTAssertGreaterThan(yards, 380)
    }

    func testBearingAndOffsetAgree() {
        let origin = GeoPoint(latitude: 47.68, longitude: -117.46)
        let east = GolfGeo.offset(origin, bearingDegrees: 90, meters: 100)
        XCTAssertEqual(GolfGeo.distanceMeters(from: origin, to: east), 100, accuracy: 0.5)
        XCTAssertEqual(GolfGeo.bearingDegrees(from: origin, to: east), 90, accuracy: 0.1)
        let north = GolfGeo.offset(origin, bearingDegrees: 0, meters: 50)
        XCTAssertEqual(GolfGeo.bearingDegrees(from: origin, to: north), 0, accuracy: 0.1)
    }

    func testGreenDistancesFromAPointOnTheGreenAreAboutZeroWithFrontBackSpread() throws {
        let hole = try XCTUnwrap(SpokaneGreenPoints.table[.downriver]?[1])
        let d = try XCTUnwrap(GreenDistanceCalculator.distances(from: hole.green, course: .downriver, hole: 1))
        XCTAssertEqual(d.center, 0)
        XCTAssertEqual(d.front, 0)
        XCTAssertEqual(d.back, 8)
        XCTAssertEqual(d.source, .gps)
        let far = GolfGeo.offset(hole.green, bearingDegrees: 180, meters: 150 * GolfGeo.metersPerYard)
        let fromBall = try XCTUnwrap(GreenDistanceCalculator.distances(from: far, course: .downriver, hole: 1))
        XCTAssertEqual(fromBall.center, 150, accuracy: 1)
        XCTAssertEqual(fromBall.front, fromBall.center - 8)
        XCTAssertEqual(fromBall.back, fromBall.center + 8)
    }

    func testEsmeraldaUnmappedHolesHaveNoGPSDistance() {
        let somewhere = GeoPoint(latitude: 47.7, longitude: -117.4)
        XCTAssertNil(GreenDistanceCalculator.distances(from: somewhere, course: .esmeralda, hole: 1))
        XCTAssertNotNil(GreenDistanceCalculator.distances(from: somewhere, course: .esmeralda, hole: 3))
    }

    func testDistancesFromTeeUseTheMapLine() throws {
        let d = try XCTUnwrap(GreenDistanceCalculator.distancesFromTee(course: .downriver, hole: 2))
        XCTAssertEqual(d.center, 181)
        XCTAssertEqual(d.source, .teeMapLine)
        XCTAssertNil(GreenDistanceCalculator.distancesFromTee(course: .esmeralda, hole: 1))
    }

    func testRemainingElevationScalesWithRemainingHoleLine() throws {
        let full = try XCTUnwrap(GreenDistanceCalculator.remainingElevationDeltaFeet(course: .downriver, hole: 1, yardsToGreen: 436))
        XCTAssertEqual(full, -39, accuracy: 0.01)
        let half = try XCTUnwrap(GreenDistanceCalculator.remainingElevationDeltaFeet(course: .downriver, hole: 1, yardsToGreen: 218))
        XCTAssertEqual(half, -19.5, accuracy: 0.01)
        let beyond = try XCTUnwrap(GreenDistanceCalculator.remainingElevationDeltaFeet(course: .downriver, hole: 1, yardsToGreen: 900))
        XCTAssertEqual(beyond, -39, accuracy: 0.01)
        XCTAssertNil(GreenDistanceCalculator.remainingElevationDeltaFeet(course: .esmeralda, hole: 1, yardsToGreen: 100))
    }

    func testIsOnCourse() throws {
        let hole = try XCTUnwrap(SpokaneGreenPoints.table[.downriver]?[1])
        XCTAssertTrue(GreenDistanceCalculator.isOnCourse(hole.tee, course: .downriver))
        XCTAssertFalse(GreenDistanceCalculator.isOnCourse(GeoPoint(latitude: 40, longitude: -100), course: .downriver))
    }

    // MARK: GPS burst

    private func fix(_ accuracy: Double, age: TimeInterval, lat: Double = 47.0, now: Date) -> GPSFix {
        GPSFix(point: GeoPoint(latitude: lat, longitude: -117.0), horizontalAccuracyMeters: accuracy, timestamp: now.addingTimeInterval(-age))
    }

    func testBurstTakesMedianOfBestThree() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fixes = [fix(3, age: 1, lat: 47.00001, now: now), fix(4, age: 2, lat: 47.00003, now: now), fix(5, age: 1, lat: 47.00002, now: now), fix(15, age: 1, lat: 47.5, now: now)]
        guard case let .fix(point, accuracy) = GPSBurst.resolve(fixes, now: now) else { return XCTFail("expected a fix") }
        XCTAssertEqual(point.latitude, 47.00002, accuracy: 1e-9)
        XCTAssertEqual(accuracy, 3)
    }

    func testBurstIsWeakAboveTwentyMetersOrWhenStale() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(GPSBurst.resolve([fix(25, age: 1, now: now)], now: now), .weak)
        XCTAssertEqual(GPSBurst.resolve([fix(3, age: 9, now: now)], now: now), .weak, "fixes older than 5 s are rejected")
        XCTAssertEqual(GPSBurst.resolve([], now: now), .weak)
        XCTAssertEqual(GPSBurst.resolve([fix(-1, age: 1, now: now)], now: now), .weak, "negative accuracy means invalid")
        if case .fix = GPSBurst.resolve([fix(20, age: 1, now: now)], now: now) {} else { XCTFail("20 m is the limit and still usable") }
    }

    func testBurstStopsEarlyAfterThreeGoodFixes() {
        let now = Date()
        XCTAssertFalse(GPSBurst.hasEnoughGoodFixes([fix(4, age: 0, now: now), fix(5, age: 0, now: now)]))
        XCTAssertTrue(GPSBurst.hasEnoughGoodFixes([fix(4, age: 0, now: now), fix(5, age: 0, now: now), fix(2, age: 0, now: now)]))
        XCTAssertFalse(GPSBurst.hasEnoughGoodFixes([fix(4, age: 0, now: now), fix(5, age: 0, now: now), fix(6, age: 0, now: now)]))
    }
}
