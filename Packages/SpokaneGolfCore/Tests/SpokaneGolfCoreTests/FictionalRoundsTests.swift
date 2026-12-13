import XCTest
@testable import SpokaneGolfCore

final class FictionalRoundsTests: XCTestCase {
    func testExactlyThreeLabeledRounds() {
        XCTAssertEqual(FictionalSpokaneRounds.all.map(\.title), [
            "Downriver Morning Fourball", "Indian Canyon Skins Match", "Qualchan Sunset Nassau",
        ])
        XCTAssertTrue(FictionalSpokaneRounds.all.allSatisfy(\.isSampleData))
        XCTAssertEqual(Round.sampleLabel, "Sample · fictional")
        XCTAssertEqual(Set(FictionalSpokaneRounds.all.map(\.id)).count, 3)
    }

    func testEachRoundHasFourPlayersValidScoresAndUnscoredHoles() {
        for round in FictionalSpokaneRounds.all {
            XCTAssertEqual(round.players.count, 4)
            for (_, holes) in round.scores {
                XCTAssertTrue(holes.keys.allSatisfy { ScoreRules.holeRange.contains($0) })
                XCTAssertTrue(holes.values.allSatisfy { ScoreRules.strokeRange.contains($0) })
                XCTAssertLessThan(holes.count, 18)
            }
            XCTAssertNotNil(round.defaultNassauSides)
        }
    }

    func testStrokeAllocationByStrokeIndex() {
        // Test-only stroke index fixture; real Spokane stroke indexes wait on the City scorecard.
        let fixture = [7, 3, 15, 1, 11, 9, 17, 5, 13, 8, 2, 16, 10, 4, 6, 18, 12, 14]
        func holes(_ handicap: Int, receiving count: Int) -> [Int] {
            (1...18).filter { StrokeAllocation.strokes(handicap: handicap, strokeIndex: fixture[$0 - 1]) == count }
        }
        XCTAssertEqual(holes(5, receiving: 1), [2, 4, 8, 11, 14])
        XCTAssertEqual(holes(18, receiving: 1), Array(1...18))
        XCTAssertEqual(holes(20, receiving: 2), [4, 11])
        XCTAssertEqual(holes(-3, receiving: 0), Array(1...18))
        XCTAssertEqual(StrokeAllocation.strokes(handicap: 5, strokeIndex: nil), 0)
        XCTAssertEqual(StrokeAllocation.strokes(handicap: 23, strokeIndex: nil), 1)
    }

    func testUnpublishedStrokeIndexPlacesOnlyEvenStrokes() {
        let course = SpokaneCourse.downriver
        XCTAssertFalse(course.hasPublishedStrokeIndexes)
        let five = Scorecard(course: course, handicap: 5, strokes: [:])
        XCTAssertTrue((1...18).allSatisfy { five.strokesReceived(onHole: $0) == 0 })
        XCTAssertEqual(five.unallocatedHandicapStrokes, 5)
        let eighteen = Scorecard(course: course, handicap: 18, strokes: [:])
        XCTAssertTrue((1...18).allSatisfy { eighteen.strokesReceived(onHole: $0) == 1 })
        XCTAssertEqual(eighteen.unallocatedHandicapStrokes, 0)
        let plus = Scorecard(course: course, handicap: -3, strokes: [:])
        XCTAssertTrue((1...18).allSatisfy { plus.strokesReceived(onHole: $0) == 0 })
    }

    func testScorecardTotals() {
        // Downriver pars (OpenStreetMap, cross-checked to the City's par 71): 1=5, 2=3, 4=4, 10=4, 11=4.
        let card = Scorecard(course: .downriver, handicap: 5, strokes: [1: 4, 2: 5, 4: 6, 10: 5, 11: 6])
        XCTAssertEqual(card.front9, 15)
        XCTAssertEqual(card.back9, 11)
        XCTAssertEqual(card.total, 26)
        XCTAssertEqual(card.holesPlayed, 5)
        XCTAssertEqual(card.parPlayed, 5 + 3 + 4 + 4 + 4)
        XCTAssertEqual(card.grossToPar, 26 - 20)
        // No stroke index published yet, so a 5 handicap places no per-hole strokes.
        XCTAssertEqual(card.netTotal, 26)
        XCTAssertEqual(card.netToPar, 6)
    }

    func testToParSkipsHolesWithoutPublishedPar() {
        // Esmeralda: OpenStreetMap maps only holes 3, 6 and 13, so hole 1 has no par.
        let card = Scorecard(course: .esmeralda, handicap: 0, strokes: [1: 5, 3: 6])
        XCTAssertEqual(card.scoredHolesWithoutPar, [1])
        XCTAssertEqual(card.scoredHolesWithPar, [3])
        XCTAssertEqual(card.total, 11)
        XCTAssertEqual(card.grossToPar, 6 - 5)
    }

    func testRoundRejectsBadScores() {
        let players = [Player(id: "a", name: "A", handicap: 0)]
        XCTAssertThrowsError(try Round(id: "r", title: "t", courseID: "downriver", date: Date(), players: players, scores: ["a": [19: 4]]))
        XCTAssertThrowsError(try Round(id: "r", title: "t", courseID: "downriver", date: Date(), players: players, scores: ["a": [1: 16]]))
        XCTAssertThrowsError(try Round(id: "r", title: "t", courseID: "downriver", date: Date(), players: players, scores: ["z": [1: 4]]))
    }

    func testRoundRejectsDuplicatePlayerIDs() throws {
        let dup = [Player(id: "a", name: "A", handicap: 0), Player(id: "a", name: "Other", handicap: 2)]
        XCTAssertThrowsError(try Round(id: "r", title: "t", courseID: "downriver", date: Date(), players: dup)) {
            XCTAssertEqual($0 as? RoundError, .duplicatePlayer("a"))
        }
        let good = try Round(id: "r", title: "t", courseID: "downriver", date: Date(),
                             players: [Player(id: "a", name: "A", handicap: 0), Player(id: "b", name: "B", handicap: 0)])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(good)) as? [String: Any])
        XCTAssertNoThrow(try JSONDecoder().decode(Round.self, from: JSONSerialization.data(withJSONObject: json)))
        var players = try XCTUnwrap(json["players"] as? [[String: Any]])
        players[1]["id"] = "a"
        json["players"] = players
        XCTAssertThrowsError(try JSONDecoder().decode(Round.self, from: JSONSerialization.data(withJSONObject: json)))
        json["players"] = [["id": "a", "name": "A", "handicap": 0], ["id": "b", "name": "B", "handicap": 0]]
        json["scores"] = ["zz": ["1": 4]]
        XCTAssertThrowsError(try JSONDecoder().decode(Round.self, from: JSONSerialization.data(withJSONObject: json)))
    }

    func testDefaultNassauSides() throws {
        let two = try Round(id: "r", title: "t", courseID: "downriver", date: Date(),
                            players: [Player(id: "a", name: "A", handicap: 0), Player(id: "b", name: "B", handicap: 0)])
        XCTAssertEqual(two.defaultNassauSides?.a, ["a"])
        let three = try Round(id: "r", title: "t", courseID: "downriver", date: Date(),
                              players: ["a", "b", "c"].map { Player(id: $0, name: $0, handicap: 0) })
        XCTAssertNil(three.defaultNassauSides)
    }
}
