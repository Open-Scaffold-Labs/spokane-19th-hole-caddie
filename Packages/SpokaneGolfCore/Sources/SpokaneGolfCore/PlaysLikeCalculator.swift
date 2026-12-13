import Foundation

/// Elevation-adjusted "plays like" yardage from USGS 3DEP tee and green elevations.
///
/// Rule: every 3 feet of rise adds one yard, every 3 feet of drop takes one away
/// (playsLikeDelta = round(elevationDeltaFeet / 3), half away from zero).
/// Competition mode turns elevation help off entirely, because the Rules of Golf (Rule 4.3a and Model Local Rule G-5)
/// do not allow elevation-adjusted distances in competition. In that mode the yard helpers return the unadjusted number
/// and `adjustment(for:)` / `elevationDeltaFeet(for:)` return nil, so the UI hides both rows instead of showing "Even".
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

    /// Adjustment for a hole, or nil when USGS elevation is missing for its tee or green. Always nil in competition mode.
    public func adjustment(for hole: HoleInfo) -> Int? {
        guard !competitionMode, let delta = hole.elevationDeltaFeet else { return nil }
        return playsLikeYards(elevationDeltaFeet: delta)
    }

    /// Elevation change to show for a hole, or nil when it is unknown or competition mode hides it.
    public func elevationDeltaFeet(for hole: HoleInfo) -> Double? {
        guard !competitionMode else { return nil }
        return hole.elevationDeltaFeet
    }

    /// Where the elevation numbers come from. Shown under the Elevation row.
    public static let elevationProvenance = "OSM hole-line endpoints · USGS 1m lidar"
    /// Shown in place of the Elevation and Plays like rows when competition mode is on.
    public static let competitionModeNote = "Competition mode — elevation & plays-like hidden"
}
