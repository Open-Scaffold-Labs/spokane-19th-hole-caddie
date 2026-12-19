import Foundation

// Deterministic label placement for the satellite hole view. Labels are placed in screen points, in priority order,
// one at a time: each tries a fixed ring of leader-line offsets around its anchor (short first, then longer) and takes
// the first spot that overlaps no label already placed, no reserved area (the map's attribution corners, the expand
// button) and stays inside the map. Same input, same output, so the layout never jitters between renders.

public struct SurveyLabelLayout {
    public struct Rect: Equatable, Sendable {
        public var x: Double, y: Double, width: Double, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x; self.y = y; self.width = width; self.height = height
        }
        public var maxX: Double { x + width }
        public var maxY: Double { y + height }
        public var midX: Double { x + width / 2 }
        public var midY: Double { y + height / 2 }
        public func intersects(_ other: Rect, padding: Double = 0) -> Bool {
            x - padding < other.maxX && other.x - padding < maxX && y - padding < other.maxY && other.y - padding < maxY
        }
        public func contains(_ other: Rect) -> Bool {
            other.x >= x && other.y >= y && other.maxX <= maxX && other.maxY <= maxY
        }
    }

    /// One label: where it points (screen points, y down), its size, and its rank (lower places first).
    public struct Item: Equatable, Sendable {
        public let id: String
        public let anchorX: Double
        public let anchorY: Double
        public let width: Double
        public let height: Double
        public let priority: Int
        /// Labels that sit right on their point (yardage numbers) try the zero offset first.
        public let prefersCentered: Bool

        public init(id: String, anchorX: Double, anchorY: Double, width: Double, height: Double, priority: Int,
                    prefersCentered: Bool = false) {
            self.id = id; self.anchorX = anchorX; self.anchorY = anchorY
            self.width = width; self.height = height; self.priority = priority; self.prefersCentered = prefersCentered
        }
    }

    /// Where a label ended up: its rectangle, and whether it needs a leader line back to the anchor.
    public struct Placement: Equatable, Sendable {
        public let id: String
        public let rect: Rect
        public let anchorX: Double
        public let anchorY: Double
        public var hasLeader: Bool { abs(rect.midX - anchorX) > 1 || abs(rect.midY - anchorY) > 1 }
    }

    /// Leader directions, tried in this order: up, up-right, right, down-right, down, down-left, left, up-left.
    private static let directions: [(Double, Double)] = [
        (0, -1), (0.75, -0.75), (1, 0), (0.75, 0.75), (0, 1), (-0.75, 0.75), (-1, 0), (-0.75, -0.75),
    ]
    private static let leaderLengths: [Double] = [18, 30, 44, 60, 80]

    /// Places every item it can. A label with no free spot is dropped rather than drawn on top of another
    /// (the full-screen view shows it once the golfer zooms in). `gap` is the clear space kept between labels.
    public static func place(_ items: [Item], in bounds: Rect, avoiding reserved: [Rect] = [], gap: Double = 3) -> [Placement] {
        let ordered = items.enumerated().sorted { a, b in
            a.element.priority != b.element.priority ? a.element.priority < b.element.priority : a.offset < b.offset
        }.map(\.element)
        var taken: [Rect] = []
        var placed: [Placement] = []
        for item in ordered {
            var candidates: [(Double, Double)] = item.prefersCentered ? [(0, 0)] : []
            for length in leaderLengths {
                for (dx, dy) in directions { candidates.append((dx * length, dy * length)) }
            }
            if let placement = firstFreeSpot(item, candidates: candidates, bounds: bounds, reserved: reserved,
                                             taken: taken, gap: gap) {
                taken.append(placement.rect)
                placed.append(placement)
                continue
            }
            // Nothing fit near the anchor (for example the TEE, whose anchor sits behind the Play HUD hole
            // switcher and under the tee-shot callout): reach out to either side first, level with the anchor or a
            // little above it, then further up, before dropping the label.
            var far: [(Double, Double)] = []
            for length in farLeaderLengths {
                far.append((length, 0))
                far.append((-length, 0))
                far.append((0.85 * length, -0.5 * length))
                far.append((-0.85 * length, -0.5 * length))
                far.append((0, -length))
            }
            if let placement = firstFreeSpot(item, candidates: far, bounds: bounds, reserved: reserved,
                                             taken: taken, gap: gap) {
                taken.append(placement.rect)
                placed.append(placement)
            }
        }
        return placed
    }

    private static let farLeaderLengths: [Double] = [100, 125, 150, 180, 210]

    private static func firstFreeSpot(_ item: Item, candidates: [(Double, Double)], bounds: Rect, reserved: [Rect],
                                      taken: [Rect], gap: Double) -> Placement? {
            for (dx, dy) in candidates {
                let centerX = item.anchorX + dx
                let centerY = item.anchorY + dy
                // The leader meets the label's nearest edge, so push the box out by half its size in that direction.
                let pushX = dx == 0 ? 0 : (dx > 0 ? item.width / 2 : -item.width / 2)
                let pushY = dy == 0 ? 0 : (dy > 0 ? item.height / 2 : -item.height / 2)
                let rect = Rect(x: centerX + pushX - item.width / 2, y: centerY + pushY - item.height / 2,
                                width: item.width, height: item.height)
                guard bounds.contains(rect) else { continue }
                guard !taken.contains(where: { $0.intersects(rect, padding: gap) }) else { continue }
                guard !reserved.contains(where: { $0.intersects(rect) }) else { continue }
                return Placement(id: item.id, rect: rect, anchorX: item.anchorX, anchorY: item.anchorY)
            }
            return nil
    }

    /// Chip size for a short caps label at the caption size the map uses: a generous 7.2 pt a character plus
    /// padding, so a measured chip is never wider than the box it was placed in.
    public static func estimatedSize(of text: String) -> (width: Double, height: Double) {
        (Double(text.count) * 7.2 + 12, 18)
    }
}
