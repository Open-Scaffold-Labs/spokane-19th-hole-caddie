import XCTest
@testable import SpokaneGolfCore

/// The four City of Spokane courses against their published sources (data/spokane-courses-verified.json).
final class CourseDataTests: XCTestCase {
    func testCityPublishedParAndYards() {
        XCTAssertEqual(SpokaneCourse.downriver.par, 71)
        XCTAssertEqual(SpokaneCourse.esmeralda.par, 70)
        XCTAssertEqual(SpokaneCourse.indianCanyon.par, 71)
        XCTAssertEqual(SpokaneCourse.creekAtQualchan.par, 72)
        XCTAssertEqual(SpokaneCourse.allCases.map(\.cityYards), [6130, 6331, 6255, 6559])
    }

    func testCityPageURLsAreOfficial() {
        for course in SpokaneCourse.allCases {
            XCTAssertEqual(course.cityPageURL.host, "my.spokanecity.org")
            XCTAssertTrue(course.cityPageURL.path.hasPrefix("/golf/"))
        }
    }

    func testCityRatingsAndSlopes() {
        func r(_ c: SpokaneCourse, _ tee: String, _ g: RatingGender) -> TeeRating? {
            c.ratings.first { $0.tee == tee && $0.gender == g }
        }
        XCTAssertEqual(SpokaneCourse.allCases.map { $0.ratings.count }, [4, 5, 6, 8])
        XCTAssertEqual(r(.downriver, "blue", .men)?.courseRatingTenths, 691)
        XCTAssertEqual(r(.downriver, "blue", .men)?.slope, 116)
        XCTAssertEqual(r(.esmeralda, "red", .women)?.slope, 112)
        XCTAssertEqual(r(.indianCanyon, "blue", .women)?.courseRating, 75.1)
        XCTAssertEqual(r(.indianCanyon, "blue", .women)?.slope, 136)
        XCTAssertEqual(r(.creekAtQualchan, "short-white", .men)?.courseRatingTenths, 685)
        XCTAssertEqual(r(.creekAtQualchan, "blue", .women)?.slope, 138)
        for course in SpokaneCourse.allCases {
            XCTAssertTrue(course.ratings.allSatisfy { (55...155).contains($0.slope) && (500...850).contains($0.courseRatingTenths) })
        }
    }

    func testHoleParsAddUpToCityParWhereOpenStreetMapIsComplete() {
        for course in [SpokaneCourse.downriver, .indianCanyon, .creekAtQualchan] {
            XCTAssertTrue(course.hasCompleteVerifiedHolePars, course.displayName)
            XCTAssertEqual(course.holes.compactMap(\.par).reduce(0, +), course.par, course.displayName)
            XCTAssertTrue(course.holes.allSatisfy { $0.parSource == .openStreetMapCrossCheckedWithCityTotal })
        }
        XCTAssertEqual(SpokaneCourse.downriver.holes.map { $0.par ?? 0 }, [5, 3, 4, 4, 4, 3, 5, 3, 4, 4, 4, 3, 5, 5, 4, 3, 4, 4])
        XCTAssertEqual(SpokaneCourse.indianCanyon.holes.map { $0.par ?? 0 }, [5, 5, 4, 3, 4, 4, 4, 3, 4, 4, 3, 5, 3, 4, 4, 4, 4, 4])
        XCTAssertEqual(SpokaneCourse.creekAtQualchan.holes.map { $0.par ?? 0 }, [4, 4, 5, 3, 5, 4, 3, 4, 4, 4, 3, 4, 4, 3, 4, 5, 4, 5])
    }

    func testEsmeraldaIsHonestlyIncomplete() {
        let esm = SpokaneCourse.esmeralda
        XCTAssertFalse(esm.hasCompleteVerifiedHolePars)
        XCTAssertEqual(esm.holes.filter { $0.par != nil }.map(\.number), [3, 6, 13])
        XCTAssertTrue(esm.holes.compactMap(\.parSource).allSatisfy { $0 == .openStreetMapUnconfirmed })
        XCTAssertTrue(esm.needsCityConfirmation)
    }

    func testNothingUnpublishedIsFilledIn() {
        for course in SpokaneCourse.allCases {
            XCTAssertFalse(course.hasPublishedStrokeIndexes)
            XCTAssertTrue(course.holes.allSatisfy { $0.strokeIndex == nil && $0.yards.isEmpty })
            XCTAssertTrue(course.needsCityConfirmation)
            XCTAssertTrue(course.holes.filter { $0.par == nil }.allSatisfy { $0.parSource == nil })
        }
    }

    func testUSGSElevationCoverage() {
        XCTAssertEqual(SpokaneCourse.allCases.map { c in c.holes.filter { $0.elevationDeltaFeet != nil }.count }, [18, 3, 18, 18])
        // Indian Canyon is built on a canyon wall: hole 1 drops 160.1 ft from tee to green.
        XCTAssertEqual(SpokaneCourse.indianCanyon.hole(1)?.elevationDeltaFeet ?? 0, -160.1, accuracy: 0.0001)
        for course in SpokaneCourse.allCases {
            for hole in course.holes {
                if let tee = hole.teeElevationFeet { XCTAssertTrue((1500...2400).contains(tee), "\(course) \(hole.number)") }
                if let green = hole.greenElevationFeet { XCTAssertTrue((1500...2400).contains(green), "\(course) \(hole.number)") }
            }
        }
    }

    func testOpenStreetMapHoleLinesArePresentAndPlausible() {
        for course in SpokaneCourse.allCases {
            for hole in course.holes {
                if let yards = hole.osmLineYards {
                    XCTAssertTrue((80...650).contains(yards), "\(course) \(hole.number)")
                    XCTAssertNotNil(hole.par)
                }
            }
        }
    }

    func testAttributionNamesEverySource() {
        let a = SpokaneCourse.dataAttribution
        XCTAssertTrue(a.contains("City of Spokane"))
        XCTAssertTrue(a.contains("© OpenStreetMap contributors"))
        XCTAssertTrue(a.contains("ODbL"))
        XCTAssertTrue(a.contains("USGS"))
    }
}
