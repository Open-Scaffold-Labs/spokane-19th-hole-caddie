import Foundation

/// Short prep for a course the golfer has not logged a round at. Wording is golfer-reported, never City fact.
public struct FirstVisitGuide: Equatable, Sendable {
    public let course: SpokaneCourse
    public let lines: [String]

    public static let holeCardCaution = "Check each hole card. Illustration · not a GPS map."

    public init(course: SpokaneCourse) {
        self.course = course
        var lines: [String] = []
        if let terrain = TerrainGuide.guide(for: course) { lines.append(terrain.text) }
        lines.append("Arrive early and check in with the starter. \(CheckInGuidance.typical.arrivalLine)")
        lines.append(Self.holeCardCaution)
        self.lines = lines
    }

    /// True when none of the golfer's logged rounds were at this course.
    public static func isFirstVisit(course: SpokaneCourse, history: [RoundSummary]) -> Bool {
        !history.contains { $0.course == course }
    }
}

/// What to know about the hole after the one just scored. Uses only course data already in the app, and says so plainly
/// when a hole has none.
public struct NextHoleGuidance: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case roundComplete
        case details
        case noDetails
        case outOfRange
    }

    public static let noDetailsText = "No hole details yet for this course"
    public static let roundCompleteText = "Round complete"

    public let course: SpokaneCourse
    public let afterHole: Int
    public let state: State
    public let nextHole: Int?
    public let title: String
    public let lines: [String]

    public init(course: SpokaneCourse, afterHole: Int) {
        self.course = course
        self.afterHole = afterHole
        switch afterHole {
        case 18:
            state = .roundComplete
            nextHole = nil
            title = Self.roundCompleteText
            lines = ["That was hole 18."]
        case 0...17:
            let next = afterHole + 1
            nextHole = next
            title = "Next: hole \(next)"
            let details = Self.detailLines(course: course, hole: next)
            if details.isEmpty {
                state = .noDetails
                lines = [Self.noDetailsText]
            } else {
                state = .details
                lines = details
            }
        default:
            state = .outOfRange
            nextHole = nil
            title = "Next hole"
            lines = ["That hole number is not on this course."]
        }
    }

    /// Compass word for a bearing in degrees, 0 = north.
    public static func compassWord(forBearing degrees: Double) -> String {
        let words = ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]
        let normalized = (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return words[Int(((normalized + 22.5) / 45).rounded(.down)) % 8]
    }

    private static func detailLines(course: SpokaneCourse, hole number: Int) -> [String] {
        guard let hole = course.hole(number) else { return [] }
        var lines: [String] = []
        if let par = hole.par {
            lines.append(hole.parSource == .openStreetMapUnconfirmed
                         ? "Par \(par) (from OpenStreetMap, not yet confirmed by the City)" : "Par \(par)")
        }
        if let yards = hole.osmLineYards {
            lines.append("About \(yards) yards along the mapped hole line (a map measurement, not a scorecard yardage)")
        }
        if let delta = hole.elevationDeltaFeet {
            let feet = Int(abs(delta).rounded())
            if feet < 3 {
                lines.append("Tee to green is about level")
            } else {
                lines.append("Green is about \(feet) ft \(delta > 0 ? "above" : "below") the tee")
            }
        }
        if let points = SpokaneGreenPoints.table[course]?[number] {
            let bearing = GolfGeo.bearingDegrees(from: points.tee, to: points.green)
            lines.append("Plays toward the \(compassWord(forBearing: bearing))")
        }
        if !lines.isEmpty && (hole.par == nil || hole.osmLineYards == nil) {
            lines.append("Some details for this hole are not available yet")
        }
        return lines
    }
}
