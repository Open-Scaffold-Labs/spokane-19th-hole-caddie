import XCTest
@testable import SpokaneGolfCore

final class SpokaneScoreOutboxTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let A = "golfer-a"
    private let B = "golfer-b"
    private let T = "tenant-1"

    func testEnqueueCleansTheCodeAndKeepsOrder() throws {
        var box = SpokaneScoreOutbox()
        try box.enqueue(outingCode: "k7m-2pq", hole: 1, strokes: 4, authorGolferId: A, tenantId: T, at: t0)
        try box.enqueue(outingCode: " K7M2PQ ", hole: 2, strokes: 5, authorGolferId: A, tenantId: T, at: t0)
        XCTAssertEqual(box.pending.map(\.outingCode), ["K7M2PQ", "K7M2PQ"])
        XCTAssertEqual(box.pending.map(\.hole), [1, 2])
    }

    func testANewerScoreForTheSameHoleReplacesTheWaitingOne() throws {
        var box = SpokaneScoreOutbox()
        try box.enqueue(outingCode: "K7M2PQ", hole: 3, strokes: 6, authorGolferId: A, tenantId: T, at: t0)
        try box.enqueue(outingCode: "K7M2PQ", hole: 4, strokes: 4, authorGolferId: A, tenantId: T, at: t0)
        try box.enqueue(outingCode: "K7M2PQ", hole: 3, strokes: 5, authorGolferId: A, tenantId: T, at: t0.addingTimeInterval(60))
        XCTAssertEqual(box.pending.map { [$0.hole, $0.strokes] }, [[4, 4], [3, 5]])
    }

    func testScoresForAnotherGolferOrOutingAreKeptApart() throws {
        var box = SpokaneScoreOutbox()
        try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 4, authorGolferId: A, tenantId: T, at: t0)
        try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 5, golferId: "g2", authorGolferId: A, tenantId: T, at: t0)
        try box.enqueue(outingCode: "ABC234", hole: 1, strokes: 6, authorGolferId: A, tenantId: T, at: t0)
        XCTAssertEqual(box.count, 3)
    }

    func testRejectsWhatTheServerWouldRefuseWithoutClamping() {
        var box = SpokaneScoreOutbox()
        XCTAssertThrowsError(try box.enqueue(outingCode: "ABC", hole: 1, strokes: 4, authorGolferId: A, tenantId: T)) { XCTAssertEqual($0 as? ScoreOutboxError, .invalidOutingCode) }
        XCTAssertThrowsError(try box.enqueue(outingCode: "ABC2345", hole: 1, strokes: 4, authorGolferId: A, tenantId: T)) { XCTAssertEqual($0 as? ScoreOutboxError, .invalidOutingCode) }
        XCTAssertThrowsError(try box.enqueue(outingCode: "K7M2PQ", hole: 19, strokes: 4, authorGolferId: A, tenantId: T)) { XCTAssertEqual($0 as? ScoreOutboxError, .invalidHole(19)) }
        XCTAssertThrowsError(try box.enqueue(outingCode: "K7M2PQ", hole: 0, strokes: 4, authorGolferId: A, tenantId: T)) { XCTAssertEqual($0 as? ScoreOutboxError, .invalidHole(0)) }
        XCTAssertThrowsError(try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 21, authorGolferId: A, tenantId: T)) { XCTAssertEqual($0 as? ScoreOutboxError, .invalidStrokes(21)) }
        XCTAssertThrowsError(try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 0, authorGolferId: A, tenantId: T)) { XCTAssertEqual($0 as? ScoreOutboxError, .invalidStrokes(0)) }
        XCTAssertTrue(box.isEmpty)
        XCTAssertNoThrow(try box.enqueue(outingCode: "K7M2PQ", hole: 18, strokes: 20, authorGolferId: A, tenantId: T))
    }

    func testRemoveOnlyDropsTheExactPostThatWasSent() throws {
        var box = SpokaneScoreOutbox()
        let first = try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 4, authorGolferId: A, tenantId: T, at: t0)
        let corrected = try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 5, authorGolferId: A, tenantId: T, at: t0.addingTimeInterval(5))
        box.remove(first) // the first copy was in flight; the correction must stay queued
        XCTAssertEqual(box.pending, [corrected])
        box.remove(corrected)
        XCTAssertTrue(box.isEmpty)
    }

    func testStopsAtCapacityInsteadOfDroppingScores() throws {
        var box = SpokaneScoreOutbox()
        for i in 0..<SpokaneScoreOutbox.capacity {
            let code = String(OutingCode.alphabet[i % 31]) + String(OutingCode.alphabet[(i / 31) % 31]) + String(OutingCode.alphabet[(i / 961) % 31]) + "AAA"
            try box.enqueue(outingCode: code, hole: 1, strokes: 4, authorGolferId: A, tenantId: T, at: t0)
        }
        XCTAssertEqual(box.count, SpokaneScoreOutbox.capacity)
        XCTAssertThrowsError(try box.enqueue(outingCode: "ZZZZZZ", hole: 1, strokes: 4, authorGolferId: A, tenantId: T)) { XCTAssertEqual($0 as? ScoreOutboxError, .full) }
    }

    func testSurvivesBeingSavedAndLoaded() throws {
        var box = SpokaneScoreOutbox()
        try box.enqueue(outingCode: "K7M2PQ", hole: 9, strokes: 3, golferId: "g1", authorGolferId: A, tenantId: T, at: t0)
        let data = try SpokaneSync.encoder().encode(box)
        XCTAssertEqual(try SpokaneSync.decoder().decode(SpokaneScoreOutbox.self, from: data), box)
    }

    func testRemoveAllForAnOuting() throws {
        var box = SpokaneScoreOutbox()
        try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 4, authorGolferId: A, tenantId: T, at: t0)
        try box.enqueue(outingCode: "ABC234", hole: 1, strokes: 4, authorGolferId: A, tenantId: T, at: t0)
        box.removeAll(forOutingCode: "k7m-2pq")
        XCTAssertEqual(box.pending.map(\.outingCode), ["ABC234"])
    }

    func testEveryScoreIsBoundToItsAuthorAndTenant() throws {
        var box = SpokaneScoreOutbox()
        let post = try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 4, authorGolferId: A, tenantId: T, at: t0)
        XCTAssertEqual(post.authorGolferId, A)
        XCTAssertEqual(post.tenantId, T)
        XCTAssertTrue(post.isAuthored(by: A, tenantId: T))
        XCTAssertFalse(post.isAuthored(by: B, tenantId: T))
        XCTAssertFalse(post.isAuthored(by: A, tenantId: "tenant-2"), "same golfer id on another tenant is a different account")
        XCTAssertThrowsError(try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 4, authorGolferId: "", tenantId: T)) { XCTAssertEqual($0 as? ScoreOutboxError, .missingAuthor) }
        XCTAssertThrowsError(try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 4, authorGolferId: A, tenantId: "")) { XCTAssertEqual($0 as? ScoreOutboxError, .missingAuthor) }
    }

    func testTwoGolfersQueuingTheSameHoleDoNotReplaceEachOther() throws {
        var box = SpokaneScoreOutbox()
        try box.enqueue(outingCode: "K7M2PQ", hole: 3, strokes: 4, authorGolferId: A, tenantId: T, at: t0)
        try box.enqueue(outingCode: "K7M2PQ", hole: 3, strokes: 6, authorGolferId: B, tenantId: T, at: t0)
        XCTAssertEqual(box.count, 2)
        try box.enqueue(outingCode: "K7M2PQ", hole: 3, strokes: 5, authorGolferId: A, tenantId: T, at: t0)
        XCTAssertEqual(box.pending(forAuthor: A, tenantId: T).map(\.strokes), [5])
        XCTAssertEqual(box.pending(forAuthor: B, tenantId: T).map(\.strokes), [6])
    }

    func testPendingForAuthorReturnsOnlyThatGolfersScoresInOrder() throws {
        var box = SpokaneScoreOutbox()
        try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 4, authorGolferId: A, tenantId: T, at: t0)
        try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 5, authorGolferId: B, tenantId: T, at: t0)
        try box.enqueue(outingCode: "K7M2PQ", hole: 2, strokes: 4, authorGolferId: A, tenantId: T, at: t0)
        try box.enqueue(outingCode: "K7M2PQ", hole: 2, strokes: 4, authorGolferId: A, tenantId: "tenant-2", at: t0)
        XCTAssertEqual(box.pending(forAuthor: A, tenantId: T).map(\.hole), [1, 2])
        XCTAssertEqual(box.pending(forAuthor: B, tenantId: T).count, 1)
        XCTAssertTrue(box.pending(forAuthor: "stranger", tenantId: T).isEmpty)
    }

    func testDiscardingOneGolfersScoresCountsThemAndKeepsEveryoneElses() throws {
        var box = SpokaneScoreOutbox()
        try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 4, authorGolferId: A, tenantId: T, at: t0)
        try box.enqueue(outingCode: "K7M2PQ", hole: 2, strokes: 4, authorGolferId: A, tenantId: T, at: t0)
        try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 5, authorGolferId: B, tenantId: T, at: t0)
        XCTAssertEqual(box.discard(forAuthor: A, tenantId: T), 2)
        XCTAssertEqual(box.pending.map(\.authorGolferId), [B])
        XCTAssertEqual(box.discard(forAuthor: A, tenantId: T), 0)
    }

    func testPuttsRideWithTheQueuedScoreAndSurviveAStrokesOnlyCorrection() throws {
        var box = SpokaneScoreOutbox()
        try box.enqueue(outingCode: "K7M2PQ", hole: 3, strokes: 5, authorGolferId: A, tenantId: T, at: t0, putts: 2)
        XCTAssertEqual(box.pending.map(\.putts), [2])
        // Correcting the strokes while offline keeps the putts that were waiting with the hole.
        try box.enqueue(outingCode: "K7M2PQ", hole: 3, strokes: 6, authorGolferId: A, tenantId: T, at: t0.addingTimeInterval(30))
        XCTAssertEqual(box.pending.map(\.strokes), [6])
        XCTAssertEqual(box.pending.map(\.putts), [2])
        // New putts replace the waiting ones.
        try box.enqueue(outingCode: "K7M2PQ", hole: 3, strokes: 6, authorGolferId: A, tenantId: T, at: t0.addingTimeInterval(60), putts: 1)
        XCTAssertEqual(box.pending.map(\.putts), [1])
        XCTAssertEqual(box.count, 1)
    }

    func testPuttsOutsideZeroToTenAreRefusedAndAQueueSavedBeforePuttsStillLoads() throws {
        var box = SpokaneScoreOutbox()
        XCTAssertThrowsError(try box.enqueue(outingCode: "K7M2PQ", hole: 1, strokes: 4, authorGolferId: A, tenantId: T, at: t0, putts: 11)) {
            XCTAssertEqual($0 as? ScoreOutboxError, .invalidPutts(11))
        }
        XCTAssertTrue(box.isEmpty)
        let old = #"{"pending":[{"outingCode":"K7M2PQ","hole":2,"strokes":4,"authorGolferId":"golfer-a","tenantId":"tenant-1","queuedAt":0}]}"#
        let loaded = try JSONDecoder().decode(SpokaneScoreOutbox.self, from: Data(old.utf8))
        XCTAssertEqual(loaded.pending.map(\.hole), [2])
        XCTAssertNil(loaded.pending.first?.putts)
    }
}
