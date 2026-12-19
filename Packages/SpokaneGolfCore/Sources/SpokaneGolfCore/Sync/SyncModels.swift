import Foundation

// Wire models for the shared signed-in API (server/). Pure Foundation: no networking here, the network client lives in
// App/Spokane19thHoleCaddie/Sync. Field names match the JSON the server emits (camelCase); optional fields are omitted by
// the server when empty, which is what Swift's synthesized Codable writes too, so a decoded value re-encodes to the same
// JSON (the tests check that against server/tests/fixtures).
//
// Types that already exist in Core are reused instead of copied: `SpokaneCourse` (so a course outside the four fails to
// decode), `HandicapRange`, `ClubEntry`, `GameKind` and `Cents`.

public enum SpokaneSync {
    /// The envelope version the server speaks. A different number means this build and the server need to meet in the middle.
    public static let schemaVersion = 1
    /// Strokes the API accepts on a hole. The on-phone card still limits itself to `ScoreRules.strokeRange`.
    public static let strokeRange = ScoreRules.restoredStrokeRange
    public static let holeRange = ScoreRules.holeRange

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

/// Every successful response: `{ "schemaVersion": 1, "outingCode": "K7M2PQ", "data": { ... } }`. `outingCode` is present on
/// outing responses only.
public struct SpokaneSyncEnvelope<Payload: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let outingCode: String?
    public let data: Payload

    public init(schemaVersion: Int = SpokaneSync.schemaVersion, outingCode: String? = nil, data: Payload) {
        self.schemaVersion = schemaVersion
        self.outingCode = outingCode
        self.data = data
    }
}

/// A failed request: `{ "schemaVersion": 1, "error": { "code": "not_found", "message": "..." } }`. The message is plain
/// language and safe to show.
public struct SpokaneSyncErrorEnvelope: Codable, Equatable, Sendable {
    public struct Detail: Codable, Equatable, Sendable {
        public let code: String
        public let message: String

        public init(code: String, message: String) {
            self.code = code
            self.message = message
        }
    }

    public let schemaVersion: Int
    public let error: Detail

    public init(schemaVersion: Int = SpokaneSync.schemaVersion, error: Detail) {
        self.schemaVersion = schemaVersion
        self.error = error
    }
}

// MARK: Accounts

public struct SyncRegisterRequest: Codable, Equatable, Sendable {
    public var email: String
    public var password: String
    public var name: String
    public var coursePassID: String?

    public init(email: String, password: String, name: String, coursePassID: String? = nil) {
        self.email = email
        self.password = password
        self.name = name
        self.coursePassID = coursePassID
    }
}

public struct SyncLoginRequest: Codable, Equatable, Sendable {
    public var email: String
    public var password: String

    public init(email: String, password: String) {
        self.email = email
        self.password = password
    }
}

/// What register and login return. `token` is an opaque bearer token; keep it in the Keychain, never in a log.
public struct SyncAuthSession: Codable, Equatable, Sendable {
    public let token: String
    public let expiresAt: Date
    public let golferId: String
    public let tenantId: String

    public init(token: String, expiresAt: Date, golferId: String, tenantId: String) {
        self.token = token
        self.expiresAt = expiresAt
        self.golferId = golferId
        self.tenantId = tenantId
    }
}

public struct SyncSignOutResult: Codable, Equatable, Sendable {
    public let signedOut: Bool

    public init(signedOut: Bool) {
        self.signedOut = signedOut
    }
}

public struct SyncMe: Codable, Equatable, Sendable {
    public let golferId: String
    public let tenantId: String
    public let email: String
    public let name: String
    public let coursePassID: String?

    public init(golferId: String, tenantId: String, email: String, name: String, coursePassID: String? = nil) {
        self.golferId = golferId
        self.tenantId = tenantId
        self.email = email
        self.name = name
        self.coursePassID = coursePassID
    }
}

// MARK: Profile

/// The shareable part of `GolferProfile`: name, Spokane Course Pass ID, handicap range, home course and bag. Voice and
/// onboarding settings stay on the phone.
public struct SyncProfile: Codable, Equatable, Sendable {
    public var name: String
    public var coursePassID: String?
    public var handicapRange: HandicapRange?
    public var homeCourse: SpokaneCourse?
    public var bag: [ClubEntry]

    public init(name: String, coursePassID: String? = nil, handicapRange: HandicapRange? = nil,
                homeCourse: SpokaneCourse? = nil, bag: [ClubEntry] = []) {
        self.name = name
        self.coursePassID = coursePassID
        self.handicapRange = handicapRange
        self.homeCourse = homeCourse
        self.bag = bag
    }

    public init(_ profile: GolferProfile) {
        self.init(name: profile.name, coursePassID: profile.coursePassID, handicapRange: profile.handicapRange,
                  homeCourse: profile.homeCourse, bag: profile.bag)
    }
}

