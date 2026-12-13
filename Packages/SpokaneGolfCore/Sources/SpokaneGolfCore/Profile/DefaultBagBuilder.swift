import Foundation

/// Builds a realistic 13 or 14 club bag from a handicap range and the golfer's driver carry.
public enum DefaultBagBuilder {
    /// Each club's carry as a share of the driver carry. Real bags step about 10 to 15 yards per iron.
    private static let ratios: [Club: Double] = [
        .driver: 1.0, .wood3: 0.90, .wood5: 0.84, .wood7: 0.80,
        .hybrid3: 0.82, .hybrid4: 0.79, .hybrid5: 0.76, .hybrid6: 0.73,
        .iron3: 0.78, .iron4: 0.75, .iron5: 0.71, .iron6: 0.67, .iron7: 0.625, .iron8: 0.58, .iron9: 0.54,
        .pitchingWedge: 0.49, .gapWedge: 0.44, .sandWedge: 0.38, .lobWedge: 0.33,
    ]

    public static let driverRange = 100...350

    /// Carry for one club given the driver carry, rounded to the nearest yard.
    public static func suggestedCarry(for club: Club, driverYards: Int) -> Int? {
        guard !club.isPutter, let ratio = ratios[club] else { return nil }
        let driver = min(max(driverYards, driverRange.lowerBound), driverRange.upperBound)
        return Int((Double(driver) * ratio).rounded())
    }

    /// Club list for a range. Better players carry a 4 iron and a lob wedge; newer golfers carry easier hybrids and a 5 wood.
    public static func clubs(for range: HandicapRange) -> [Club] {
        switch range {
        case .zeroToFive, .sixToTen:
            return [.driver, .wood3, .hybrid4, .iron4, .iron5, .iron6, .iron7, .iron8, .iron9,
                    .pitchingWedge, .gapWedge, .sandWedge, .lobWedge, .putter]
        case .elevenToFifteen:
            return [.driver, .wood3, .hybrid4, .iron5, .iron6, .iron7, .iron8, .iron9,
                    .pitchingWedge, .gapWedge, .sandWedge, .lobWedge, .putter]
        case .sixteenToTwenty, .twentyOnePlus, .justGettingStarted:
            return [.driver, .wood3, .wood5, .hybrid4, .iron5, .iron6, .iron7, .iron8, .iron9,
                    .pitchingWedge, .gapWedge, .sandWedge, .putter]
        }
    }

    /// Every carry here is a default, so every club is flagged as an estimate, except the driver when the golfer
    /// supplied that number themselves.
    public static func bag(for range: HandicapRange, driverYards: Int, driverEntered: Bool = false) -> [ClubEntry] {
        var previous: Int?
        var entries: [ClubEntry] = []
        for club in clubs(for: range) {
            guard var carry = suggestedCarry(for: club, driverYards: driverYards) else {
                entries.append(ClubEntry(club: club, carryYards: nil))
                continue
            }
            // Keep every club at least 3 yards shorter than the one before it, even for very short drivers.
            if let previous, carry > previous - 3 { carry = max(ClubEntry.carryRange.lowerBound, previous - 3) }
            previous = carry
            entries.append(ClubEntry(club: club, carryYards: carry, isEstimate: !(club == .driver && driverEntered)))
        }
        return entries
    }
}
