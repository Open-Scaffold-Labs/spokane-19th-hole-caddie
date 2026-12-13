import XCTest
@testable import SpokaneGolfCore

final class LeaderboardTests: XCTestCase {
    private func round() throws -> Round {
        try Round(
            id: "lb", title: "LB", courseID: "downriver", date: Date(timeIntervalSince1970: 0),
            players: [
                Player(id: "anna", name: "Anna", handicap: 0),
                Player(id: "ben", name: "Ben", handicap: 18),
                Player(id: "cy", name: "Cy", handicap: 0),
                Player(id: "dee", name: "Dee", handicap: 0),
            ],
            scores: [
                "anna": [1: 4, 2: 4, 3: 3],
                "ben": [1: 5, 2: 5, 3: 4],
                "cy": [1: 4, 2: 5, 3: 3, 4: 5],
                "dee": [1: 4, 2: 4, 3: 3],
            ]
        )
    }

    func testGrossSortingToParThruAndStableNameTies() throws {
        let entries = Leaderboard.entries(for: try round(), mode: .gross)
        XCTAssertEqual(entries.map(\.name), ["Anna", "Dee", "Cy", "Ben"])
        XCTAssertEqual(entries.map(\.toPar), [-1, -1, 1, 2])
        XCTAssertEqual(entries.map(\.thru), [3, 3, 4, 3])
        XCTAssertEqual(entries.map(\.rank), [1, 1, 3, 4])
        XCTAssertEqual(entries.map(\.isTied), [true, true, false, false])
        XCTAssertEqual(entries.map(\.toParString), ["-1", "-1", "+1", "+2"])
    }

    func testNetAppliesHandicapStrokes() throws {
        let entries = Leaderboard.entries(for: try round(), mode: .net)
        // Downriver pars 5, 3, 4, 4. Ben's 18 handicap takes a stroke on every hole: +2 gross becomes -1 net.
        XCTAssertEqual(entries.map(\.name), ["Anna", "Ben", "Dee", "Cy"])
        XCTAssertEqual(entries.map(\.toPar), [-1, -1, -1, 1])
    }

    func testMoreHolesPlayedRanksAheadAtSameToPar() throws {
        let r = try Round(id: "x", title: "x", courseID: "esmeralda", date: Date(timeIntervalSince1970: 0),
                          players: [Player(id: "a", name: "Zed", handicap: 0), Player(id: "b", name: "Amy", handicap: 0)],
                          scores: ["a": [1: 4, 2: 3], "b": [1: 4]])
        XCTAssertEqual(Leaderboard.entries(for: r, mode: .gross).map(\.name), ["Zed", "Amy"])
    }

    func testNegativeToParString() {
        let e = LeaderboardEntry(playerID: "a", name: "A", toPar: -2, thru: 5, rank: 1, isTied: false)
        XCTAssertEqual(e.toParString, "-2")
    }

    func testNoScoresIsEvenThruZero() throws {
        let r = try Round(id: "x", title: "x", courseID: "downriver", date: Date(timeIntervalSince1970: 0),
                          players: [Player(id: "a", name: "A", handicap: 5)])
        let e = Leaderboard.entries(for: r, mode: .net)
        XCTAssertEqual(e.first?.toPar, 0)
        XCTAssertEqual(e.first?.thru, 0)
    }
}
