import Foundation

/// A normalized point on the hole canvas: (0, 0) is top-left, (1, 1) is bottom-right.
/// Tee sits near the bottom-center (0.5, 0.80) and the green sits near the top-center (0.5, 0.24).
public struct NormalizedHolePoint: Equatable, Hashable, Sendable, Codable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let defaultTee = NormalizedHolePoint(x: 0.50, y: 0.80)
    public static let defaultGreen = NormalizedHolePoint(x: 0.50, y: 0.24)

    /// Clamps a dragged or tapped target so the reticle stays inside the playable hole canvas.
    public func clampedToPlayableCanvas() -> NormalizedHolePoint {
        NormalizedHolePoint(
            x: min(max(x, 0.08), 0.92),
            y: min(max(y, 0.14), 0.88)
        )
    }

    /// Keeps a dragged target on screen without pulling it away from a tee or green that sits near an edge.
    public func clampedToVisibleCanvas() -> NormalizedHolePoint {
        NormalizedHolePoint(x: min(max(x, 0.03), 0.97), y: min(max(y, 0.03), 0.97))
    }

    public func midpoint(to other: NormalizedHolePoint) -> NormalizedHolePoint {
        NormalizedHolePoint(x: (x + other.x) * 0.5, y: (y + other.y) * 0.5)
    }
}

/// Offline-adjustable wind condition for the Play-hole HUD. Hidden completely in Competition Mode.
public struct WindCondition: Equatable, Hashable, Sendable, Codable {
    /// Wind speed in miles per hour, clamped to 0...40.
    public var speedMph: Int
    /// Direction the wind is blowing toward in screen-relative degrees:
    /// 0 = helping (tee to green / up-screen), 90 = left-to-right, 180 = into (green to tee), 270 = right-to-left.
    public var directionDegrees: Double

    public init(speedMph: Int = 2, directionDegrees: Double = 45) {
        self.speedMph = min(max(speedMph, 0), 40)
        let mod = directionDegrees.truncatingRemainder(dividingBy: 360)
        self.directionDegrees = mod < 0 ? mod + 360 : mod
    }

    public static let gentleDefault = WindCondition(speedMph: 2, directionDegrees: 45)

    /// Short human-readable direction label for the wind sheet and accessibility.
    public var directionLabel: String {
        let sector = Int(((directionDegrees + 22.5).truncatingRemainder(dividingBy: 360)) / 45.0)
        switch sector {
        case 0: return "Helping"
        case 1: return "Helping L→R"
        case 2: return "Cross L→R"
        case 3: return "Into L→R"
        case 4: return "Into"
        case 5: return "Into R→L"
        case 6: return "Cross R→L"
        default: return "Helping R→L"
        }
    }
}

/// Computed two-segment shot plan (Tee → Target → Green) for the Play-hole HUD.
public struct HoleShotPlan: Equatable, Sendable {
    public let tee: NormalizedHolePoint
    public let target: NormalizedHolePoint
    public let green: NormalizedHolePoint
    public let holeLengthYards: Int
    public let teeToTargetRawYards: Int
    public let teeToTargetPlaysLikeYards: Int?
    public let targetToGreenRawYards: Int
    public let targetToGreenPlaysLikeYards: Int?
    public let recommendedClub: Club?
    public let recommendedClubShortCode: String?
    public let showsPlaysLike: Bool
    public let showsWind: Bool
    public let teeToTargetMidpoint: NormalizedHolePoint
    public let targetToGreenMidpoint: NormalizedHolePoint
}

/// Pure geometry, Plays-Like, wind, and club-selection engine for the interactive hole-play target crosshair.
public enum HoleShotPlanner {
    /// Picks a realistic initial target spot on the fairway along the tee-to-green line.
    public static func defaultTarget(
        holeLengthYards: Int,
        driverCarryYards: Int? = nil,
        tee: NormalizedHolePoint = .defaultTee,
        green: NormalizedHolePoint = .defaultGreen
    ) -> NormalizedHolePoint {
        let fraction = defaultTargetFraction(holeLengthYards: holeLengthYards, driverCarryYards: driverCarryYards)
        return NormalizedHolePoint(
            x: tee.x + (green.x - tee.x) * fraction,
            y: tee.y + (green.y - tee.y) * fraction
        ).clampedToPlayableCanvas()
    }

    /// Share of the hole length (from the tee) where the initial target sits: the planned tee shot.
    public static func defaultTargetFraction(holeLengthYards: Int, driverCarryYards: Int? = nil) -> Double {
        let length = max(holeLengthYards, 1)
        let fraction: Double
        if length <= 210 {
            fraction = 0.56
        } else {
            let carry = Double(driverCarryYards ?? 215)
            let maxTarget = max(Double(length) - 35.0, Double(length) * 0.55)
            let chosen = min(carry, min(Double(length) * 0.74, maxTarget))
            fraction = min(max(chosen / Double(length), 0.30), 0.80)
        }
        return fraction
    }

