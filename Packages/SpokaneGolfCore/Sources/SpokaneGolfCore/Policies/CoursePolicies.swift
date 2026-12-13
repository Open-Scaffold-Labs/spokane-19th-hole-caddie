import Foundation

/// Whether the City's cart rule for a course is known. The City does not publish a cart age or driver's-licence rule in
/// any source this app uses, so every course ships as `.notYetConfirmed`. To record a confirmed rule, change one line in
/// `CoursePolicyData.cartRules`.
public enum CartRuleStatus: Equatable, Codable, Sendable {
    case notYetConfirmed
    case confirmed(CartRequirement)
}

/// A cart requirement a pro shop has confirmed, with where it came from.
public struct CartRequirement: Equatable, Codable, Sendable {
    public let minimumAge: Int?
    public let requiresDriversLicence: Bool
    public let sourceNote: String
    /// Calendar day the rule was last checked, as yyyy-MM-dd.
    public let reviewedOn: String

    public init(minimumAge: Int?, requiresDriversLicence: Bool, sourceNote: String, reviewedOn: String) {
        self.minimumAge = minimumAge
        self.requiresDriversLicence = requiresDriversLicence
        self.sourceNote = sourceNote
        self.reviewedOn = reviewedOn
    }
}

public struct CartRule: Equatable, Codable, Sendable {
    public let status: CartRuleStatus

    public init(status: CartRuleStatus) {
        self.status = status
    }

    public static let notYetConfirmed = CartRule(status: .notYetConfirmed)

    public static let notConfirmedText =
        "Cart rules, including any age or driver's-licence requirement, are set by each pro shop and are not confirmed in this app yet. Call the pro shop before you book a cart."

    public var isConfirmed: Bool {
        if case .confirmed = status { return true }
        return false
    }

    /// The one sentence that states the cart rule. A confirmed rule is stated plainly; otherwise the not-confirmed copy.
    public var statement: String {
        switch status {
        case .notYetConfirmed:
            return Self.notConfirmedText
        case let .confirmed(requirement):
            switch (requirement.minimumAge, requirement.requiresDriversLicence) {
            case let (age?, true): return "Carts: drivers must be at least \(age) and show a valid driver's licence"
            case let (age?, false): return "Carts: drivers must be at least \(age)"
            case (nil, true): return "Carts: drivers must show a valid driver's licence"
            case (nil, false): return "Carts: no minimum age or driver's-licence requirement"
            }
        }
    }

    /// Where a confirmed rule came from, for small print. nil while unconfirmed.
    public var sourceLine: String? {
        guard case let .confirmed(requirement) = status else { return nil }
        return "\(requirement.sourceNote) (checked \(requirement.reviewedOn))"
    }
}

/// How online booking works, from the City's online tee time page (retrieved 2026-12-13). No amounts: the app never shows
/// prices or fees.
public struct BookingRules: Equatable, Codable, Sendable {
    public let windowDays: Int
    public let releaseHour24: Int
    public let maxFoursomesPerPersonPerDay: Int
    public let cardRequired: Bool
    public let cancellationNoticeHours: Int
    public let sameDayCancellationNoticeHours: Int
    public let noShowFeeApplies: Bool
    public let discountsAppliedAtCheckIn: Bool

    public init(windowDays: Int = 7, releaseHour24: Int = 14, maxFoursomesPerPersonPerDay: Int = 2, cardRequired: Bool = true,
                cancellationNoticeHours: Int = 24, sameDayCancellationNoticeHours: Int = 3, noShowFeeApplies: Bool = true,
                discountsAppliedAtCheckIn: Bool = true) {
        self.windowDays = windowDays
        self.releaseHour24 = releaseHour24
        self.maxFoursomesPerPersonPerDay = maxFoursomesPerPersonPerDay
        self.cardRequired = cardRequired
        self.cancellationNoticeHours = cancellationNoticeHours
        self.sameDayCancellationNoticeHours = sameDayCancellationNoticeHours
        self.noShowFeeApplies = noShowFeeApplies
        self.discountsAppliedAtCheckIn = discountsAppliedAtCheckIn
    }

    public static let city = BookingRules()

    public static let sourceNote = "From the City of Spokane online tee time page, retrieved 2026-12-13."

    public var windowLine: String {
        "Online tee times open \(windowDays) days ahead at 2 p.m. Outside that window, book by phone at the pre-book rate."
    }

    public var limitLine: String {
        "Up to \(maxFoursomesPerPersonPerDay) foursomes per person per day."
    }

    public var cardLine: String {
        cardRequired ? "A valid credit card is required to book online." : "No credit card is needed to book online."
    }

    public var cancellationLine: String {
        "Cancel or change with \(cancellationNoticeHours) hours' notice, or \(sameDayCancellationNoticeHours) hours if you booked for same-day play."
    }

    public var noShowLine: String {
        noShowFeeApplies ? "Late changes and no-shows can be charged a no-show fee per player." : "No no-show fee is listed."
    }

    public var discountLine: String {
        discountsAppliedAtCheckIn ? "Discounts are applied at check-in on the day." : ""
    }

    /// Hours of notice that apply to a reservation made on the same calendar day as play, or earlier.
    public func noticeHours(bookedSameDay: Bool) -> Int {
        bookedSameDay ? sameDayCancellationNoticeHours : cancellationNoticeHours
    }
}

/// Check-in and round-length suggestions. The City does not publish either, so they are labelled as typical.
public struct CheckInGuidance: Equatable, Codable, Sendable {
    public let suggestedArrivalMinutesBefore: Int
    public let typicalRoundMinutes18: Int