extension GolferProfile {
    /// Takes the shared fields from the server's copy. Everything on-device only (voice, onboarding, typical miss,
    /// favorite games, Competition Mode) is left alone, and a handicap range the server has not stored keeps the phone's.
    public mutating func apply(_ shared: SyncProfile) {
        let trimmed = shared.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { name = String(trimmed.prefix(Self.nameLimit)) }
        coursePassID = shared.coursePassID.flatMap { $0.isEmpty ? nil : String($0.prefix(Self.passIDLimit)) }
        if let range = shared.handicapRange { handicapRange = range }
        homeCourse = shared.homeCourse
        if !shared.bag.isEmpty { bag = shared.bag }
    }
}

// MARK: Courses

public struct SyncCourse: Codable, Equatable, Sendable {
    public let slug: SpokaneCourse
    public let name: String
    public let displayName: String
    public let par: Int
    public let yards: Int
    public let address: String
    public let proShopPhone: String
    public let cityPageUrl: String

    public init(slug: SpokaneCourse, name: String, displayName: String, par: Int, yards: Int, address: String,
                proShopPhone: String, cityPageUrl: String) {
        self.slug = slug
        self.name = name
        self.displayName = displayName
        self.par = par
        self.yards = yards
        self.address = address
        self.proShopPhone = proShopPhone
        self.cityPageUrl = cityPageUrl
    }
}

public struct SyncCourseList: Codable, Equatable, Sendable {
    public let courses: [SyncCourse]

    public init(courses: [SyncCourse]) {
        self.courses = courses
    }
}

// MARK: Outings

public struct SyncCreateOutingRequest: Codable, Equatable, Sendable {
    public var courseSlug: SpokaneCourse

    public init(courseSlug: SpokaneCourse) {
        self.courseSlug = courseSlug
    }
}

/// One hole's strokes. `golferId` is only for the creator correcting another player; omit it to score yourself.
public struct SyncScoreRequest: Codable, Equatable, Sendable {
    public var hole: Int
    public var strokes: Int
    public var golferId: String?
    /// Putts on the hole, when recorded. Nil leaves the shared scorecard's putts unchanged.
    public var putts: Int?

    public init(hole: Int, strokes: Int, golferId: String? = nil, putts: Int? = nil) {
        self.hole = hole
        self.strokes = strokes
        self.golferId = golferId
        self.putts = putts
    }
}

/// Clearing a score. The score stays as a tombstone on the outing's record and stops counting on the leaderboard and
/// the tab; re-entering the hole restores it. `golferId` is only for the creator clearing another player's score.
public struct SyncScoreClearRequest: Codable, Equatable, Sendable {
    public var hole: Int
    public var golferId: String?

    public init(hole: Int, golferId: String? = nil) {
        self.hole = hole
        self.golferId = golferId
    }
}

public struct SyncGameInput: Codable, Equatable, Sendable {
    public var gameKind: GameKind
    public var stakeCents: Cents
    public var enabled: Bool?
    public var skinsCarryover: Bool?
    public var nassauAutoPress: Bool?

    public init(gameKind: GameKind, stakeCents: Cents, enabled: Bool? = nil, skinsCarryover: Bool? = nil, nassauAutoPress: Bool? = nil) {
        self.gameKind = gameKind
        self.stakeCents = stakeCents
        self.enabled = enabled
        self.skinsCarryover = skinsCarryover
        self.nassauAutoPress = nassauAutoPress
    }
}

public struct SyncGamesRequest: Codable, Equatable, Sendable {
    public var games: [SyncGameInput]
    /// The `gamesVersion` the edit was based on. Required: the server refuses a save without one (400) and a stale one with 409 `games_changed`.
    public var baseVersion: String

    public init(games: [SyncGameInput], baseVersion: String) {
        self.games = games
        self.baseVersion = baseVersion
    }
}

/// Finishing an outing. Every enabled game must be settled, or its kind listed in `voidGames` (a voided game pays nothing).
public struct SyncFinalizeRequest: Codable, Equatable, Sendable {
    public var voidGames: [GameKind]?

    public init(voidGames: [GameKind]? = nil) {
        self.voidGames = voidGames
    }
}

public enum SyncOutingStatus: String, Codable, Equatable, Sendable {
    case open
    case final
}

/// The scoring basis the server uses. Mirrors `ScoringBasis.grossStrokeIndexPending` on the phone.
public enum SyncScoringBasis: String, Codable, Equatable, Sendable {
    case grossStrokeIndexPending = "gross-stroke-index-pending"
}

