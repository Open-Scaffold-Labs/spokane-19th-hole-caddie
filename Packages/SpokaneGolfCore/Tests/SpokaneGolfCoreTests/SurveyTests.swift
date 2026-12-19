import Foundation
import XCTest
@testable import SpokaneGolfCore

/// Wire-model decoding against the exact JSON shapes the survey proxy emits (server/tests covers the server side).
final class SurveyModelsTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try SpokaneSync.decoder().decode(type, from: Data(json.utf8))
    }

    private let mapJSON = """
    {
      "get_hole": {
        "par": 4, "yards": 401,
        "tee": { "latitude": 47.686972, "longitude": -117.465858 },
        "green": {
          "front": { "latitude": 47.683829, "longitude": -117.466210 },
          "center": { "latitude": 47.683735, "longitude": -117.466116 },
          "back": { "latitude": 47.683650, "longitude": -117.466007 },
          "depthYards": 27
        },
        "centerline": [
          { "latitude": 47.686972, "longitude": -117.465858 },
          { "latitude": 47.685000, "longitude": -117.466000 },
          { "latitude": 47.683735, "longitude": -117.466116 }
        ],
        "attribution": "© OpenStreetMap contributors",
        "license": "ODbL-1.0"
      },
      "get_green_shape": { "features": { "type": "FeatureCollection", "features": [
        { "type": "Feature", "properties": {}, "geometry": { "type": "Polygon", "coordinates": [[
          [-117.466135, 47.683843], [-117.466067, 47.683828], [-117.465986, 47.683768], [-117.466135, 47.683843]
        ]] } }
      ] } },
      "get_fairway": null,
      "get_bunkers": { "features": { "type": "FeatureCollection", "features": [] } },
      "get_water": null,
      "attribution": ["© OpenStreetMap contributors", "ODbL-1.0", "Provider terms: https://example.invalid/terms"],
      "fetchedAt": "2026-12-17T05:32:41.123Z",
      "cached": true
    }
    """

    func testHoleMapDecodesSectionsAndMetadata() throws {
        let map = try decode(SyncSurveyHoleMap.self, mapJSON)
        XCTAssertEqual(map.hole?.par, 4)
        XCTAssertEqual(map.hole?.yards, 401)
        XCTAssertEqual(map.hole?.tee, SyncSurveyPoint(latitude: 47.686972, longitude: -117.465858))
        XCTAssertEqual(map.hole?.green?.depthYards, 27)
        XCTAssertEqual(map.hole?.centerline?.count, 3)
        XCTAssertEqual(map.greenShape?.features.count, 1)
        XCTAssertNil(map.fairway)
        XCTAssertNil(map.water)
        XCTAssertEqual(map.bunkers?.features.isEmpty, true)
        XCTAssertTrue(map.cached)
        XCTAssertEqual(map.attribution.count, 3)
        // Fractional-seconds ISO date must parse, not throw.
        XCTAssertEqual(map.fetchedAt.timeIntervalSince1970, 1_797_485_561.123, accuracy: 1)
    }

    func testGeometryNormalisesPolygonsAndMultiPolygons() throws {
        let map = try decode(SyncSurveyHoleMap.self, mapJSON)
        let polygon = try XCTUnwrap(map.greenShape?.features.first?.geometry)
        XCTAssertEqual(polygon.type, "Polygon")
        XCTAssertEqual(polygon.polygons.count, 1)
        // GeoJSON positions are [longitude, latitude]; the model flips them to named coordinates.
        XCTAssertEqual(polygon.polygons[0][0].first, SyncSurveyPoint(latitude: 47.683843, longitude: -117.466135))

        let multi = try decode(SyncSurveyGeometry.self, """
        { "type": "MultiPolygon", "coordinates": [
          [[[-117.4, 47.6], [-117.5, 47.6], [-117.4, 47.6]]],
          [[[-117.6, 47.7], [-117.7, 47.7], [-117.6, 47.7]]]
        ] }
        """)
        XCTAssertEqual(multi.polygons.count, 2)
        XCTAssertEqual(multi.polygons[1][0].first, SyncSurveyPoint(latitude: 47.7, longitude: -117.6))
    }

    func testGreenDecodesGridOutlineAndMetadata() throws {
        let green = try decode(SyncSurveyGreen.self, """
        {
          "grid": {
            "rows": 3, "columns": 4,
            "cellSizeM": { "east": 0.75, "north": 0.75 },
            "cornersLngLat": {
              "nw": [-117.4662755, 47.6838479], "ne": [-117.4659558, 47.6838492],
              "se": [-117.4659538, 47.6836266], "sw": [-117.4662736, 47.6836253]
            },
            "heightsCm": [[10, 11, 12, 13], [9, 10, 11, 12], [8, 9, 10, 11]],
            "greenMask": ["0110", "0111", "0110"],
            "downsampleFactor": 1
          },
          "outline": { "type": "Polygon", "coordinates": [[[-117.466, 47.684], [-117.465, 47.684], [-117.466, 47.684]]] },
          "reliefOnGreenFt": 1.4,
          "attribution": ["© OpenStreetMap contributors"],
          "fetchedAt": "2026-12-17T05:32:41Z",
          "cached": false
        }
        """)
        XCTAssertEqual(green.grid.rows, 3)
        XCTAssertEqual(green.grid.columns, 4)
        XCTAssertEqual(green.grid.cellSizeM.east, 0.75)
        XCTAssertEqual(green.grid.cornersLngLat.sw, [-117.4662736, 47.6836253])
        XCTAssertTrue(green.grid.isGreen(row: 0, column: 1))
        XCTAssertFalse(green.grid.isGreen(row: 0, column: 0))
        XCTAssertFalse(green.grid.isGreen(row: 9, column: 9))
        XCTAssertEqual(green.grid.height(row: 2, column: 3), 11)
        XCTAssertNil(green.grid.height(row: 3, column: 0))
        XCTAssertEqual(green.reliefOnGreenFt, 1.4)
        XCTAssertEqual(green.outline?.polygons.count, 1)
        // Whole-second ISO dates must parse too.
        XCTAssertEqual(green.fetchedAt.timeIntervalSince1970, 1_797_485_561, accuracy: 1)
    }
}

