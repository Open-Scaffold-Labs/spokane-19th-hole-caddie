import XCTest
@testable import SpokaneGolfCore

/// Auditor round 1: S2-1 (gross results must never be labeled net) and S2-2 (competition mode hides elevation help).
final class HonestScoringAndCompetitionModeTests: XCTestCase {
    // MARK: S2-1 scoring basis

    func testScoringBasisIsGrossPendingWithoutStrokeIndexesAndNetWithThem() {
        let pending = ScoringBasis(hasPublishedStrokeIndexes: false)
        XCTAssertEqual(pending, .grossStrokeIndexPending)
        XCTAssertFalse(pending.usesNet)
        XCTAssertEqual(pending.label, "Gross (stroke index pending)")
        XCTAssertFalse(pending.label.lowercased().contains("net"))
        XCTAssertEqual(pending.pendingStrokes(handicap: 10), 10)
        XCTAssertEqual(pending.pendingStrokes(handicap: -3), 0)

        let published = ScoringBasis(hasPublishedStrokeIndexes: true)
        XCTAssertEqual(published, .net)
        XCTAssertTrue(published.usesNet)
        XCTAssertEqual(published.label, "Net strokes")
        XCTAssertEqual(published.pendingStrokes(handicap: 20), 0)
    }

    func testPendingLineWording() {
        XCTAssertNil(ScoringBasis.pendingLine(strokes: 0))
        XCTAssertEqual(ScoringBasis.pendingLine(strokes: 1), "1 stroke pending")
        XCTAssertEqual(ScoringBasis.pendingLine(strokes: 16), "16 strokes pending")
        XCTAssertEqual(ScoringBasis.pendingExplanation, "Handicap strokes pending official scorecard stroke index")
    }

    func testEveryCityCourseIsGrossPendingUntilStrokeIndexesArrive() {
        for course in SpokaneCourse.allCases {
            XCTAssertFalse(course.hasPublishedStrokeIndexes, "\(course)")
            XCTAssertEqual(ScoringBasis.forCourse(course), .grossStrokeIndexPending, "\(course)")
        }
    }

    func testStrokeAllocationWithPublishedIndexPlacesEveryStroke() {
        // Handicap 10 on an 18-hole card with indexes 1...18: one stroke on index 1...10, none on 11...18.
        let placed = (1...18).map { StrokeAllocation.strokes(handicap: 10, strokeIndex: $0) }
        XCTAssertEqual(placed.reduce(0, +), 10)
        XCTAssertEqual((1...18).map { StrokeAllocation.strokes(handicap: 20, strokeIndex: $0) }.reduce(0, +), 20)
    }

    func testNassauSettlesGrossAndReportsEveryPendingStrokeWhenIndexesMissing() throws {
        for courseID in ["downriver", "creek-at-qualchan"] {
            let store = RoundSessionStore()
            try store.selectCourse(courseID)
            let round = try XCTUnwrap(store.activeRound)
            XCTAssertEqual(store.scoringBasis, .grossStrokeIndexPending)
            let sides = try XCTUnwrap(round.defaultNassauSides)
            let config = try NassauConfig(sideA: sides.a, sideB: sides.b, stakeCents: RoundSessionStore.nassauStakeCents)
            XCTAssertEqual(store.nassau(), GameEngine.settleNassau(config, scores: round.effectiveScores(net: false)),
                           "\(courseID): Nassau must be gross while stroke indexes are pending")
            let pending = store.pendingHandicapStrokes
            for player in round.players where player.handicap > 0 {
                XCTAssertEqual(pending[player.id], player.handicap, "\(courseID) \(player.name)")
            }
            XCTAssertEqual(pending.values.reduce(0, +), round.players.map { max(0, $0.handicap) }.reduce(0, +))
        }
    }

    func testLeaderboardFallsBackToGrossButKeepsSavedChoice() {
        let store = RoundSessionStore()
        XCTAssertEqual(store.state.leaderboardMode, .net)
        XCTAssertEqual(store.effectiveLeaderboardMode, .gross)
        store.selectLeaderboardMode(.gross)
        XCTAssertEqual(store.effectiveLeaderboardMode, .gross)
        store.selectLeaderboardMode(.net)
        XCTAssertEqual(store.state.leaderboardMode, .net, "saved choice is kept for when indexes are published")
    }

    // MARK: S2-2 competition mode

    func testCompetitionModeDefaultsOffPersistsAndOldDataRestoresOff() throws {
        let store = RoundSessionStore()
        XCTAssertFalse(store.state.competitionMode)
        let hole = SpokaneCourse.downriver.hole(1)!
        XCTAssertNotNil(store.playsLikeCalculator.adjustment(for: hole))
        XCTAssertNotNil(store.playsLikeCalculator.elevationDeltaFeet(for: hole))

        store.setCompetitionMode(true)
        XCTAssertNil(store.playsLikeCalculator.adjustment(for: hole))
        XCTAssertNil(store.playsLikeCalculator.elevationDeltaFeet(for: hole))

        // Survives fold/unfold (resize) and backgrounding (encode/restore).
        store.handleWindowResize(width: 951)
        store.handleWindowResize(width: 466)
        XCTAssertTrue(store.state.competitionMode)
        let data = try store.encodedState()
        let restored = RoundSessionStore()
        try restored.restore(from: data)
        XCTAssertTrue(restored.state.competitionMode)

        // Saved sessions from before this field existed restore with competition mode off.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "competitionMode")
        let old = try JSONSerialization.data(withJSONObject: json)
        let legacy = RoundSessionStore()
        try legacy.restore(from: old)
        XCTAssertFalse(legacy.state.competitionMode)
    }

    func testCompetitionModeHidesEveryHoleWithElevation() {
        let calc = PlaysLikeCalculator(competitionMode: true)
        for course in SpokaneCourse.allCases {
            for hole in course.holes {
                XCTAssertNil(calc.adjustment(for: hole), "\(course) hole \(hole.number)")
                XCTAssertNil(calc.elevationDeltaFeet(for: hole), "\(course) hole \(hole.number)")
            }
        }
        XCTAssertEqual(PlaysLikeCalculator.competitionModeNote, "Competition mode — elevation & plays-like hidden")
        XCTAssertEqual(PlaysLikeCalculator.elevationProvenance, "OSM hole-line endpoints · USGS 1m lidar")
    }

    func testSwingMeasurementNotesSayTheyAreEstimates() {
        XCTAssertEqual(SwingMeasurementNotes.estimateLabel, "2D camera estimate")
        XCTAssertTrue(SwingMeasurementNotes.benchmarkNote.contains("2D"))
    }
}
