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

/// One hole of a course. v1 values are sample data, not an official scorecard.
public struct HoleInfo: Equatable, Hashable, Sendable {
    public let number: Int
    public let par: Int
    /// Stroke index 1–18 (1 = hardest hole, receives a handicap stroke first).
    public let strokeIndex: Int
    public let yards: [Tee: Int]
    public let isSampleData: Bool

    public init(number: Int, par: Int, strokeIndex: Int, yards: [Tee: Int], isSampleData: Bool = true) {
        self.number = number
        self.par = par
        self.strokeIndex = strokeIndex
        self.yards = yards
        self.isSampleData = isSampleData
    }
}

/// The four City of Spokane municipal courses. This is a closed set: there is no API to add a course at runtime.
public enum SpokaneCourse: String, CaseIterable, Codable, Sendable {
    case downriver = "downriver"
    case esmeralda = "esmeralda"
    case indianCanyon = "indian-canyon"
    case creekAtQualchan = "creek-at-qualchan"

    /// Label required wherever hole data from this type is shown.
    public static let sampleDataLabel = "Sample v1 scorecard data — not official"

    public var displayName: String {
        switch self {
        case .downriver: return "Downriver"
        case .esmeralda: return "Esmeralda"
        case .indianCanyon: return "Indian Canyon"
        case .creekAtQualchan: return "The Creek at Qualchan"
        }
    }

    /// Always true in v1: every hole below is invented sample data.
    public var isSampleData: Bool { true }

    public var holes: [HoleInfo] { Self.makeHoles(pars: pars, strokeIndexes: strokeIndexes, blue: blueYards, white: whiteYards) }

    public var par: Int { pars.reduce(0, +) }

    public func hole(_ number: Int) -> HoleInfo? {
        holes.first { $0.number == number }
    }

    private static func makeHoles(pars: [Int], strokeIndexes: [Int], blue: [Int], white: [Int]) -> [HoleInfo] {
        (0..<18).map { i in
            HoleInfo(number: i + 1, par: pars[i], strokeIndex: strokeIndexes[i], yards: [.blue: blue[i], .white: white[i]])
        }
    }

    private var pars: [Int] {
        switch self {
        case .downriver: return [4, 4, 3, 5, 4, 4, 3, 5, 4, 4, 5, 3, 4, 4, 5, 3, 4, 4]
        case .esmeralda: return [4, 3, 5, 4, 4, 4, 3, 5, 4, 4, 4, 3, 5, 4, 4, 3, 4, 5]
        case .indianCanyon: return [4, 4, 5, 3, 4, 4, 3, 5, 4, 4, 3, 4, 5, 4, 4, 3, 5, 4]
        case .creekAtQualchan: return [4, 5, 3, 4, 4, 3, 5, 4, 4, 4, 3, 5, 4, 4, 4, 3, 5, 4]
        }
    }

    private var strokeIndexes: [Int] {
        switch self {
        case .downriver: return [7, 3, 15, 1, 11, 9, 17, 5, 13, 8, 2, 16, 10, 4, 6, 18, 12, 14]
        case .esmeralda: return [5, 15, 3, 9, 1, 11, 17, 7, 13, 6, 12, 18, 2, 10, 4, 16, 14, 8]
        case .indianCanyon: return [9, 5, 3, 17, 1, 11, 15, 7, 13, 10, 18, 6, 4, 2, 12, 16, 8, 14]
        case .creekAtQualchan: return [11, 1, 17, 7, 5, 15, 3, 9, 13, 12, 16, 2, 8, 10, 4, 18, 6, 14]
        }
    }

    private var blueYards: [Int] {
        switch self {
        case .downriver: return [395, 410, 175, 520, 365, 385, 150, 535, 405, 380, 545, 190, 420, 370, 510, 165, 400, 430]
        case .esmeralda: return [370, 165, 505, 390, 415, 360, 185, 530, 380, 395, 375, 160, 540, 405, 350, 175, 385, 515]
        case .indianCanyon: return [400, 385, 525, 180, 420, 375, 160, 510, 390, 365, 170, 410, 535, 395, 380, 155, 545, 420]
        case .creekAtQualchan: return [405, 545, 185, 380, 420, 175, 530, 395, 365, 410, 190, 550, 375, 430, 355, 170, 525, 400]
        }
    }

    private var whiteYards: [Int] {
        switch self {
        case .downriver: return [370, 385, 155, 495, 340, 360, 130, 510, 380, 355, 520, 170, 395, 345, 485, 145, 375, 405]
        case .esmeralda: return [345, 145, 480, 365, 390, 335, 160, 505, 355, 370, 350, 140, 515, 380, 325, 155, 360, 490]
        case .indianCanyon: return [375, 360, 500, 155, 395, 350, 140, 485, 365, 340, 150, 385, 510, 370, 355, 135, 520, 395]
        case .creekAtQualchan: return [380, 520, 160, 355, 395, 150, 505, 370, 340, 385, 165, 525, 350, 405, 330, 145, 500, 375]
        }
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