    public init(suggestedArrivalMinutesBefore: Int = 30, typicalRoundMinutes18: Int = 255) {
        self.suggestedArrivalMinutesBefore = suggestedArrivalMinutesBefore
        self.typicalRoundMinutes18 = typicalRoundMinutes18
    }

    public static let typical = CheckInGuidance()

    public static let notPublishedLabel = "typical, not City-published"

    public var arrivalLine: String {
        "Suggested: arrive about \(suggestedArrivalMinutesBefore) minutes before your tee time (\(Self.notPublishedLabel))."
    }

    public func typicalRoundMinutes(holes: Int) -> Int {
        holes <= 9 ? typicalRoundMinutes18 / 2 : typicalRoundMinutes18
    }

    public var roundLengthLine: String {
        let total = typicalRoundMinutes18
        return "A typical 18-hole round is about \(total / 60) h \(total % 60) min (\(Self.notPublishedLabel))."
    }
}

/// Short, golfer-reported impressions of each course. These are not City facts.
public struct TerrainGuide: Equatable, Codable, Sendable {
    public let text: String

    public init(text: String) {
        self.text = text
    }

    public static func guide(for course: SpokaneCourse) -> TerrainGuide? {
        switch course {
        case .indianCanyon: return TerrainGuide(text: "Golfers describe Indian Canyon as hilly, and say carts help.")
        case .creekAtQualchan:
            return TerrainGuide(text: "Golfers describe a dramatic opening tee shot and some unconventional holes. Check each hole card.")
        case .downriver: return TerrainGuide(text: "Golfers describe Downriver as busy. Check in with the starter early.")
        case .esmeralda:
            return TerrainGuide(text: "Golfers describe Esmeralda as walkable and approachable, with lessons available (ask the pro shop).")
        }
    }
}

public struct ProShopContact: Equatable, Codable, Sendable {
    public let phone: String

    public init(phone: String) {
        self.phone = phone
    }

    public static func contact(for course: SpokaneCourse) -> ProShopContact {
        switch course {
        case .downriver: return ProShopContact(phone: "509-327-5269")
        case .esmeralda: return ProShopContact(phone: "509-487-6291")
        case .indianCanyon: return ProShopContact(phone: "509-747-5353")
        case .creekAtQualchan: return ProShopContact(phone: "509-448-9317")
        }
    }

    public func line(for course: SpokaneCourse) -> String {
        "\(course.displayName) pro shop: \(phone)"
    }
}

/// The one place a cart rule is recorded. Replace `.notYetConfirmed` with
/// `CartRule(status: .confirmed(CartRequirement(minimumAge: N, requiresDriversLicence: true, sourceNote: "...", reviewedOn: "yyyy-MM-dd")))`
/// once a pro shop or the City confirms it.
public enum CoursePolicyData {
    public static let cartRules: [SpokaneCourse: CartRule] = [
        .downriver: .notYetConfirmed,
        .esmeralda: .notYetConfirmed,
        .indianCanyon: .notYetConfirmed,
        .creekAtQualchan: .notYetConfirmed,
    ]
}

public struct CoursePolicyPack: Equatable, Sendable {
    public let course: SpokaneCourse
    public let cartRule: CartRule
    public let booking: BookingRules
    public let checkIn: CheckInGuidance
    public let terrain: TerrainGuide?
    public let proShop: ProShopContact

    public init(course: SpokaneCourse, cartRule: CartRule, booking: BookingRules = .city, checkIn: CheckInGuidance = .typical,
                terrain: TerrainGuide?, proShop: ProShopContact) {
        self.course = course
        self.cartRule = cartRule
        self.booking = booking
        self.checkIn = checkIn
        self.terrain = terrain
        self.proShop = proShop
    }

    public static func pack(for course: SpokaneCourse, cartRules: [SpokaneCourse: CartRule] = CoursePolicyData.cartRules) -> CoursePolicyPack {
        CoursePolicyPack(course: course, cartRule: cartRules[course] ?? .notYetConfirmed, terrain: TerrainGuide.guide(for: course),
                         proShop: ProShopContact.contact(for: course))
    }

    public static var all: [CoursePolicyPack] { SpokaneCourse.allCases.map { pack(for: $0) } }

    /// Ordered "Before you go" reminders. The cart rule comes first because it is the one golfers have been surprised by.
    public var beforeYouGoLines: [String] {
        var lines = [cartRule.statement, checkIn.arrivalLine, booking.cancellationLine, booking.noShowLine]
        if booking.discountsAppliedAtCheckIn { lines.append(booking.discountLine) }
        lines.append(checkIn.roundLengthLine)
        if let terrain { lines.append(terrain.text) }
        lines.append(proShop.line(for: course))
        return lines
    }

    /// How booking works, for a "How booking works" disclosure.
    public var bookingRuleLines: [String] {
        [booking.windowLine, booking.limitLine, booking.cardLine, booking.cancellationLine, booking.noShowLine, booking.discountLine]
            .filter { !$0.isEmpty }
    }
}

/// Shown the moment a golfer says they want a cart. The cart rule line is always first.
public struct CartBookingNotice: Equatable, Sendable {
    public let course: SpokaneCourse
    public let lines: [String]
    public let acknowledgementLabel: String

    public init(course: SpokaneCourse, cartRules: [SpokaneCourse: CartRule] = CoursePolicyData.cartRules) {
        let pack = CoursePolicyPack.pack(for: course, cartRules: cartRules)
        self.course = course
        var lines = [pack.cartRule.statement]
        if let source = pack.cartRule.sourceLine { lines.append(source) }
        lines.append(pack.proShop.line(for: course))
        lines.append("This app does not book carts. Confirm your cart with the pro shop.")
        self.lines = lines
        self.acknowledgementLabel = "I've read the cart rules for \(course.displayName)"
    }
}
