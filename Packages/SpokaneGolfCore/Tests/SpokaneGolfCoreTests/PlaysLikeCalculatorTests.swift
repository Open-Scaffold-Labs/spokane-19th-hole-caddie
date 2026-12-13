import XCTest
@testable import SpokaneGolfCore

final class PlaysLikeCalculatorTests: XCTestCase {
    func testThreeFeetPerYardRoundedHalfAwayFromZero() {
        let calc = PlaysLikeCalculator()
        XCTAssertEqual(calc.playsLikeYards(elevationDeltaFeet: 0), 0)
        XCTAssertEqual(calc.playsLikeYards(elevationDeltaFeet: 30), 10)
        XCTAssertEqual(calc.playsLikeYards(elevationDeltaFeet: -30), -10)
        XCTAssertEqual(calc.playsLikeYards(elevationDeltaFeet: 4.4), 1)
        XCTAssertEqual(calc.playsLikeYards(elevationDeltaFeet: 4.5), 2)
        XCTAssertEqual(calc.playsLikeYards(elevationDeltaFeet: -4.5), -2)
        XCTAssertEqual(calc.playsLikeYards(elevationDeltaFeet: 1.4), 0)
        XCTAssertEqual(calc.playsLikeYards(elevationDeltaFeet: .nan), 0)
        XCTAssertEqual(calc.playsLikeYards(yards: 150, elevationDeltaFeet: 15), 155)
        XCTAssertEqual(calc.playsLikeYards(yards: 150, elevationDeltaFeet: -15), 145)
    }

    func testCompetitionModeDisablesAdjustment() {
        var calc = PlaysLikeCalculator(competitionMode: true)
        XCTAssertEqual(calc.playsLikeYards(elevationDeltaFeet: 90), 0)
        XCTAssertEqual(calc.playsLikeYards(yards: 432, elevationDeltaFeet: 89.6), 432)
        let hole = SpokaneCourse.indianCanyon.hole(18)!
        XCTAssertNil(calc.adjustment(for: hole), "competition mode must hide plays-like, not show Even")
        XCTAssertNil(calc.elevationDeltaFeet(for: hole), "competition mode must hide elevation")
        calc.competitionMode = false
        XCTAssertEqual(calc.elevationDeltaFeet(for: hole), hole.elevationDeltaFeet)
        XCTAssertEqual(calc.adjustment(for: hole), 30)
    }

    func testMatchesTheDataPipelineForEveryHole() {
        let calc = PlaysLikeCalculator()
        var checked = 0
        for course in SpokaneCourse.allCases {
            let expected = SpokaneCourseData.pipelinePlaysLikeDeltaYards[course] ?? [:]
            for hole in course.holes {
                XCTAssertEqual(calc.adjustment(for: hole), expected[hole.number], "\(course) hole \(hole.number)")
                if expected[hole.number] != nil { checked += 1 }
            }
        }
        XCTAssertEqual(checked, 57)
    }

    func testRealSpokaneHoles() {
        let calc = PlaysLikeCalculator()
        // Indian Canyon 1: tee 2193.8 ft, green 2033.7 ft -> 160.1 ft drop -> plays 53 yards shorter.
        XCTAssertEqual(calc.adjustment(for: SpokaneCourse.indianCanyon.hole(1)!), -53)
        // Downriver 7: 29.7 ft rise -> plays 10 yards longer.
        XCTAssertEqual(calc.adjustment(for: SpokaneCourse.downriver.hole(7)!), 10)
        // Esmeralda 1 has no OpenStreetMap hole line yet, so there is no elevation to adjust by.
        XCTAssertNil(calc.adjustment(for: SpokaneCourse.esmeralda.hole(1)!))
    }
}
