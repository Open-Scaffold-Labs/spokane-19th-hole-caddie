import XCTest
@testable import SpokaneGolfCore

final class SpokaneSatelliteHoleMapTests: XCTestCase {
    /// Every hole with mapped tee and green points yields a satellite map on the real coordinates, with a non-zero
    /// tee-to-green distance and a valid frame whose heading is the tee-to-green bearing (hole plays up the screen).
    func testEveryMappedHoleProducesACoordinateBackedSatelliteMap() throws {
        var built = 0
        var missing: [String] = []
        for course in SpokaneCourse.allCases {
            for hole in 1...18 {
                guard let points = SpokaneGreenPoints.table[course]?[hole] else {
                    XCTAssertNil(SpokaneSatelliteHoleMap.map(course: course, hole: hole))
                    XCTAssertFalse(SpokaneSatelliteHoleMap.isAvailable(course: course, hole: hole))
                    missing.append("\(course.rawValue)-\(hole)")
                    continue
                }
                let map = try XCTUnwrap(SpokaneSatelliteHoleMap.map(course: course, hole: hole), "\(course.rawValue) \(hole)")
                let data = try XCTUnwrap(map.hole)
                let tee = try XCTUnwrap(data.tee)
                let green = try XCTUnwrap(data.green?.center)
                XCTAssertEqual(tee.latitude, points.teeLat, accuracy: 1e-9)
                XCTAssertEqual(tee.longitude, points.teeLon, accuracy: 1e-9)
                XCTAssertEqual(green.latitude, points.greenLat, accuracy: 1e-9)
                XCTAssertEqual(green.longitude, points.greenLon, accuracy: 1e-9)
                for p in [tee, green] {
                    XCTAssertTrue((47.5...47.8).contains(p.latitude), "\(course.rawValue) \(hole) latitude \(p.latitude)")
                    XCTAssertTrue((-117.6 ... -117.3).contains(p.longitude), "\(course.rawValue) \(hole) longitude \(p.longitude)")
                }
                let yards = GolfGeo.distanceYards(from: points.tee, to: points.green)
                XCTAssertGreaterThan(yards, 50, "\(course.rawValue) \(hole) tee-to-green \(yards) yd")
                XCTAssertLessThan(yards, 700, "\(course.rawValue) \(hole) tee-to-green \(yards) yd")
                XCTAssertEqual(data.centerline, [tee, green])
                XCTAssertNil(map.fairway)
                XCTAssertNil(map.greenShape)
                XCTAssertNil(map.bunkers)
                XCTAssertNil(map.water)

                let frame = SurveyHoleFrame.make(tee: tee, green: green, shapes: [], paddingMeters: 22)
                XCTAssertTrue(frame.headingDegrees >= 0 && frame.headingDegrees < 360)
                XCTAssertTrue(frame.lengthMeters.isFinite && frame.lengthMeters > 0)
                XCTAssertTrue(frame.widthMeters.isFinite && frame.widthMeters > 0)
                // The tee projects below the green along the playing line, so the hole plays up the screen.
                XCTAssertLessThan(frame.projection.project(tee).y, frame.projection.project(green).y)
                XCTAssertEqual(frame.projection.project(tee).x, frame.projection.project(green).x, accuracy: 1e-6)
                // Round trip back to coordinates.
                let back = frame.projection.unproject(frame.projection.project(green))
                XCTAssertEqual(back.latitude, green.latitude, accuracy: 1e-7)
                XCTAssertEqual(back.longitude, green.longitude, accuracy: 1e-7)
                // Yardage arcs exist on holes long enough for a 100-yard ring.
                if yards > 140 {
                    XCTAssertFalse(frame.arc(yards: 100, around: green, toward: tee).isEmpty, "\(course.rawValue) \(hole)")
                }
                built += 1
            }
        }
        XCTAssertEqual(built, 57, "mapped holes: Downriver 18, Indian Canyon 18, Qualchan 18, Esmeralda 3")
        XCTAssertEqual(missing.count, 15)
        XCTAssertTrue(missing.allSatisfy { $0.hasPrefix("esmeralda-") })
        for course in [SpokaneCourse.downriver, .indianCanyon, .creekAtQualchan] {
            XCTAssertEqual((1...18).filter { SpokaneSatelliteHoleMap.isAvailable(course: course, hole: $0) }.count, 18)
        }
    }

    func testHolesOutsideOneToEighteenHaveNoMap() {
        XCTAssertNil(SpokaneSatelliteHoleMap.map(course: .downriver, hole: 0))
        XCTAssertNil(SpokaneSatelliteHoleMap.map(course: .downriver, hole: 19))
    }
}
