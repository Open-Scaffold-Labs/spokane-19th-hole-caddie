import XCTest
@testable import SpokaneGolfCore

final class AllowlistTests: XCTestCase {
    func testExactlyFourCoursesWithExpectedIDsAndNames() {
        XCTAssertEqual(SpokaneCourse.allCases.count, 4)
        XCTAssertEqual(SpokaneCourseAllowlist.allowedCourseIDs, ["downriver", "esmeralda", "indian-canyon", "creek-at-qualchan"])
        XCTAssertEqual(SpokaneCourse.downriver.displayName, "Downriver")
        XCTAssertEqual(SpokaneCourse.esmeralda.displayName, "Esmeralda")
        XCTAssertEqual(SpokaneCourse.indianCanyon.displayName, "Indian Canyon")
        XCTAssertEqual(SpokaneCourse.creekAtQualchan.displayName, "The Creek at Qualchan")
    }

    func testAllFourCoursesAcceptedForEveryActivity() throws {
        for activity in GolfActivity.allCases {
            for course in SpokaneCourse.allCases {
                XCTAssertEqual(try SpokaneCourseAllowlist.validateCourseID(course.rawValue, for: activity), course)
            }
        }
    }

    func testRejectedIDsForEveryActivity() {
        let rejected = ["", " ", "DOWNRIVER", "Downriver", "downriver ", " downriver", "pebble", "custom-course", "custom", "manito",
                        UUID().uuidString, "indian_canyon", "creek"]
        for activity in GolfActivity.allCases {
            for id in rejected {
                XCTAssertThrowsError(try SpokaneCourseAllowlist.validateCourseID(id, for: activity), "\(id) for \(activity)") { error in
                    XCTAssertEqual(error as? CourseAccessError, .notASpokaneMunicipalCourse(id))
                }
            }
        }
    }

    func testRoundInitRejectsNonSpokaneCourse() {
        XCTAssertThrowsError(try Round(id: "r", title: "t", courseID: "pebble", date: Date(), players: []))
        XCTAssertNoThrow(try Round(id: "r", title: "t", courseID: "esmeralda", date: Date(), players: []))
    }

    func testDecodingUnknownCourseFails() {
        XCTAssertThrowsError(try JSONDecoder().decode(SpokaneCourse.self, from: Data("\"pebble\"".utf8)))
    }

    func testEachCourseHas18HolesAndNoSampleData() {
        for course in SpokaneCourse.allCases {
            let holes = course.holes
            XCTAssertEqual(holes.map(\.number), Array(1...18), course.displayName)
            XCTAssertFalse(course.isSampleData)
            XCTAssertFalse(holes.contains(where: \.isSampleData))
            XCTAssertTrue(holes.compactMap(\.par).allSatisfy { (3...5).contains($0) }, course.displayName)
        }
    }

    func testHoleLookup() {
        XCTAssertEqual(SpokaneCourse.downriver.hole(1)?.par, 5)
        XCTAssertEqual(SpokaneCourse.downriver.hole(2)?.par, 3)
        XCTAssertNil(SpokaneCourse.downriver.hole(0))
        XCTAssertNil(SpokaneCourse.downriver.hole(19))
    }

    func testSampleCaddieNotesAreLabeledAndStable() {
        let hole = SpokaneCourse.downriver.holes[0]
        XCTAssertTrue(CaddieSampleNotes.pin(for: hole).hasPrefix("Pin: "))
        XCTAssertEqual(CaddieSampleNotes.pin(for: hole), CaddieSampleNotes.pin(for: hole))
        XCTAssertFalse(CaddieSampleNotes.clubTendency(for: hole).isEmpty)
        XCTAssertEqual(CaddieSampleNotes.sampleLabel, "Sample")
    }
}