final class SurveyProjectionTests: XCTestCase {
    private let tee = SyncSurveyPoint(latitude: 47.686972, longitude: -117.465858)
    private let green = SyncSurveyPoint(latitude: 47.683735, longitude: -117.466116)

    func testGreenLandsDueNorthOfTee() {
        let projection = SurveyProjection.teeToGreen(tee: tee, green: green)
        let projectedTee = projection.project(tee)
        let projectedGreen = projection.project(green)
        XCTAssertEqual(projectedTee.x, 0, accuracy: 0.0001)
        XCTAssertEqual(projectedTee.y, 0, accuracy: 0.0001)
        // Straight ahead: no sideways offset, and y is the full tee-to-green carry.
        XCTAssertEqual(projectedGreen.x, 0, accuracy: 0.01)
        XCTAssertGreaterThan(projectedGreen.y, 300)
        let unrotated = SurveyProjection(reference: tee, rotationRadians: 0).project(green)
        XCTAssertEqual(projectedGreen.y, (unrotated.x * unrotated.x + unrotated.y * unrotated.y).squareRoot(), accuracy: 0.01)
    }

    func testDistancesSurviveRotation() {
        let projection = SurveyProjection.teeToGreen(tee: tee, green: green)
        let a = projection.project(SyncSurveyPoint(latitude: 47.685, longitude: -117.466))
        let b = projection.project(SyncSurveyPoint(latitude: 47.684, longitude: -117.4655))
        let rotated = a.distance(to: b)
        let plain = SurveyProjection(reference: tee, rotationRadians: 0)
        let expected = plain.project(SyncSurveyPoint(latitude: 47.685, longitude: -117.466))
            .distance(to: plain.project(SyncSurveyPoint(latitude: 47.684, longitude: -117.4655)))
        XCTAssertEqual(rotated, expected, accuracy: 0.0001)
        // ~111 m per 0.001° of latitude: sanity scale check.
        XCTAssertGreaterThan(rotated, 100)
        XCTAssertLessThan(rotated, 200)
    }
}

