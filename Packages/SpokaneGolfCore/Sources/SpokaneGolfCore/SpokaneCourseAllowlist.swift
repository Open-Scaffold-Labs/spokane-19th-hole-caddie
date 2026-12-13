import Foundation

/// What a course ID is being used for. Every activity goes through the same allowlist.
public enum GolfActivity: String, CaseIterable, Sendable {
    case round
    case caddieSession
    case nineteenthHoleGame
}

public enum CourseAccessError: Error, Equatable, Sendable {
    case notASpokaneMunicipalCourse(String)
}

/// Tees the app lets a golfer pick for scorecard yardages. Hole yardages per tee stay empty until the City scorecard confirms them.
public enum Tee: String, CaseIterable, Codable, Sendable {
    case blue
    case white

    public var displayName: String {
        switch self {
        case .blue: return "Blue"
        case .white: return "White"
        }
    }
}

/// Where a hole value came from. Only these sources are allowed; anything else stays nil.
public enum HoleValueSource: String, Codable, Sendable {
    /// The City of Spokane's published scorecard.
    case cityScorecard
    /// OpenStreetMap par tag, where all 18 OSM pars add up to the City-published course par.
    case openStreetMapCrossCheckedWithCityTotal
    /// OpenStreetMap par tag on a course whose OSM holes are incomplete, so the total cannot be cross-checked.
    case openStreetMapUnconfirmed
}

public enum RatingGender: String, Codable, Sendable {
    case men
    case women
}

/// A City-published course rating and slope for one tee. Rating is stored in tenths (69.1 -> 691) so it stays exact.
public struct TeeRating: Equatable, Hashable, Sendable {
    public let tee: String
    public let gender: RatingGender
    public let courseRatingTenths: Int
    public let slope: Int

    public var courseRating: Double { Double(courseRatingTenths) / 10 }
}

/// One hole of a course, carrying only values an allowed source publishes. nil = not published yet.
public struct HoleInfo: Equatable, Hashable, Sendable {
    public let number: Int
    public let par: Int?
    public let parSource: HoleValueSource?
    /// Stroke index 1–18 (1 = hardest hole). nil until the City scorecard confirms it.
    public let strokeIndex: Int?
    /// Scorecard yardage by tee. Empty until the City scorecard confirms it.
    public let yards: [Tee: Int]
    /// Length of the OpenStreetMap hole line (tee to green) in yards. A map measurement, not a scorecard yardage.
    public let osmLineYards: Int?
    /// USGS 3DEP ground elevation at the tee and the green, in tenths of a foot.
    public let teeElevationFeetTenths: Int?
    public let greenElevationFeetTenths: Int?

    public init(number: Int, par: Int?, parSource: HoleValueSource?, strokeIndex: Int?, yards: [Tee: Int],
                osmLineYards: Int?, teeElevationFeetTenths: Int?, greenElevationFeetTenths: Int?) {
        self.number = number
        self.par = par
        self.parSource = parSource
        self.strokeIndex = strokeIndex
        self.yards = yards
        self.osmLineYards = osmLineYards
        self.teeElevationFeetTenths = teeElevationFeetTenths
        self.greenElevationFeetTenths = greenElevationFeetTenths
    }

    /// Green minus tee elevation in feet (positive = uphill). nil without USGS elevation for both ends.
    public var elevationDeltaFeet: Double? {
        guard let tee = teeElevationFeetTenths, let green = greenElevationFeetTenths else { return nil }
        return Double(green - tee) / 10
    }

    public var teeElevationFeet: Double? { teeElevationFeetTenths.map { Double($0) / 10 } }
    public var greenElevationFeet: Double? { greenElevationFeetTenths.map { Double($0) / 10 } }

    /// True when any scorecard field still waits on the City scorecard.
    public var needsCityConfirmation: Bool {
        strokeIndex == nil || yards.isEmpty || par == nil || parSource == .openStreetMapUnconfirmed
    }

    /// No hole value is invented, so no hole is sample data.
    public var isSampleData: Bool { false }
}

/// Course-level facts and holes, generated from data/spokane-courses-verified.json.
struct CourseRecord: Sendable {
    let cityPar: Int
    let cityYards: Int
    let cityPageURL: String
    let osmPar: Int?
    let osmParsMatchCityTotal: Bool
    let ratings: [TeeRating]
    let holes: [HoleInfo]
}

/// The four City of Spokane municipal courses. This is a closed set: there is no API to add a course at runtime.
public enum SpokaneCourse: String, CaseIterable, Codable, Sendable {
    case downriver = "downriver"
    case esmeralda = "esmeralda"
    case indianCanyon = "indian-canyon"
    case creekAtQualchan = "creek-at-qualchan"

    /// Attribution required wherever course data from this type is shown.
    public static let dataAttribution =
        "Course par, length and ratings: City of Spokane. Hole par and hole lines: © OpenStreetMap contributors (ODbL). Elevation: USGS 3D Elevation Program."

    /// Shown while any hole value still waits on the City scorecard.
    public static let pendingCityScorecardNote = "Hole yardages and stroke index are waiting on the City scorecard."

    public var displayName: String {
        switch self {
        case .downriver: return "Downriver"
        case .esmeralda: return "Esmeralda"
        case .indianCanyon: return "Indian Canyon"
        case .creekAtQualchan: return "The Creek at Qualchan"
        }
    }

    var record: CourseRecord { SpokaneCourseData.record(for: self) }

    /// No course value is invented.
    public var isSampleData: Bool { false }

    /// Course par as published by the City of Spokane.
    public var par: Int { record.cityPar }

    /// Total yards as published by the City of Spokane (longest tees).
    public var cityYards: Int { record.cityYards }

    public var cityPageURL: URL { URL(string: record.cityPageURL)! }

    /// City-published course rating and slope per tee.
    public var ratings: [TeeRating] { record.ratings }

    public var holes: [HoleInfo] { record.holes }

    /// True when every hole has a par and those pars add up to the City course par.
    public var hasCompleteVerifiedHolePars: Bool {
        holes.allSatisfy { $0.par != nil } && holes.reduce(0) { $0 + ($1.par ?? 0) } == par && record.osmParsMatchCityTotal
    }

    /// True once all 18 stroke indexes come from the City scorecard.
    public var hasPublishedStrokeIndexes: Bool { holes.allSatisfy { $0.strokeIndex != nil } }

    public var needsCityConfirmation: Bool { holes.contains { $0.needsCityConfirmation } }

    public func hole(_ number: Int) -> HoleInfo? {
        holes.first { $0.number == number }
    }
}

public enum SpokaneCourseAllowlist {
    public static var allowedCourseIDs: [String] { SpokaneCourse.allCases.map(\.rawValue) }

    /// Exact-match validation. No trimming, case folding, or aliases: anything else is rejected.
    public static func validateCourseID(_ id: String, for activity: GolfActivity) throws -> SpokaneCourse {
        guard let course = SpokaneCourse(rawValue: id) else {
            throw CourseAccessError.notASpokaneMunicipalCourse(id)
        }
        return course
    }
}