    /// Computes raw yardages, Competition-Mode-aware Plays Like yardages, and recommended approach club.
    public static func plan(
        holeLengthYards: Int,
        elevationDeltaFeet: Double? = nil,
        wind: WindCondition = .gentleDefault,
        target: NormalizedHolePoint,
        tee: NormalizedHolePoint = .defaultTee,
        green: NormalizedHolePoint = .defaultGreen,
        competitionMode: Bool = false,
        tendencies: ClubTendencies = ClubTendencies(),
        horizontalScale: Double = 1,
        clampTarget: Bool = true
    ) -> HoleShotPlan {
        // horizontalScale = view width / view height, so x and y fractions measure the same on-screen distance.
        let clampedTarget = clampTarget ? target.clampedToPlayableCanvas() : target.clampedToVisibleCanvas()
        let length = max(holeLengthYards, 1)
        let axisDx = (green.x - tee.x) * horizontalScale
        let axisDy = green.y - tee.y
        let axisLen = max(hypot(axisDx, axisDy), 0.0001)
        let yardsPerUnit = Double(length) / axisLen

        let seg1Dx = (clampedTarget.x - tee.x) * horizontalScale
        let seg1Dy = clampedTarget.y - tee.y
        let seg1Len = hypot(seg1Dx, seg1Dy)

        let seg2Dx = (green.x - clampedTarget.x) * horizontalScale
        let seg2Dy = green.y - clampedTarget.y
        let seg2Len = hypot(seg2Dx, seg2Dy)

        let teeToTargetRaw = Int((seg1Len * yardsPerUnit).rounded(.toNearestOrAwayFromZero))
        let targetToGreenRaw = Int((seg2Len * yardsPerUnit).rounded(.toNearestOrAwayFromZero))

        let calc = PlaysLikeCalculator(competitionMode: competitionMode)
        let totalElev = elevationDeltaFeet ?? 0.0
        let progress = min(max(((seg1Dx * axisDx) + (seg1Dy * axisDy)) / (axisLen * axisLen), 0.0), 1.0)

        let teeToTargetPlaysLike: Int?
        let targetToGreenPlaysLike: Int?
        let approachClub: Club?

        if competitionMode {
            teeToTargetPlaysLike = nil
            targetToGreenPlaysLike = nil
            approachClub = nil
        } else {
            let elev1 = calc.playsLikeYards(elevationDeltaFeet: totalElev * progress)
            let elev2 = calc.playsLikeYards(elevationDeltaFeet: totalElev * (1.0 - progress))
            let wind1 = windAdjustmentYards(rawYards: teeToTargetRaw, dx: seg1Dx, dy: seg1Dy, wind: wind)
            let wind2 = windAdjustmentYards(rawYards: targetToGreenRaw, dx: seg2Dx, dy: seg2Dy, wind: wind)
            teeToTargetPlaysLike = teeToTargetRaw == 0 ? 0 : max(1, teeToTargetRaw + elev1 + wind1)
            targetToGreenPlaysLike = targetToGreenRaw == 0 ? 0 : max(1, targetToGreenRaw + elev2 + wind2)
            let approachDistance = targetToGreenPlaysLike ?? targetToGreenRaw
            approachClub = approachDistance > 0
                ? tendencies.recommendClub(for: approachDistance, competitionMode: false)
                : nil
        }

        return HoleShotPlan(
            tee: tee,
            target: clampedTarget,
            green: green,
            holeLengthYards: length,
            teeToTargetRawYards: teeToTargetRaw,
            teeToTargetPlaysLikeYards: teeToTargetPlaysLike,
            targetToGreenRawYards: targetToGreenRaw,
            targetToGreenPlaysLikeYards: targetToGreenPlaysLike,
            recommendedClub: approachClub,
            recommendedClubShortCode: approachClub.map(shortClubCode),
            showsPlaysLike: !competitionMode,
            showsWind: !competitionMode,
            teeToTargetMidpoint: tee.midpoint(to: clampedTarget),
            targetToGreenMidpoint: clampedTarget.midpoint(to: green)
        )
    }

    /// Wind adjustment in yards for one shot vector: headwind adds ~1% per mph, tailwind subtracts ~0.5% per mph.
    public static func windAdjustmentYards(rawYards: Int, dx: Double, dy: Double, wind: WindCondition) -> Int {
        guard rawYards > 0, wind.speedMph > 0 else { return 0 }
        let len = hypot(dx, dy)
        guard len > 0.0001 else { return 0 }
        let shotUnitX = dx / len
        let shotUnitY = dy / len
        let rad = wind.directionDegrees * .pi / 180.0
        // 0 deg = blowing straight up-screen (0, -1); 90 deg = blowing right (1, 0).
        let windUnitX = sin(rad)
        let windUnitY = -cos(rad)
        let helping = (shotUnitX * windUnitX) + (shotUnitY * windUnitY)
        let rawEffect: Double
        if helping < 0 {
            rawEffect = (-helping) * Double(wind.speedMph) * 0.01 * Double(rawYards)
        } else {
            rawEffect = -helping * Double(wind.speedMph) * 0.005 * Double(rawYards)
        }
        return Int(rawEffect.rounded(.toNearestOrAwayFromZero))
    }

    /// Compact badge code for HUD pills (e.g. "Dr", "3W", "7i", "PW", "GW", "SW", "LW").
    public static func shortClubCode(_ club: Club) -> String {
        switch club {
        case .driver: return "Dr"
        case .wood3: return "3W"
        case .wood5: return "5W"
        case .wood7: return "7W"
        case .hybrid3: return "3H"
        case .hybrid4: return "4H"
        case .hybrid5: return "5H"
        case .hybrid6: return "6H"
        case .iron3: return "3i"
        case .iron4: return "4i"
        case .iron5: return "5i"
        case .iron6: return "6i"
        case .iron7: return "7i"
        case .iron8: return "8i"
        case .iron9: return "9i"
        case .pitchingWedge: return "PW"
        case .gapWedge: return "GW"
        case .sandWedge: return "SW"
        case .lobWedge: return "LW"
        case .putter: return "Putter"
        }
    }
}