public struct SyncOuting: Codable, Equatable, Sendable {
    public let code: String
    public let courseSlug: SpokaneCourse
    public let courseName: String
    public let status: SyncOutingStatus
    public let scoringBasis: SyncScoringBasis
    public let scoringBasisLabel: String
    public let createdByGolferId: String
    public let createdAt: Date
    public let finalizedAt: Date?
    /// True once the first score is posted: the games can no longer change. Optional: older servers omit it.
    public var gamesLocked: Bool? = nil
    /// When the games locked. Present only once they have.
    public var gamesLockedAt: Date? = nil
}

public struct SyncOutingPlayer: Codable, Equatable, Sendable, Identifiable {
    public let golferId: String
    public let name: String
    public let joinedAt: Date
    public var id: String { golferId }
}

public struct SyncOutingScore: Codable, Equatable, Sendable {
    public let golferId: String
    public let hole: Int
    public let strokes: Int
    public let enteredByGolferId: String
    public let enteredAt: Date
    /// Putts on the hole, when the server has them.
    public let putts: Int?

    public init(golferId: String, hole: Int, strokes: Int, enteredByGolferId: String, enteredAt: Date, putts: Int? = nil) {
        self.golferId = golferId
        self.hole = hole
        self.strokes = strokes
        self.enteredByGolferId = enteredByGolferId
        self.enteredAt = enteredAt
        self.putts = putts
    }
}

/// What happened to a score, in the outing's append-only record. A `cleared` event carries no strokes; every other
/// kind does. The server writes these; nobody can change or delete them.
public enum SyncScoreEventKind: String, Codable, Equatable, Sendable {
    case entered
    case corrected
    case cleared
    case restored
}

public struct SyncScoreEvent: Codable, Equatable, Sendable {
    /// Whose score this is about.
    public let golferId: String
    public let hole: Int
    public let kind: SyncScoreEventKind
    /// The strokes after the event; absent on a clear.
    public let strokes: Int?
    /// Who did it (the creator can act on another player's score).
    public let actorGolferId: String
    public let createdAt: Date
}

public struct SyncOutingGame: Codable, Equatable, Sendable {
    public let gameKind: GameKind
    public let stakeCents: Cents
    public let enabled: Bool
    public let skinsCarryover: Bool
    public let nassauAutoPress: Bool
}

public struct SyncLeaderboardRow: Codable, Equatable, Sendable, Identifiable {
    public let rank: Int
    public let golferId: String
    public let name: String
    /// Holes with a score entered.
    public let thru: Int
    public let grossStrokes: Int
    /// Gross strokes against par over scored holes that have a published par; 0 when none do.
    public let toPar: Int
    public let isTied: Bool
    public var id: String { golferId }
}

public enum SyncGameStatus: String, Codable, Equatable, Sendable {
    case settled
    case inProgress
    /// The shared data cannot run this game yet (for example Wolf, or the wrong number of players). It pays nothing.
    case needsSetup
    /// The creator finished the outing without this game and voided it. It pays nothing.
    case voided
}

public struct SyncNetLine: Codable, Equatable, Sendable {
    public let golferId: String
    /// Whole cents; positive is owed to the golfer, negative is owed by them.
    public let netCents: Cents
}

public struct SyncGameSettlement: Codable, Equatable, Sendable {
    public let gameKind: GameKind
    public let stakeCents: Cents
    public let status: SyncGameStatus
    public let message: String?
    public let netCents: [SyncNetLine]
}

/// "Dana pays Mike $12.50" as data. `from` and `to` are golfer ids.
public struct SyncTransfer: Codable, Equatable, Sendable {
    public let from: String
    public let to: String
    public let cents: Cents
}

public struct SyncSettlement: Codable, Equatable, Sendable {
    public let scoringBasis: SyncScoringBasis
    public let scoringBasisLabel: String
    /// True once the outing is final and the numbers come from the stored snapshot.
    public let fromSnapshot: Bool
    public let games: [SyncGameSettlement]
    public let netCents: [SyncNetLine]
    public let transfers: [SyncTransfer]
}

/// Everything about one outing: what `GET /api/v1/outings/:code` returns, and what every outing write returns too.
public struct SyncOutingView: Codable, Equatable, Sendable {
    public let outing: SyncOuting
    public let players: [SyncOutingPlayer]
    /// Active scores only; a cleared score stays on the server's record but is not settled or ranked.
    public let scores: [SyncOutingScore]
    /// The append-only score record, oldest first. Optional: older servers omit it.
    public var scoreEvents: [SyncScoreEvent]? = nil
    public let games: [SyncOutingGame]
    public let leaderboard: [SyncLeaderboardRow]
    public let settlement: SyncSettlement
    /// Version of the games settings, sent back as baseVersion so the server can refuse a stale save. Optional: older servers omit it.
    public var gamesVersion: String? = nil
}
