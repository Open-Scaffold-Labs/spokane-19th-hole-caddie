import Foundation

/// Elevation-adjusted "plays like" yardage from USGS 3DEP tee and green elevations.
///
/// Rule: every 3 feet of rise adds one yard, every 3 feet of drop takes one away
/// (playsLikeDelta = round(elevationDeltaFeet / 3), half away from zero).
/// Competition mode turns the adjustment off, because elevation-adjusted distances are not allowed in many
/// tournaments; it then always returns the unadjusted number.
public struct PlaysLikeCalculator: Equatable, Sendable {
    public static let feetPerYard: Double = 3.0

    public var competitionMode: Bool

    public init(competitionMode: Bool = false) {
        self.competitionMode = competitionMode
    }

    /// Yards to add (uphill, positive delta) or subtract (downhill) for a green-minus-tee elevation change in feet.
    public func playsLikeYards(elevationDeltaFeet: Double) -> Int {
        guard !competitionMode, elevationDeltaFeet.isFinite else { return 0 }
        return Int((elevationDeltaFeet / Self.feetPerYard).rounded(.toNearestOrAwayFromZero))
    }

    /// Distance adjusted for elevation. Equals `yards` in competition mode.
    public func playsLikeYards(yards: Int, elevationDeltaFeet: Double) -> Int {
        yards + playsLikeYards(elevationDeltaFeet: elevationDeltaFeet)
    }

    /// Adjustment for a hole, or nil when USGS elevation is missing for its tee or green. 0 in competition mode.
    public func adjustment(for hole: HoleInfo) -> Int? {
        guard let delta = hole.elevationDeltaFeet else { return nil }
        return playsLikeYards(elevationDeltaFeet: delta)
    }
}
