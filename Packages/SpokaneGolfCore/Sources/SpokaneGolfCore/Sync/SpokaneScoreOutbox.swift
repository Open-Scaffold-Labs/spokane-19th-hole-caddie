import Foundation

/// One score waiting to reach the server.
public struct PendingScorePost: Codable, Equatable, Sendable {
    public let outingCode: String
    public let hole: Int
    public let strokes: Int
    /// Nil for the signed-in golfer's own score.
    public let golferId: String?
    public let queuedAt: Date

    public init(outingCode: String, hole: Int, strokes: Int, golferId: String? = nil, queuedAt: Date) {
        self.outingCode = outingCode
        self.hole = hole
        self.strokes = strokes
        self.golferId = golferId
        self.queuedAt = queuedAt
    }
}

public enum ScoreOutboxError: Error, Equatable, Sendable {
    case invalidOutingCode
    case invalidHole(Int)
    case invalidStrokes(Int)
    case full
}

/// Scores entered while offline, kept in order until the server has them. Pure data, so it tests on Linux.
///
/// A newer score for the same hole replaces the older one that is still waiting (the golfer corrected it before the phone
/// had signal), so the queue never replays a stale number. The queue holds at most `capacity` scores.
public struct SpokaneScoreOutbox: Codable, Equatable, Sendable {
    public static let capacity = 500

    public private(set) var pending: [PendingScorePost]

    public init(pending: [PendingScorePost] = []) {
        self.pending = pending
    }

    public var isEmpty: Bool { pending.isEmpty }
    public var count: Int { pending.count }

    /// Adds a score. The code is cleaned like `OutingCode` and must be a full 6-character code; hole and strokes are
    /// checked against the same ranges the server enforces, never clamped.
    @discardableResult
    public mutating func enqueue(outingCode raw: String, hole: Int, strokes: Int, golferId: String? = nil, at date: Date = Date()) throws -> PendingScorePost {
        guard let code = OutingCode(raw), code.value.count == OutingCode.length else { throw ScoreOutboxError.invalidOutingCode }
        guard SpokaneSync.holeRange.contains(hole) else { throw ScoreOutboxError.invalidHole(hole) }
        guard SpokaneSync.strokeRange.contains(strokes) else { throw ScoreOutboxError.invalidStrokes(strokes) }
        let post = PendingScorePost(outingCode: code.value, hole: hole, strokes: strokes, golferId: golferId, queuedAt: date)
        pending.removeAll { $0.outingCode == post.outingCode && $0.hole == hole && $0.golferId == golferId }
        guard pending.count < Self.capacity else { throw ScoreOutboxError.full }
        pending.append(post)
        return post
    }

    /// Removes a score once the server has accepted it (or refused it for good). Only an exact match is removed, so a
    /// correction queued while the first copy was in flight stays queued.
    public mutating func remove(_ post: PendingScorePost) {
        pending.removeAll { $0 == post }
    }

    public mutating func removeAll(forOutingCode raw: String) {
        guard let code = OutingCode(raw) else { return }
        pending.removeAll { $0.outingCode == code.value }
    }
}
