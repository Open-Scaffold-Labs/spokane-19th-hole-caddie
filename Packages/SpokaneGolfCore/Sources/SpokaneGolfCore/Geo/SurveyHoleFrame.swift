import Foundation

// Framing for the satellite hole view: which way the hole plays, where to centre the camera, how much ground to
// show, and where along the tee-to-green line a distance falls. Pure math on survey points so it can be tested
// without a map; the app turns the result into a map camera.

extension SurveyProjection {
    /// The inverse of `project`: rotated metres back to a survey point. Exact to the same flat-earth approximation
    /// `project` uses, which is far below a pixel over a golf hole.
    public func unproject(_ xy: SurveyXY) -> SyncSurveyPoint {
        let cosine = cos(rotationRadians)
        let sine = sin(rotationRadians)
        let rawX = xy.x * cosine + xy.y * sine
        let rawY = -xy.x * sine + xy.y * cosine
        let latitudeScale = cos(reference.latitude * .pi / 180)
        let latitude = reference.latitude + rawY / SurveyProjection.earthRadiusMeters * 180 / .pi
        let longitude = reference.longitude + rawX / (SurveyProjection.earthRadiusMeters * latitudeScale) * 180 / .pi
        return SyncSurveyPoint(latitude: latitude, longitude: longitude)
    }
}

public struct SurveyHoleFrame: Equatable, Sendable {
    /// Tee-to-green bearing in degrees clockwise from north: the map heading that makes the hole play up the screen.
    public let headingDegrees: Double
    /// Centre of the framed ground (the middle of the hole plus its shapes and padding).
    public let center: SyncSurveyPoint
    /// Ground to show along the playing line and across it, in metres, padding included.
    public let lengthMeters: Double
    public let widthMeters: Double
    public let projection: SurveyProjection

    /// Frames the hole from tee to the back of the green, widened to take in every shape passed (fairway, green,
    /// hazards), with `paddingMeters` on every side.
    /// `includeTee: false` frames only the green end (and the shapes) while keeping the hole's heading.
    public static func make(tee: SyncSurveyPoint, green: SyncSurveyPoint, includeTee: Bool = true,
                            shapes: [[SyncSurveyPoint]], paddingMeters: Double = 25) -> SurveyHoleFrame {
        let projection = SurveyProjection.teeToGreen(tee: tee, green: green)
        var points = includeTee ? [projection.project(tee), projection.project(green)] : [projection.project(green)]
        points += shapes.flatMap { $0.map(projection.project) }
        let minX = (points.map(\.x).min() ?? 0) - paddingMeters
        let maxX = (points.map(\.x).max() ?? 0) + paddingMeters
        let minY = (points.map(\.y).min() ?? 0) - paddingMeters
        let maxY = (points.map(\.y).max() ?? 0) + paddingMeters
        let center = projection.unproject(SurveyXY(x: (minX + maxX) / 2, y: (minY + maxY) / 2))
        // The projection rotates the tee->green vector onto +y; that rotation is the compass bearing of the hole.
        var heading = projection.rotationRadians * 180 / .pi
        heading = heading.truncatingRemainder(dividingBy: 360)
        if heading < 0 { heading += 360 }
        return SurveyHoleFrame(headingDegrees: heading, center: center, lengthMeters: maxY - minY,
                               widthMeters: maxX - minX, projection: projection)
    }

    /// The point `meters` along a polyline from its first point (the tee), clamped to the line's ends.
    public static func point(along line: [SyncSurveyPoint], meters: Double) -> SyncSurveyPoint? {
        guard let first = line.first else { return nil }
        guard line.count > 1 else { return first }
        let local = SurveyProjection(reference: first, rotationRadians: 0)
        var walked = 0.0
        for index in 1..<line.count {
            let a = local.project(line[index - 1])
            let c = local.project(line[index])
            let segment = a.distance(to: c)
            if walked + segment >= meters, segment > 0 {
                let t = max(0, (meters - walked) / segment)
                return local.unproject(SurveyXY(x: a.x + (c.x - a.x) * t, y: a.y + (c.y - a.y) * t))
            }
            walked += segment
        }
        return line.last
    }

    /// A yardage arc `yards` from `center` (the green), spanning `halfAngleDegrees` either side of the line back
    /// toward the tee: the "150 to the middle" ring. Empty when the tee is closer than the arc.
    public func arc(yards: Int, around center: SyncSurveyPoint, toward tee: SyncSurveyPoint,
                    halfAngleDegrees: Double = 32, steps: Int = 24) -> [SyncSurveyPoint] {
        let radius = Double(yards) * SurveyProjection.metersPerYard
        let c = projection.project(center)
        let t = projection.project(tee)
        guard c.distance(to: t) > radius + 5 else { return [] }
        let base = atan2(t.y - c.y, t.x - c.x)
        let half = halfAngleDegrees * .pi / 180
        return (0...steps).map { step in
            let angle = base - half + 2 * half * Double(step) / Double(steps)
            return projection.unproject(SurveyXY(x: c.x + radius * cos(angle), y: c.y + radius * sin(angle)))
        }
    }
}