final class SurveyGreenAnalyticsTests: XCTestCase {
    private func grid(heights: [[Int]], mask: [String]) -> SyncSurveyGreenGrid {
        SyncSurveyGreenGrid(
            rows: heights.count, columns: heights.first?.count ?? 0,
            cellSizeM: SyncSurveyGreenGrid.CellSize(east: 1, north: 1),
            cornersLngLat: SyncSurveyGreenGrid.Corners(nw: [0, 0], ne: [0, 0], se: [0, 0], sw: [0, 0]),
            heightsCm: heights, greenMask: mask, downsampleFactor: 1)
    }

    private let fullMask = ["11111", "11111", "11111", "11111", "11111"]

    func testFlatGreenHasNoSlope() {
        let slopes = SurveyGreenAnalytics.slopes(grid: grid(heights: Array(repeating: Array(repeating: 20, count: 5), count: 5), mask: fullMask))
        XCTAssertEqual(slopes[2][2]?.magnitudePercent, 0)
    }

    func testTiltedPlaneHasConstantSlopeFallingTheOtherWay() throws {
        // Rise 1 cm per cell toward the east over 1 m cells: a 1% slope, water running west.
        let heights = (0..<5).map { _ in (0..<5).map { 10 + $0 } }
        let slopes = SurveyGreenAnalytics.slopes(grid: grid(heights: heights, mask: fullMask))
        let centre = try XCTUnwrap(slopes[2][2])
        XCTAssertEqual(centre.magnitudePercent, 1, accuracy: 0.0001)
        XCTAssertLessThan(centre.downEast, -0.99)
        XCTAssertEqual(centre.downNorth, 0, accuracy: 0.0001)
    }

    func testOffGreenCellsAndEdgesHaveNoSlope() {
        var mask = fullMask
        mask[2] = "11011"
        let heights = Array(repeating: Array(repeating: 20, count: 5), count: 5)
        let slopes = SurveyGreenAnalytics.slopes(grid: grid(heights: heights, mask: mask))
        XCTAssertNil(slopes[2][2]) // masked out
        XCTAssertNil(slopes[0][0]) // corner has no neighbours
    }

    func testSeverityRampMatchesTheYardageBookCurve() {
        XCTAssertEqual(SurveyGreenAnalytics.severity(magnitudePercent: 0), 0)
        XCTAssertEqual(SurveyGreenAnalytics.severity(magnitudePercent: 4), 1)
        XCTAssertEqual(SurveyGreenAnalytics.severity(magnitudePercent: 8), 1)
        let mid = SurveyGreenAnalytics.severity(magnitudePercent: 2)
        XCTAssertGreaterThan(mid, 0.3)
        XCTAssertLessThan(mid, 0.6)
    }

    func testContoursWrapAPyramid() throws {
        // 5×5 dome peaking at 12 cm: the 10 cm contour must exist and stay inside the middle.
        let heights = [
            [0, 0, 0, 0, 0],
            [0, 6, 8, 6, 0],
            [0, 8, 12, 8, 0],
            [0, 6, 8, 6, 0],
            [0, 0, 0, 0, 0],
        ]
        let grid = grid(heights: heights, mask: fullMask)
        let levels = SurveyGreenAnalytics.contourLevelsCm(grid: grid)
        XCTAssertEqual(levels.map { $0.level }, [5, 10])
        XCTAssertEqual(levels.first?.major, false)
        XCTAssertEqual(levels.last?.major, true)
        let segments = SurveyGreenAnalytics.contourSegments(grid: grid, levelCm: 10)
        XCTAssertEqual(segments.count, 4)
        for segment in segments {
            XCTAssertGreaterThan(segment.fromColumn, 0.9)
            XCTAssertLessThan(segment.fromColumn, 3.1)
            XCTAssertGreaterThan(segment.toRow, 0.9)
            XCTAssertLessThan(segment.toRow, 3.1)
        }
    }
}
