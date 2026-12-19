import Foundation

/// Builds a realistic 13 or 14 club bag from a handicap range and the golfer's two anchor clubs: the driver carry and
/// the 7 iron carry. The driver anchors the fairway woods, the 7 iron anchors the irons and wedges, and hybrids sit
/// between the two.
public enum DefaultBagBuilder {
    /// Each club's carry as a share of the driver carry. Real bags step about 10 to 15 yards per iron.
    private static let ratios: [Club: Double] = [
        .driver: 1.0, .wood3: 0.90, .wood5: 0.84, .wood7: 0.80,
        .hybrid3: 0.82, .hybrid4: 0.79, .hybrid5: 0.76, .hybrid6: 0.73,
        .iron3: 0.78, .iron4: 0.75, .iron5: 0.71, .iron6: 0.67, .iron7: 0.625, .iron8: 0.58, .iron9: 0.54,
        .pitchingWedge: 0.49, .gapWedge: 0.44, .sandWedge: 0.38, .lobWedge: 0.33,
    ]

    /// Each iron and wedge as a share of the 7 iron carry, about 7 to 8 percent per club.
    private static let ironRatios: [Club: Double] = [
        .iron3: 1.24, .iron4: 1.19, .iron5: 1.13, .iron6: 1.065, .iron7: 1.0, .iron8: 0.93, .iron9: 0.86,
        .pitchingWedge: 0.78, .gapWedge: 0.70, .sandWedge: 0.61, .lobWedge: 0.53,
    ]

    /// The usual 7 iron carry as a share of the driver carry.
    private static let sevenIronShare = 0.625

    public static let driverRange = 100...350
    public static let sevenIronRange = 60...220

    /// Every club at least this many yards shorter than the one before it.
    private static let minGap = 3

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// Carry for one club given the driver carry, rounded to the nearest yard.
    public static func suggestedCarry(for club: Club, driverYards: Int) -> Int? {
        guard !club.isPutter, let ratio = ratios[club] else { return nil }
        let driver = clamp(driverYards, to: driverRange)
        return Int((Double(driver) * ratio).rounded())
    }

    /// The 7 iron carry the driver carry alone suggests.
    public static func suggestedSevenIron(driverYards: Int) -> Int {
        suggestedCarry(for: .iron7, driverYards: driverYards) ?? clamp(driverYards, to: driverRange)
    }

    private enum Family { case wood, hybrid, iron }

    private static func family(of club: Club) -> Family? {
        switch club {
        case .driver, .wood3, .wood5, .wood7: return .wood
        case .hybrid3, .hybrid4, .hybrid5, .hybrid6: return .hybrid
        case .iron3, .iron4, .iron5, .iron6, .iron7, .iron8, .iron9,
             .pitchingWedge, .gapWedge, .sandWedge, .lobWedge: return .iron
        case .putter: return nil
        }
    }

    /// Carry for one club from both anchors, rounded to the nearest yard. With no 7 iron given, this matches
    /// `suggestedCarry(for:driverYards:)`.
    ///
    /// Woods scale off the driver. Irons and wedges scale off the 7 iron. A hybrid is the midpoint of its driver-scaled
    /// carry and the carry its usual share of the 7 iron gives.
    public static func suggestedCarry(for club: Club, driverYards: Int, sevenIronYards: Int?) -> Int? {
        guard let family = family(of: club), let ratio = ratios[club] else { return nil }
        let driver = clamp(driverYards, to: driverRange)
        guard let sevenIronYards else { return suggestedCarry(for: club, driverYards: driver) }
        let seven = Double(clamp(sevenIronYards, to: sevenIronRange))
        switch family {
        case .wood:
            return Int((Double(driver) * ratio).rounded())
        case .iron:
            return Int((seven * (ironRatios[club] ?? 1.0)).rounded())
        case .hybrid:
            let fromDriver = Double(driver) * ratio
            let fromSeven = seven * ratio / sevenIronShare
            return Int(((fromDriver + fromSeven) / 2).rounded())
        }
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
        bag(for: range, driverYards: driverYards, sevenIronYards: nil, driverEntered: driverEntered, sevenIronEntered: false)
    }

    /// Bag from both anchors. A nil `sevenIronYards` uses the 7 iron the driver suggests. The driver and the 7 iron are
    /// the golfer's own numbers when `driverEntered` / `sevenIronEntered` say so; every other club is an estimate.
    ///
    /// Carries always step down by at least 3 yards from the driver to the lob wedge, even for unusual anchor pairs. The
    /// driver's number is kept. A 7 iron longer than the clubs above it allows is brought down to fit, and the irons
    /// and wedges follow the 7 iron that fits.
    public static func bag(
        for range: HandicapRange, driverYards: Int, sevenIronYards: Int?,
        driverEntered: Bool = false, sevenIronEntered: Bool = false
    ) -> [ClubEntry] {
        let clubs = clubs(for: range)
        let driver = clamp(driverYards, to: driverRange)

        func rawCarries(seven: Int?) -> [Club: Int] {
            var result: [Club: Int] = [:]
            for club in clubs {
                if let carry = suggestedCarry(for: club, driverYards: driver, sevenIronYards: seven) { result[club] = carry }
            }
            result[.driver] = driver
            return result
        }

        /// Forward pass: each club at least `minGap` shorter than the one before it.
        func spaced(_ raw: [Club: Int]) -> [Club: Int] {
            var result = raw
            var previous: Int?
            for club in clubs {
                guard var carry = raw[club] else { continue }
                if let previous, carry > previous - minGap { carry = max(ClubEntry.carryRange.lowerBound, previous - minGap) }
                result[club] = carry
                previous = carry
            }
            return result
        }

        var seven = sevenIronYards.map { clamp($0, to: sevenIronRange) }
        if let wanted = seven, clubs.contains(.iron7) {
            // Lower the 7 iron anchor until the spacing pass no longer has to move it.
            var candidate = wanted
            while candidate > sevenIronRange.lowerBound, spaced(rawCarries(seven: candidate))[.iron7] != candidate {
                candidate -= 1
            }
            seven = candidate
        }

        let carries = spaced(rawCarries(seven: seven))
        return clubs.map { club in
            guard let carry = carries[club] else { return ClubEntry(club: club, carryYards: nil) }
            let entered = (club == .driver && driverEntered) || (club == .iron7 && sevenIronEntered)
            return ClubEntry(club: club, carryYards: carry, isEstimate: !entered)
        }
    }
}
