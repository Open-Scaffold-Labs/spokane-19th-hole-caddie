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
        let course = SpokaneCourse.downriver
        let five = Scorecard(course: course, handicap: 5, strokes: [:])
        let got = (1...18).filter { five.strokesReceived(onHole: $0) == 1 }
        XCTAssertEqual(got, [2, 4, 8, 11, 14])
        let eighteen = Scorecard(course: course, handicap: 18, strokes: [:])
        XCTAssertTrue((1...18).allSatisfy { eighteen.strokesReceived(onHole: $0) == 1 })
        let twenty = Scorecard(course: course, handicap: 20, strokes: [:])
        XCTAssertEqual((1...18).filter { twenty.strokesReceived(onHole: $0) == 2 }, [4, 11])
        let plus = Scorecard(course: course, handicap: -3, strokes: [:])
        XCTAssertTrue((1...18).allSatisfy { plus.strokesReceived(onHole: $0) == 0 })
    }

    func testScorecardTotals() {
        let card = Scorecard(course: .downriver, handicap: 5, strokes: [1: 4, 2: 5, 4: 6, 10: 5, 11: 6])
        XCTAssertEqual(card.front9, 15)
        XCTAssertEqual(card.back9, 11)
        XCTAssertEqual(card.total, 26)
        XCTAssertEqual(card.holesPlayed, 5)
        XCTAssertEqual(card.parPlayed, 4 + 4 + 5 + 4 + 5)
        XCTAssertEqual(card.grossToPar, 26 - 22)
        // Strokes received on holes 2, 4, 11.
        XCTAssertEqual(card.netTotal, 26 - 3)
        XCTAssertEqual(card.netToPar, 26 - 3 - 22)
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
