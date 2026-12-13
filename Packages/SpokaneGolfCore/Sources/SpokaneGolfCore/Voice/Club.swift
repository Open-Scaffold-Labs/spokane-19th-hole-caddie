import Foundation

/// Closed set of clubs a golfer can name. Fairway woods and hybrids carry their number.
public enum Club: String, CaseIterable, Codable, Sendable, Identifiable {
    case driver, wood3, wood5, wood7
    case hybrid3, hybrid4, hybrid5, hybrid6
    case iron3, iron4, iron5, iron6, iron7, iron8, iron9
    case pitchingWedge, gapWedge, sandWedge, lobWedge
    case putter

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .driver: return "Driver"
        case .wood3: return "3 wood"
        case .wood5: return "5 wood"
        case .wood7: return "7 wood"
        case .hybrid3: return "3 hybrid"
        case .hybrid4: return "4 hybrid"
        case .hybrid5: return "5 hybrid"
        case .hybrid6: return "6 hybrid"
        case .iron3: return "3 iron"
        case .iron4: return "4 iron"
        case .iron5: return "5 iron"
        case .iron6: return "6 iron"
        case .iron7: return "7 iron"
        case .iron8: return "8 iron"
        case .iron9: return "9 iron"
        case .pitchingWedge: return "Pitching wedge"
        case .gapWedge: return "Gap wedge"
        case .sandWedge: return "Sand wedge"
        case .lobWedge: return "Lob wedge"
        case .putter: return "Putter"
        }
    }

    /// Short chip label: "7i", "PW", "3W".
    public var shortName: String {
        switch self {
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

    /// Bag order, longest club first. Used for sorting and for the default bag.
    public var bagOrder: Int { Club.allCases.firstIndex(of: self) ?? 0 }

    public var isPutter: Bool { self == .putter }

    public var isWedge: Bool {
        switch self {
        case .pitchingWedge, .gapWedge, .sandWedge, .lobWedge: return true
        default: return false
        }
    }

    /// Clubs that normally start a hole or a long second shot. A bare number after one of these is a shot length.
    public var isDistanceClub: Bool {
        switch self {
        case .driver, .wood3, .wood5, .wood7: return true
        default: return false
        }
    }

    /// Longest and shortest shot, in yards, a golfer could plausibly mean with this club. Outside this range a
    /// transcript is probably misheard ("seven iron two sixty"), so the parser lowers its confidence.
    public var plausibleYards: ClosedRange<Int> {
        switch self {
        case .driver: return 120...400
        case .wood3, .wood5, .wood7: return 100...330
        case .hybrid3, .hybrid4, .hybrid5, .hybrid6: return 80...270
        case .iron3, .iron4: return 70...250
        case .iron5, .iron6, .iron7: return 60...230
        case .iron8, .iron9: return 40...200
        case .pitchingWedge, .gapWedge: return 10...180
        case .sandWedge, .lobWedge: return 5...150
        case .putter: return 0...0
        }
    }
}

public enum MissDirection: String, CaseIterable, Codable, Sendable {
    case short, long, left, right
    case shortLeft, shortRight, longLeft, longRight
    case pinHighLeft, pinHighRight

    public var displayName: String {
        switch self {
        case .short: return "short"
        case .long: return "long"
        case .left: return "left"
        case .right: return "right"
        case .shortLeft: return "short left"
        case .shortRight: return "short right"
        case .longLeft: return "long left"
        case .longRight: return "long right"
        case .pinHighLeft: return "pin high left"
        case .pinHighRight: return "pin high right"
        }
    }

    /// Combines a depth word (short, long, pin high) with a side word.
    static func combine(depth: Depth?, side: Side?) -> MissDirection? {
        switch (depth, side) {
        case (nil, nil): return nil
        case (.short?, nil): return .short
        case (.long?, nil): return .long
        case (.pinHigh?, nil): return nil
        case (nil, .left?): return .left
        case (nil, .right?): return .right
        case (.short?, .left?): return .shortLeft
        case (.short?, .right?): return .shortRight
        case (.long?, .left?): return .longLeft
        case (.long?, .right?): return .longRight
        case (.pinHigh?, .left?): return .pinHighLeft
        case (.pinHigh?, .right?): return .pinHighRight
        }
    }

    enum Depth { case short, long, pinHigh }
    enum Side { case left, right }
}

public enum LieType: String, CaseIterable, Codable, Sendable {
    case tee, fairway, firstCut, rough, bunker, trees, hazard, outOfBounds, fringe, green

    public var displayName: String {
        switch self {
        case .tee: return "tee"
        case .fairway: return "fairway"
        case .firstCut: return "first cut"
        case .rough: return "rough"
        case .bunker: return "bunker"
        case .trees: return "trees"
        case .hazard: return "hazard"
        case .outOfBounds: return "out of bounds"
        case .fringe: return "fringe"
        case .green: return "green"
        }
    }
}
