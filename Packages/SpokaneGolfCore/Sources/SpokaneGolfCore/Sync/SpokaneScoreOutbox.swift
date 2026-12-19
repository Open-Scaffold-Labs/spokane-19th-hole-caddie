import Foundation

/// One score waiting to reach the server.
public struct PendingScorePost: Codable, Equatable, Sendable {
    public let outingCode: String
    public let hole: Int
    public let strokes: Int
    /// Nil for the author's own score; a golfer id when the creator corrects another player.
    public let golferId: String?
    /// Who was signed in when the score was entered, and on which tenant. Only that golfer's session may send it.
    public let authorGolferId: String
    public let tenantId: String
    public let queuedAt: Date
    /// Putts on the hole, when recorded. Sent with the strokes; nil leaves the shared scorecard's putts as they are.
    public let putts: Int?

    public init(outingCode: String, hole: Int, strokes: Int, golferId: String? = nil, authorGolferId: String, tenantId: String, queuedAt: Date, putts: Int? = nil) {
        self.outingCode = outingCode
        self.hole = hole
        self.strokes = strokes
        self.golferId = golferId
        self.authorGolferId = authorGolferId
        self.tenantId = tenantId
        self.queuedAt = queuedAt
        self.putts = putts
    }

    public func isAuthored(by golferId: String, tenantId: String) -> Bool {
        authorGolferId == golferId && self.tenantId == tenantId
    }
}

public enum ScoreOutboxError: Error, Equatable, Sendable {
    case invalidOutingCode
    case invalidHole(Int)
    case invalidStrokes(Int)
    case missingAuthor
    case full
    case invalidPutts(Int)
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
    public mutating func enqueue(outingCode raw: String, hole: Int, strokes: Int, golferId: String? = nil, authorGolferId: String, tenantId: String, at date: Date = Date(), putts: Int? = nil) throws -> PendingScorePost {
        guard !authorGolferId.isEmpty, !tenantId.isEmpty else { throw ScoreOutboxError.missingAuthor }
        guard let code = OutingCode(raw), code.value.count == OutingCode.length else { throw ScoreOutboxError.invalidOutingCode }
        guard SpokaneSync.holeRange.contains(hole) else { throw ScoreOutboxError.invalidHole(hole) }
        guard SpokaneSync.strokeRange.contains(strokes) else { throw ScoreOutboxError.invalidStrokes(strokes) }
        if let putts, !(0...10).contains(putts) { throw ScoreOutboxError.invalidPutts(putts) }
        let sameHole: (PendingScorePost) -> Bool = { $0.outingCode == code.value && $0.hole == hole && $0.golferId == golferId && $0.isAuthored(by: authorGolferId, tenantId: tenantId) }
        // A strokes-only correction keeps putts that were already waiting with the older copy of this hole.
        let waitingPutts = pending.last(where: sameHole)?.putts
        let post = PendingScorePost(outingCode: code.value, hole: hole, strokes: strokes, golferId: golferId, authorGolferId: authorGolferId, tenantId: tenantId, queuedAt: date, putts: putts ?? waitingPutts)
        pending.removeAll(where: sameHole)
        guard pending.count < Self.capacity else { throw ScoreOutboxError.full }
        pending.append(post)
        return post
    }

    /// The scores this golfer on this tenant may send, oldest first. Everyone else's stay queued, untouched.
    public func pending(forAuthor golferId: String, tenantId: String) -> [PendingScorePost] {
        pending.filter { $0.isAuthored(by: golferId, tenantId: tenantId) }
    }

    /// Throws away this golfer's own unsent scores (an explicit sign-out) and says how many. Other golfers' are kept.
    @discardableResult
    public mutating func discard(forAuthor golferId: String, tenantId: String) -> Int {
        let before = pending.count
        pending.removeAll { $0.isAuthored(by: golferId, tenantId: tenantId) }
        return before - pending.count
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
