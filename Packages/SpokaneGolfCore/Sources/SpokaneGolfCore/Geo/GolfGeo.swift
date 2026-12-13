import Foundation

/// A plain latitude and longitude. Core imports no platform location framework; the App target converts its fixes into these.
public struct GeoPoint: Equatable, Codable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Map points for one hole: tee and green, generated from OpenStreetMap hole lines.
struct HolePoints: Equatable, Sendable {
    let teeLat: Double
    let teeLon: Double
    let greenLat: Double
    let greenLon: Double

    var tee: GeoPoint { GeoPoint(latitude: teeLat, longitude: teeLon) }
    var green: GeoPoint { GeoPoint(latitude: greenLat, longitude: greenLon) }
}

public enum GolfGeo {
    public static let metersPerYard = 0.9144

    /// Geodesic distance in meters on the WGS84 ellipsoid (Vincenty inverse). Falls back to the haversine distance
    /// for the rare nearly antipodal pair where the iteration does not converge.
    public static func distanceMeters(from a: GeoPoint, to b: GeoPoint) -> Double {
        let aAxis = 6378137.0
        let f = 1 / 298.257223563
        let bAxis = (1 - f) * aAxis
        if a == b { return 0 }
        let u1 = atan((1 - f) * tan(radians(a.latitude)))
        let u2 = atan((1 - f) * tan(radians(b.latitude)))
        let l = radians(b.longitude - a.longitude)
        var lambda = l
        let sinU1 = sin(u1), cosU1 = cos(u1), sinU2 = sin(u2), cosU2 = cos(u2)
        var sinSigma = 0.0, cosSigma = 0.0, sigma = 0.0, cosSqAlpha = 0.0, cos2SigmaM = 0.0
        var converged = false
        for _ in 0..<100 {
            let sinLambda = sin(lambda), cosLambda = cos(lambda)
            let t1 = cosU2 * sinLambda
            let t2 = cosU1 * sinU2 - sinU1 * cosU2 * cosLambda
            sinSigma = (t1 * t1 + t2 * t2).squareRoot()
            if sinSigma == 0 { return 0 }
            cosSigma = sinU1 * sinU2 + cosU1 * cosU2 * cosLambda
            sigma = atan2(sinSigma, cosSigma)
            let sinAlpha = cosU1 * cosU2 * sinLambda / sinSigma
            cosSqAlpha = 1 - sinAlpha * sinAlpha
            cos2SigmaM = cosSqAlpha == 0 ? 0 : cosSigma - 2 * sinU1 * sinU2 / cosSqAlpha
            let c = f / 16 * cosSqAlpha * (4 + f * (4 - 3 * cosSqAlpha))
            let previous = lambda
            lambda = l + (1 - c) * f * sinAlpha * (sigma + c * sinSigma * (cos2SigmaM + c * cosSigma * (-1 + 2 * cos2SigmaM * cos2SigmaM)))
            if abs(lambda - previous) < 1e-12 { converged = true; break }
        }
        guard converged else { return haversineMeters(from: a, to: b) }
        let uSq = cosSqAlpha * (aAxis * aAxis - bAxis * bAxis) / (bAxis * bAxis)
        let bigA = 1 + uSq / 16384 * (4096 + uSq * (-768 + uSq * (320 - 175 * uSq)))
        let bigB = uSq / 1024 * (256 + uSq * (-128 + uSq * (74 - 47 * uSq)))
        let deltaSigma = bigB * sinSigma * (cos2SigmaM + bigB / 4 * (cosSigma * (-1 + 2 * cos2SigmaM * cos2SigmaM)
            - bigB / 6 * cos2SigmaM * (-3 + 4 * sinSigma * sinSigma) * (-3 + 4 * cos2SigmaM * cos2SigmaM)))
        return bAxis * bigA * (sigma - deltaSigma)
    }

    public static func distanceYards(from a: GeoPoint, to b: GeoPoint) -> Int {
        Int((distanceMeters(from: a, to: b) / metersPerYard).rounded())
    }

    static func haversineMeters(from a: GeoPoint, to b: GeoPoint) -> Double {
        let r = 6371008.8
        let dLat = radians(b.latitude - a.latitude)
        let dLon = radians(b.longitude - a.longitude)
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(radians(a.latitude)) * cos(radians(b.latitude)) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, h.squareRoot()))
    }

    /// Initial bearing from `a` to `b` in degrees, 0 = north.
    public static func bearingDegrees(from a: GeoPoint, to b: GeoPoint) -> Double {
        let lat1 = radians(a.latitude), lat2 = radians(b.latitude), dLon = radians(b.longitude - a.longitude)
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let degrees = atan2(y, x) * 180 / Double.pi
        return (degrees + 360).truncatingRemainder(dividingBy: 360)
    }

    /// A point `meters` from `origin` along `bearing`. Short-range spherical approximation, good to centimeters at golf scale.
    public static func offset(_ origin: GeoPoint, bearingDegrees bearing: Double, meters: Double) -> GeoPoint {
        let r = 6371008.8
        let delta = meters / r
        let theta = radians(bearing)
        let lat1 = radians(origin.latitude), lon1 = radians(origin.longitude)
        let lat2 = asin(sin(lat1) * cos(delta) + cos(lat1) * sin(delta) * cos(theta))
        let lon2 = lon1 + atan2(sin(theta) * sin(delta) * cos(lat1), cos(delta) - sin(lat1) * sin(lat2))
        return GeoPoint(latitude: lat2 * 180 / Double.pi, longitude: lon2 * 180 / Double.pi)
    }

    private static func radians(_ degrees: Double) -> Double { degrees * Double.pi / 180 }
}

