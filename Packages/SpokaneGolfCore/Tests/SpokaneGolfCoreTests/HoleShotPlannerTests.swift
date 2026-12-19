import XCTest
@testable import SpokaneGolfCore

final class HoleShotPlannerTests: XCTestCase {
    func testDefaultTargetPlacesRealisticLayupOnPar4() {
        let target = HoleShotPlanner.defaultTarget(holeLengthYards: 380, driverCarryYards: 220)
        XCTAssertEqual(target.x, 0.50, accuracy: 0.001)
        XCTAssertGreaterThan(target.y, NormalizedHolePoint.defaultGreen.y)
        XCTAssertLessThan(target.y, NormalizedHolePoint.defaultTee.y)

        let plan = HoleShotPlanner.plan(holeLengthYards: 380, target: target)
        XCTAssertEqual(Double(plan.teeToTargetRawYards), 220, accuracy: 2)
        XCTAssertEqual(Double(plan.targetToGreenRawYards), 160, accuracy: 2)
    }

    func testShortPar4SumsAlongCenterline() {
        let target = HoleShotPlanner.defaultTarget(holeLengthYards: 292, driverCarryYards: 217)
        let plan = HoleShotPlanner.plan(holeLengthYards: 292, target: target)
        XCTAssertEqual(Double(plan.teeToTargetRawYards + plan.targetToGreenRawYards), 292, accuracy: 1)
    }

    func testCompetitionModeHidesPlaysLikeWindAndClub() {
        let tendencies = ClubTendencies(bagCarries: [.gapWedge: 95, .pitchingWedge: 115, .iron9: 130])
        let target = HoleShotPlanner.defaultTarget(holeLengthYards: 292, driverCarryYards: 205)
        let plan = HoleShotPlanner.plan(
            holeLengthYards: 292,
            elevationDeltaFeet: 24,
            wind: WindCondition(speedMph: 12, directionDegrees: 180),
            target: target,
            competitionMode: true,
            tendencies: tendencies
        )
        XCTAssertFalse(plan.showsPlaysLike)
        XCTAssertFalse(plan.showsWind)
        XCTAssertNil(plan.teeToTargetPlaysLikeYards)
        XCTAssertNil(plan.targetToGreenPlaysLikeYards)
        XCTAssertNil(plan.recommendedClub)
        XCTAssertNil(plan.recommendedClubShortCode)
        XCTAssertGreaterThan(plan.teeToTargetRawYards, 0)
        XCTAssertGreaterThan(plan.targetToGreenRawYards, 0)
    }

    func testUphillAndHeadwindIncreasePlaysLikeAndRecommendClub() {
        let tendencies = ClubTendencies(bagCarries: [.gapWedge: 95, .pitchingWedge: 115, .iron9: 130])
        let target = NormalizedHolePoint(x: 0.50, y: 0.42)
        let plan = HoleShotPlanner.plan(
            holeLengthYards: 300,
            elevationDeltaFeet: 30,
            wind: WindCondition(speedMph: 10, directionDegrees: 180),
            target: target,
            competitionMode: false,
            tendencies: tendencies
        )
        XCTAssertTrue(plan.showsPlaysLike)
        XCTAssertTrue(plan.showsWind)
        XCTAssertGreaterThan(plan.teeToTargetPlaysLikeYards ?? 0, plan.teeToTargetRawYards)
        XCTAssertGreaterThan(plan.targetToGreenPlaysLikeYards ?? 0, plan.targetToGreenRawYards)
        XCTAssertNotNil(plan.recommendedClub)
        XCTAssertNotNil(plan.recommendedClubShortCode)
    }

    func testTailwindReducesPlaysLike() {
        let adj = HoleShotPlanner.windAdjustmentYards(
            rawYards: 200,
            dx: 0,
            dy: -0.5,
            wind: WindCondition(speedMph: 10, directionDegrees: 0)
        )
        XCTAssertEqual(adj, -10)
    }

    func testTargetClampsInsidePlayableCanvas() {
        let clamped = NormalizedHolePoint(x: -1.5, y: 2.0).clampedToPlayableCanvas()
        XCTAssertEqual(clamped.x, 0.08, accuracy: 0.0001)
        XCTAssertEqual(clamped.y, 0.88, accuracy: 0.0001)
    }

    func testWindConditionNormalizesSpeedAndDirection() {
        let wind = WindCondition(speedMph: 99, directionDegrees: -45)
        XCTAssertEqual(wind.speedMph, 40)
        XCTAssertEqual(wind.directionDegrees, 315, accuracy: 0.001)
        XCTAssertEqual(wind.directionLabel, "Helping R→L")
    }
}
