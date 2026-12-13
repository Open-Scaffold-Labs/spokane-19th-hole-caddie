import XCTest
@testable import SpokaneGolfCore

final class SpokaneScoreOutboxTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testEnqueueCleansTheCodeAndKeepsOrder() throws {
        var box = SpokaneScoreOutbox()
        try box.enqueue(outingCode: "k7m-2pq", hole: 1, strokes: 4, at: t0)
        try box.enqueue(outingCode: " K7M2PQ ", hole: 2, strokes: 5, at: t0)
        XCTAssertEqual(box.pending.map(\.outingCode), ["K7M2PQ", "K7M2PQ"])
        XCTAssertEqual(box.pending.map(\.hole), [1, 2])
    }

    func testANewerScoreForTheSameHoleReplacesTheWaitingOne() throws {
        var box = SpokaneScoreOutbox()
        try box.enqueue(outingCode: "K7M2PQ", hole: 3, strokes: 6, at: t0)
        try box.enqueue(outingCode: "K7M2PQ", hole: 4, strokes: 4, at: t0)
        try box.enqueue(outingCode: "K7M2PQ", hole: 3, strokes: 5, at: t0.addingTimeInterval(60))
        XCTAssertEqual(box.pending.map { [$0.hole, $0.strokes] }, [[4, 4], [3, 5]])
    }

    func testScoresForAnotherGolferOrOutingAreKeptApart() throws {
        var box = SpokaneScoreOutbox()
        try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 4, at: t0)
        try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 5, golferId: "g2", at: t0)
        try box.enqueue(outingCode: "ABC234", hole: 1, strokes: 6, at: t0)
        XCTAssertEqual(box.count, 3)
    }

    func testRejectsWhatTheServerWouldRefuseWithoutClamping() {
        var box = SpokaneScoreOutbox()
        XCTAssertThrowsError(try box.enqueue(outingCode: "ABC", hole: 1, strokes: 4)) { XCTAssertEqual($0 as? ScoreOutboxError, .invalidOutingCode) }
        XCTAssertThrowsError(try box.enqueue(outingCode: "ABC2345", hole: 1, strokes: 4)) { XCTAssertEqual($0 as? ScoreOutboxError, .invalidOutingCode) }
        XCTAssertThrowsError(try box.enqueue(outingCode: "K7M2PQ", hole: 19, strokes: 4)) { XCTAssertEqual($0 as? ScoreOutboxError, .invalidHole(19)) }
        XCTAssertThrowsError(try box.enqueue(outingCode: "K7M2PQ", hole: 0, strokes: 4)) { XCTAssertEqual($0 as? ScoreOutboxError, .invalidHole(0)) }
        XCTAssertThrowsError(try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 21)) { XCTAssertEqual($0 as? ScoreOutboxError, .invalidStrokes(21)) }
        XCTAssertThrowsError(try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 0)) { XCTAssertEqual($0 as? ScoreOutboxError, .invalidStrokes(0)) }
        XCTAssertTrue(box.isEmpty)
        XCTAssertNoThrow(try box.enqueue(outingCode: "K7M2PQ", hole: 18, strokes: 20))
    }

    func testRemoveOnlyDropsTheExactPostThatWasSent() throws {
        var box = SpokaneScoreOutbox()
        let first = try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 4, at: t0)
        let corrected = try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 5, at: t0.addingTimeInterval(5))
        box.remove(first) // the first copy was in flight; the correction must stay queued
        XCTAssertEqual(box.pending, [corrected])
        box.remove(corrected)
        XCTAssertTrue(box.isEmpty)
    }

    func testStopsAtCapacityInsteadOfDroppingScores() throws {
        var box = SpokaneScoreOutbox()
        for i in 0..<SpokaneScoreOutbox.capacity {
            let code = String(OutingCode.alphabet[i % 31]) + String(OutingCode.alphabet[(i / 31) % 31]) + String(OutingCode.alphabet[(i / 961) % 31]) + "AAA"
            try box.enqueue(outingCode: code, hole: 1, strokes: 4, at: t0)
        }
        XCTAssertEqual(box.count, SpokaneScoreOutbox.capacity)
        XCTAssertThrowsError(try box.enqueue(outingCode: "ZZZZZZ", hole: 1, strokes: 4)) { XCTAssertEqual($0 as? ScoreOutboxError, .full) }
    }

    func testSurvivesBeingSavedAndLoaded() throws {
        var box = SpokaneScoreOutbox()
        try box.enqueue(outingCode: "K7M2PQ", hole: 9, strokes: 3, golferId: "g1", at: t0)
        let data = try SpokaneSync.encoder().encode(box)
        XCTAssertEqual(try SpokaneSync.decoder().decode(SpokaneScoreOutbox.self, from: data), box)
    }

    func testRemoveAllForAnOuting() throws {
        var box = SpokaneScoreOutbox()
        try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 4, at: t0)
        try box.enqueue(outingCode: "ABC234", hole: 1, strokes: 4, at: t0)
        box.removeAll(forOutingCode: "k7m-2pq")
        XCTAssertEqual(box.pending.map(\.outingCode), ["ABC234"])
    }
}