/// One GPS reading, already converted from the platform type.
public struct GPSFix: Equatable, Codable, Sendable {
    public let point: GeoPoint
    /// Horizontal accuracy in meters (smaller is better).
    public let horizontalAccuracyMeters: Double
    public let timestamp: Date

    public init(point: GeoPoint, horizontalAccuracyMeters: Double, timestamp: Date) {
        self.point = point
        self.horizontalAccuracyMeters = horizontalAccuracyMeters
        self.timestamp = timestamp
    }
}

public enum GPSBurst {
    public static let maxFixAgeSeconds: TimeInterval = 5
    public static let weakAccuracyMeters = 20.0
    public static let goodAccuracyMeters = 5.0

    /// Result of one "I'm at my ball" burst.
    public enum Result: Equatable, Sendable {
        case fix(GeoPoint, accuracyMeters: Double)
        /// Best accuracy is worse than 20 m, or there was no fresh fix: give no number.
        case weak
    }

    /// Rejects fixes older than 5 s, then takes the median of the three most accurate ones. Weak if the best is over 20 m.
    public static func resolve(_ fixes: [GPSFix], now: Date) -> Result {
        let fresh = fixes.filter {
            $0.horizontalAccuracyMeters >= 0 && now.timeIntervalSince($0.timestamp) <= maxFixAgeSeconds && $0.timestamp <= now.addingTimeInterval(1)
        }
        let best = fresh.sorted { $0.horizontalAccuracyMeters < $1.horizontalAccuracyMeters }.prefix(3)
        guard let top = best.first, top.horizontalAccuracyMeters <= weakAccuracyMeters else { return .weak }
        let lats = best.map(\.point.latitude).sorted()
        let lons = best.map(\.point.longitude).sorted()
        let point = GeoPoint(latitude: lats[lats.count / 2], longitude: lons[lons.count / 2])
        return .fix(point, accuracyMeters: top.horizontalAccuracyMeters)
    }

    /// True once three fixes are 5 m or better, so the burst can stop early.
    public static func hasEnoughGoodFixes(_ fixes: [GPSFix]) -> Bool {
        fixes.filter { $0.horizontalAccuracyMeters >= 0 && $0.horizontalAccuracyMeters <= goodAccuracyMeters }.count >= 3
    }
}

/// Front, center and back yardages for one hole.
public struct GreenDistances: Equatable, Sendable {
    public enum Source: String, Sendable {
        /// Measured from the golfer's GPS fix to the mapped green point.
        case gps
        /// Measured along the mapped hole line from the tee. No GPS involved.
        case teeMapLine
    }

    public let front: Int
    public let center: Int
    public let back: Int
    public let source: Source

    /// The mapped point is the green center; front and back are estimated half a green depth either side.
    public static let halfDepthYards = 8
    public static let estimateLabel = "Front and back are estimated from the mapped green center."
    public static let teeLineLabel = "From the tee along the mapped hole line. Turn on location for distance from your ball."
}

public enum GreenDistanceCalculator {
    /// Yardages to the green from a GPS point. Nil when this hole has no mapped green (most of Esmeralda).
    public static func distances(from point: GeoPoint, course: SpokaneCourse, hole: Int) -> GreenDistances? {
        guard let points = SpokaneGreenPoints.table[course]?[hole] else { return nil }
        let center = GolfGeo.distanceYards(from: point, to: points.green)
        let half = GreenDistances.halfDepthYards
        return GreenDistances(front: max(0, center - half), center: center, back: center + half, source: .gps)
    }

    /// Yardages from the tee along the map line, for when there is no GPS fix. Nil without a mapped line length.
    public static func distancesFromTee(course: SpokaneCourse, hole: Int) -> GreenDistances? {
        guard let line = course.hole(hole)?.osmLineYards else { return nil }
        let half = GreenDistances.halfDepthYards
        return GreenDistances(front: max(0, line - half), center: line, back: line + half, source: .teeMapLine)
    }

    /// Estimated elevation change left to the green, scaling the tee-to-green change by how much of the hole line remains.
    /// Nil when the hole has no USGS elevation. An estimate, never used in Competition Mode.
    public static func remainingElevationDeltaFeet(course: SpokaneCourse, hole: Int, yardsToGreen: Int) -> Double? {
        guard let info = course.hole(hole), let delta = info.elevationDeltaFeet, let line = info.osmLineYards, line > 0 else { return nil }
        let fraction = min(1, max(0, Double(yardsToGreen) / Double(line)))
        return delta * fraction
    }

    /// True when the point is within `radiusYards` of any mapped green or tee on the course. Used to avoid answering
    /// "how far" for a phone that is nowhere near the course.
    public static func isOnCourse(_ point: GeoPoint, course: SpokaneCourse, radiusYards: Int = 1200) -> Bool {
        guard let holes = SpokaneGreenPoints.table[course] else { return false }
        return holes.values.contains { GolfGeo.distanceYards(from: point, to: $0.green) <= radiusYards }
    }
}
