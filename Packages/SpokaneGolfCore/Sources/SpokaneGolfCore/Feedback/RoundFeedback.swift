import Foundation

public enum FeedbackArea: String, Codable, CaseIterable, Sendable {
    case booking, checkIn, pace, staff, courseCondition

    public var displayName: String {
        switch self {
        case .booking: return "Booking"
        case .checkIn: return "Check-in"
        case .pace: return "Pace of play"
        case .staff: return "Staff"
        case .courseCondition: return "Course condition"
        }
    }
}

public enum AcceptableTimeAnswer: String, Codable, CaseIterable, Sendable {
    case yes, no, didNotTry

    public var displayName: String {
        switch self {
        case .yes: return "Yes"
        case .no: return "No"
        case .didNotTry: return "Did not try"
        }
    }
}

public enum ActualPaceAnswer: String, Codable, CaseIterable, Sendable {
    case faster, aboutRight, slower, notSure

    public var displayName: String {
        switch self {
        case .faster: return "Faster than expected"
        case .aboutRight: return "About right"
        case .slower: return "Slower than expected"
        case .notSure: return "Not sure"
        }
    }
}

public enum FeedbackError: Error, Equatable, Sendable {
    case ratingOutOfRange(FeedbackArea, Int)
    case commentTooLong(Int)
    case cartAnswerWithoutCart
    case partySizeOutOfRange(Int)
}

public enum FeedbackLimits {
    public static let ratingRange = 1...5
    public static let commentLimit = 500
    public static let privacyNote = "Your answers stay on this phone. Nothing is sent anywhere."
}

/// How a visit went, split by area. Kept on this phone only.
public struct RoundFeedback: Equatable, Codable, Sendable, Identifiable {
    public let id: String
    public let course: SpokaneCourse
    public let playedOn: Date
    public let createdAt: Date
    public let reservationID: String?
    public let gotAcceptableTeeTime: AcceptableTimeAnswer
    public let understoodPoliciesBeforeArrival: Bool?
    public let cartUsed: Bool
    public let cartRulesWereClear: Bool?
    public let ratings: [FeedbackArea: Int]
    public let actualPaceVsExpected: ActualPaceAnswer?
    public let wouldPlayAgain: Bool?
    public let comment: String?

    public init(
        id: String = UUID().uuidString, course: SpokaneCourse, playedOn: Date, createdAt: Date, reservationID: String? = nil,
        gotAcceptableTeeTime: AcceptableTimeAnswer = .didNotTry, understoodPoliciesBeforeArrival: Bool? = nil, cartUsed: Bool = false,
        cartRulesWereClear: Bool? = nil, ratings: [FeedbackArea: Int] = [:], actualPaceVsExpected: ActualPaceAnswer? = nil,
        wouldPlayAgain: Bool? = nil, comment: String? = nil
    ) throws {
        for (area, value) in ratings where !FeedbackLimits.ratingRange.contains(value) {
            throw FeedbackError.ratingOutOfRange(area, value)
        }
        let trimmed = comment?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, trimmed.count > FeedbackLimits.commentLimit { throw FeedbackError.commentTooLong(trimmed.count) }
        if !cartUsed && cartRulesWereClear != nil { throw FeedbackError.cartAnswerWithoutCart }
        self.id = id
        self.course = course
        self.playedOn = playedOn
        self.createdAt = createdAt
        self.reservationID = reservationID
        self.gotAcceptableTeeTime = gotAcceptableTeeTime
        self.understoodPoliciesBeforeArrival = understoodPoliciesBeforeArrival
        self.cartUsed = cartUsed
        self.cartRulesWereClear = cartRulesWereClear
        self.ratings = ratings
        self.actualPaceVsExpected = actualPaceVsExpected
        self.wouldPlayAgain = wouldPlayAgain
        self.comment = (trimmed?.isEmpty ?? true) ? nil : trimmed
    }
}

public enum BookingAttemptOutcome: String, Codable, CaseIterable, Sendable {
    case couldNotFindTime, gotDifferentTime, singleNotAllowed, otherReason

    public var displayName: String {
        switch self {
        case .couldNotFindTime: return "Could not find a time"
        case .gotDifferentTime: return "Got a different time than I wanted"
        case .singleNotAllowed: return "Could not book as a single"
        case .otherReason: return "Another reason"
        }
    }
}

/// A booking try that did not work out, logged by the golfer so the problem is counted.
public struct BookingAttempt: Equatable, Codable, Sendable, Identifiable {
    public let id: String
    public let course: SpokaneCourse
    public let dateWanted: Date
    public let partySize: Int
    public let outcome: BookingAttemptOutcome
    public let note: String?
    public let loggedAt: Date

    public init(id: String = UUID().uuidString, course: SpokaneCourse, dateWanted: Date, partySize: Int,
                outcome: BookingAttemptOutcome, note: String? = nil, loggedAt: Date) throws {
        guard TeeTimeReservation.partySizeRange.contains(partySize) else { throw FeedbackError.partySizeOutOfRange(partySize) }
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, trimmed.count > FeedbackLimits.commentLimit { throw FeedbackError.commentTooLong(trimmed.count) }
        self.id = id
        self.course = course
        self.dateWanted = dateWanted
        self.partySize = partySize
        self.outcome = outcome
        self.note = (trimmed?.isEmpty ?? true) ? nil : trimmed
        self.loggedAt = loggedAt
    }
}

/// Everything the golfer has said about visits, in one local file.
public struct FeedbackLog: Equatable, Codable, Sendable {
    public private(set) var feedback: [RoundFeedback]
    public private(set) var attempts: [BookingAttempt]

    public init(feedback: [RoundFeedback] = [], attempts: [BookingAttempt] = []) {
        self.feedback = feedback
        self.attempts = attempts
    }

    public mutating func add(_ item: RoundFeedback) { feedback.append(item) }
    public mutating func add(_ attempt: BookingAttempt) { attempts.append(attempt) }

    public func feedback(forReservation id: String) -> RoundFeedback? { feedback.first { $0.reservationID == id } }
}

public typealias FeedbackLogStore = LocalJSONFileStore<FeedbackLog>

/// Counts and averages over the log, optionally for one course.
public struct FeedbackSummary: Equatable, Sendable {
    public let feedbackCount: Int
    public let averagePerArea: [FeedbackArea: Double]
    /// Share of "yes" among the golfers who tried to get a time (yes or no). nil when nobody answered either.
    public let acceptableTimeShare: Double?
    public let unsuccessfulAttemptCount: Int

    public init(log: FeedbackLog, course: SpokaneCourse? = nil) {
        let items = log.feedback.filter { course == nil || $0.course == course }
        feedbackCount = items.count
        var averages: [FeedbackArea: Double] = [:]
        for area in FeedbackArea.allCases {
            let values = items.compactMap { $0.ratings[area] }
            if !values.isEmpty { averages[area] = Double(values.reduce(0, +)) / Double(values.count) }
        }
        averagePerArea = averages
        let tried = items.filter { $0.gotAcceptableTeeTime != .didNotTry }
        acceptableTimeShare = tried.isEmpty ? nil : Double(tried.filter { $0.gotAcceptableTeeTime == .yes }.count) / Double(tried.count)
        unsuccessfulAttemptCount = log.attempts.filter { course == nil || $0.course == course }.count
    }
}
