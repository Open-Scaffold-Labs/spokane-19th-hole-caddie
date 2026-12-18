import Foundation

/// One cubic Bezier segment in normalized image coordinates (0...1, origin top-left, y down).
public struct SwingCubicSegment: Equatable, Sendable {
    public let start: NormalizedPoint
    public let control1: NormalizedPoint
    public let control2: NormalizedPoint
    public let end: NormalizedPoint

    public init(start: NormalizedPoint, control1: NormalizedPoint, control2: NormalizedPoint, end: NormalizedPoint) {
        self.start = start
        self.control1 = control1
        self.control2 = control2
        self.end = end
    }

    /// Evaluates the cubic Bezier curve at parameter t in 0...1.
    public func point(at t: Double) -> NormalizedPoint {
        let u = 1.0 - t
        let u2 = u * u
        let u3 = u2 * u
        let t2 = t * t
        let t3 = t2 * t
        let x = u3 * start.x + 3 * u2 * t * control1.x + 3 * u * t2 * control2.x + t3 * end.x
        let y = u3 * start.y + 3 * u2 * t * control1.y + 3 * u * t2 * control2.y + t3 * end.y
        return NormalizedPoint(x: x, y: y)
    }
}

/// One key-position marker on the hand path curve.
public struct SwingPathMarker: Equatable, Sendable {
    public let phase: SwingKeyframePhase
    public let point: NormalizedPoint

    public init(phase: SwingKeyframePhase, point: NormalizedPoint) {
        self.phase = phase
        self.point = point
    }
}

/// The hand path split at the top of the backswing into backswing (Address -> Top) and downswing (Top -> Finish),
/// plus the four key positions along the curve.
public struct SwingSplitHandPath: Equatable, Sendable {
    public let backswing: [NormalizedPoint]
    public let downswing: [NormalizedPoint]
    public let markers: [SwingPathMarker]

    public init(backswing: [NormalizedPoint], downswing: [NormalizedPoint], markers: [SwingPathMarker]) {
        self.backswing = backswing
        self.downswing = downswing
        self.markers = markers
    }
}

/// Down-the-line swing plane line built from detected address joints only. Because body pose tracking does not detect
/// the golf ball, the lower end is the hands at address and the line passes through the shoulder center at address.
public struct SwingPlaneLine: Codable, Equatable, Sendable {
    public let start: NormalizedPoint
    public let through: NormalizedPoint
    public let end: NormalizedPoint
    public let label: String

    public init(start: NormalizedPoint, through: NormalizedPoint, end: NormalizedPoint, label: String) {
        self.start = start
        self.through = through
        self.end = end
        self.label = label
    }
}

/// A normalized axis-aligned rectangle (0...1 on both axes).
public struct SwingNormalizedRect: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public func intersects(_ other: SwingNormalizedRect, padding: Double = 0) -> Bool {
        minX - padding < other.maxX && maxX + padding > other.minX &&
        minY - padding < other.maxY && maxY + padding > other.minY
    }

    public func overlapArea(with other: SwingNormalizedRect, padding: Double = 0) -> Double {
        let ox = max(0, min(maxX + padding, other.maxX) - max(minX - padding, other.minX))
        let oy = max(0, min(maxY + padding, other.maxY) - max(minY - padding, other.minY))
        return ox * oy
    }

    public func contains(_ p: NormalizedPoint, padding: Double = 0) -> Bool {
        p.x >= minX - padding && p.x <= maxX + padding && p.y >= minY - padding && p.y <= maxY + padding
    }
}

/// A key-position label placed inside the canvas frame without overlapping sibling labels.
public struct SwingPlacedLabel: Equatable, Sendable {
    public let phase: SwingKeyframePhase
    public let text: String
    public let anchor: NormalizedPoint
    public let rect: SwingNormalizedRect

    public init(phase: SwingKeyframePhase, text: String, anchor: NormalizedPoint, rect: SwingNormalizedRect) {
        self.phase = phase
        self.text = text
        self.anchor = anchor
        self.rect = rect
    }
}

/// An earlier saved swing's hand path aligned to the current swing at Address for side-by-side comparison.
public struct SwingComparisonPath: Equatable, Sendable {
    public let label: String
    public let backswing: [NormalizedPoint]
    public let downswing: [NormalizedPoint]
    public let markers: [SwingPathMarker]
    public let alignmentOffset: NormalizedPoint

    public init(label: String, backswing: [NormalizedPoint], downswing: [NormalizedPoint],
                markers: [SwingPathMarker], alignmentOffset: NormalizedPoint) {
        self.label = label
        self.backswing = backswing
        self.downswing = downswing
        self.markers = markers
        self.alignmentOffset = alignmentOffset
    }
}

/// Pure geometry helpers for Swing Coach overlays: backswing/downswing splitting, bounded Catmull-Rom smoothing,
/// key-position label layout, down-the-line swing plane, synchronized playback interpolation, and comparison alignment.
public enum SwingOverlayMath {
    public static let handsShouldersPlaneLabel = "HANDS-SHOULDERS PLANE"

    // MARK: 1. Backswing / downswing split

    /// Splits the tracked hand path (Address...Finish) at Top of backswing and extracts the four key-position markers.
    public static func splitHandPath(handPath: [NormalizedPoint], keyframes: SwingKeyframes) -> SwingSplitHandPath {
        guard !handPath.isEmpty else {
            return SwingSplitHandPath(backswing: [], downswing: [], markers: [])
        }
        let last = handPath.count - 1
        let topIdx = min(max(0, keyframes.top - keyframes.address), last)
        let impactIdx = min(max(topIdx, keyframes.impact - keyframes.address), last)

        let backswing = Array(handPath[0...topIdx])
        let downswing = Array(handPath[topIdx...last])
        let markers: [SwingPathMarker] = [
            SwingPathMarker(phase: .address, point: handPath[0]),
            SwingPathMarker(phase: .top, point: handPath[topIdx]),
            SwingPathMarker(phase: .impact, point: handPath[impactIdx]),
            SwingPathMarker(phase: .finish, point: handPath[last]),
        ]
        return SwingSplitHandPath(backswing: backswing, downswing: downswing, markers: markers)
    }

    // MARK: 2. Bounded smooth curve

    /// Builds smooth cubic Bezier segments passing through every tracked point using centripetal Catmull-Rom tangents
    /// clamped to the local chord envelope so the curve never invents loops or un-tracked excursions.
    public static func smoothCurve(through points: [NormalizedPoint]) -> [SwingCubicSegment] {
        var clean: [NormalizedPoint] = []
        clean.reserveCapacity(points.count)
        for p in points where p.isFinite {
            if let last = clean.last, distance(last, p) < 1e-6 { continue }
            clean.append(p)
        }
        guard clean.count >= 2 else { return [] }
        if clean.count == 2 {
            let a = clean[0], b = clean[1]
            return [SwingCubicSegment(
                start: a,
                control1: lerp(a, b, 1.0 / 3.0),
                control2: lerp(a, b, 2.0 / 3.0),
                end: b
            )]
        }

        let n = clean.count
        var segments: [SwingCubicSegment] = []
        segments.reserveCapacity(n - 1)

        for i in 0..<(n - 1) {
            let p1 = clean[i]
            let p2 = clean[i + 1]
            let p0 = i > 0 ? clean[i - 1] : p1
            let p3 = i + 2 < n ? clean[i + 2] : p2

            let d1 = distance(p1, p2)
            guard d1 > 1e-6 else { continue }

            let t1: NormalizedPoint
            if i == 0 {
                t1 = NormalizedPoint(x: p2.x - p1.x, y: p2.y - p1.y)
            } else {
                t1 = centripetalTangent(prev: p0, curr: p1, next: p2)
            }

            let t2: NormalizedPoint
            if i + 2 >= n {
                t2 = NormalizedPoint(x: p2.x - p1.x, y: p2.y - p1.y)
            } else {
                t2 = centripetalTangent(prev: p1, curr: p2, next: p3)
            }

            let rawC1 = NormalizedPoint(x: p1.x + t1.x / 3.0, y: p1.y + t1.y / 3.0)
            let rawC2 = NormalizedPoint(x: p2.x - t2.x / 3.0, y: p2.y - t2.y / 3.0)

            // Clamp control points so the Bezier convex hull stays close to the tracked segment and never overshoots.
            let minX = min(p1.x, p2.x) - 0.12 * d1
            let maxX = max(p1.x, p2.x) + 0.12 * d1
            let minY = min(p1.y, p2.y) - 0.12 * d1
            let maxY = max(p1.y, p2.y) + 0.12 * d1
            let maxHandle = 0.45 * d1

            let c1 = clampHandle(rawC1, origin: p1, maxRadius: maxHandle, minX: minX, maxX: maxX, minY: minY, maxY: maxY)
            let c2 = clampHandle(rawC2, origin: p2, maxRadius: maxHandle, minX: minX, maxX: maxX, minY: minY, maxY: maxY)

            segments.append(SwingCubicSegment(start: p1, control1: c1, control2: c2, end: p2))
        }
        return segments
    }

    private static func centripetalTangent(prev: NormalizedPoint, curr: NormalizedPoint, next: NormalizedPoint) -> NormalizedPoint {
        let dt0 = max(1e-4, distance(prev, curr).squareRoot())
        let dt1 = max(1e-4, distance(curr, next).squareRoot())
        let w0 = (curr.x - prev.x) / dt0
        let w1 = (next.x - curr.x) / dt1
        let w2 = (next.x - prev.x) / (dt0 + dt1)
        let tx = (w0 - w2 + w1) * dt1
        let wy0 = (curr.y - prev.y) / dt0
        let wy1 = (next.y - curr.y) / dt1
        let wy2 = (next.y - prev.y) / (dt0 + dt1)
        let ty = (wy0 - wy2 + wy1) * dt1
        return NormalizedPoint(x: tx, y: ty)
    }

    private static func clampHandle(
        _ handle: NormalizedPoint, origin: NormalizedPoint, maxRadius: Double,
        minX: Double, maxX: Double, minY: Double, maxY: Double
    ) -> NormalizedPoint {
        var hx = min(maxX, max(minX, handle.x))
        var hy = min(maxY, max(minY, handle.y))
        let dx = hx - origin.x
        let dy = hy - origin.y
        let len = hypot(dx, dy)
        if len > maxRadius, len > 1e-9 {
            let scale = maxRadius / len
            hx = origin.x + dx * scale
            hy = origin.y + dy * scale
        }
        return NormalizedPoint(x: hx, y: hy)
    }

    // MARK: 3. Down-the-line swing plane

    /// Builds a swing plane line for Down-the-line views when hands and shoulders are detected at Address.
    /// Returns nil for Face-on or unknown views, or when either position is missing.
    public static func swingPlane(cameraView: SwingCameraView?, addressFrame: SwingPoseFrame?) -> SwingPlaneLine? {
        guard cameraView == .downTheLine,
              let hands = addressFrame?.hands,
              let shoulders = addressFrame?.shoulderCenter else { return nil }
        let dx = shoulders.x - hands.x
        let dy = shoulders.y - hands.y
        let length = hypot(dx, dy)
        guard length >= 0.02 else { return nil }

        // Extend upward along the exact ray from hands through shoulders, clipping cleanly to the frame margin.
        let margin = 0.04
        let desiredFactor = 1.75
        var maxFactor = desiredFactor
        if dx > 1e-6 { maxFactor = min(maxFactor, ((1.0 - margin) - hands.x) / dx) }
        else if dx < -1e-6 { maxFactor = min(maxFactor, (margin - hands.x) / dx) }
        if dy > 1e-6 { maxFactor = min(maxFactor, ((1.0 - margin) - hands.y) / dy) }
        else if dy < -1e-6 { maxFactor = min(maxFactor, (margin - hands.y) / dy) }
        maxFactor = max(1.0, maxFactor)

        let end = NormalizedPoint(
            x: min(1.0 - margin, max(margin, hands.x + dx * maxFactor)),
            y: min(1.0 - margin, max(margin, hands.y + dy * maxFactor))
        )
        return SwingPlaneLine(start: hands, through: shoulders, end: end, label: handsShouldersPlaneLabel)
    }

    // MARK: 4. Key-position marker label layout

    /// Places small labels for Address, Top, Impact and Finish inside the frame and clear of each other.
    public static func layoutMarkerLabels(
        markers: [SwingPathMarker],
        labelSizes: [SwingKeyframePhase: NormalizedPoint],
        margin: Double = 0.02
    ) -> [SwingPlacedLabel] {
        var placed: [SwingPlacedLabel] = []
        let gap = 0.012
        let pad = 0.008

        for marker in markers {
            let size = labelSizes[marker.phase] ?? NormalizedPoint(x: 0.16, y: 0.05)
            let w = min(size.x, max(0.04, 1.0 - 2 * margin))
            let h = min(size.y, max(0.02, 1.0 - 2 * margin))
            let p = marker.point

            let candidates: [(Double, Double)] = [
                (p.x + gap, p.y - h - gap),             // top-right
                (p.x - w - gap, p.y - h - gap),         // top-left
                (p.x + gap, p.y + gap),                 // bottom-right
                (p.x - w - gap, p.y + gap),             // bottom-left
                (p.x - w / 2, p.y - h - gap * 1.4),     // above
                (p.x - w / 2, p.y + gap * 1.4),         // below
                (p.x + gap * 1.6, p.y - h / 2),         // right
                (p.x - w - gap * 1.6, p.y - h / 2),     // left
                (p.x + gap * 2.2, p.y - h * 1.8),       // far top-right
                (p.x - w - gap * 2.2, p.y - h * 1.8),   // far top-left
                (p.x + gap * 2.2, p.y + h * 0.9),       // far bottom-right
                (p.x - w - gap * 2.2, p.y + h * 0.9),   // far bottom-left
            ]

            var bestRect = clampedRect(x: p.x + gap, y: p.y - h - gap, w: w, h: h, margin: margin)
            var bestScore = Double.infinity

            for (cx, cy) in candidates {
                let rect = clampedRect(x: cx, y: cy, w: w, h: h, margin: margin)
                var score = 0.0
                for other in placed {
                    score += rect.overlapArea(with: other.rect, padding: pad) * 1000.0
                }
                for m in markers where m.phase != marker.phase {
                    if rect.contains(m.point, padding: 0.012) { score += 5.0 }
                }
                if rect.contains(p, padding: 0.004) { score += 2.0 }
                let center = NormalizedPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
                score += distance(center, p) * 0.5
                if score < bestScore {
                    bestScore = score
                    bestRect = rect
                }
            }

            placed.append(SwingPlacedLabel(phase: marker.phase, text: marker.phase.title, anchor: p, rect: bestRect))
        }

        // Resolve any residual overlap by nudging boxes apart while keeping them inside [margin, 1 - margin].
        for _ in 0..<12 {
            var moved = false
            for i in 0..<placed.count {
                for j in (i + 1)..<placed.count {
                    let a = placed[i].rect
                    let b = placed[j].rect
                    guard a.intersects(b, padding: pad) else { continue }
                    let overlapY = min(a.maxY + pad, b.maxY) - max(a.minY - pad, b.minY)
                    let overlapX = min(a.maxX + pad, b.maxX) - max(a.minX - pad, b.minX)
                    var ra = a
                    var rb = b
                    if overlapY <= overlapX {
                        let shift = (overlapY / 2.0) + 0.003
                        if a.minY <= b.minY {
                            ra = clampedRect(x: a.x, y: a.y - shift, w: a.width, h: a.height, margin: margin)
                            rb = clampedRect(x: b.x, y: b.y + shift, w: b.width, h: b.height, margin: margin)
                        } else {
                            ra = clampedRect(x: a.x, y: a.y + shift, w: a.width, h: a.height, margin: margin)
                            rb = clampedRect(x: b.x, y: b.y - shift, w: b.width, h: b.height, margin: margin)
                        }
                    } else {
                        let shift = (overlapX / 2.0) + 0.003
                        if a.minX <= b.minX {
                            ra = clampedRect(x: a.x - shift, y: a.y, w: a.width, h: a.height, margin: margin)
                            rb = clampedRect(x: b.x + shift, y: b.y, w: b.width, h: b.height, margin: margin)
                        } else {
                            ra = clampedRect(x: a.x + shift, y: a.y, w: a.width, h: a.height, margin: margin)
                            rb = clampedRect(x: b.x - shift, y: b.y, w: b.width, h: b.height, margin: margin)
                        }
                    }
                    placed[i] = SwingPlacedLabel(phase: placed[i].phase, text: placed[i].text, anchor: placed[i].anchor, rect: ra)
                    placed[j] = SwingPlacedLabel(phase: placed[j].phase, text: placed[j].text, anchor: placed[j].anchor, rect: rb)
                    moved = true
                }
            }
            if !moved { break }
        }

        return placed
    }

    private static func clampedRect(x: Double, y: Double, w: Double, h: Double, margin: Double) -> SwingNormalizedRect {
        let cx = min(max(margin, x), max(margin, 1.0 - margin - w))
        let cy = min(max(margin, y), max(margin, 1.0 - margin - h))
        return SwingNormalizedRect(x: cx, y: cy, width: w, height: h)
    }

    // MARK: 5. Synchronized playback interpolation

    /// Interpolates the body pose at an arbitrary playback timestamp so video overlays glide smoothly.
    public static func poseFrame(in capture: SwingCapture, at timestamp: Double) -> SwingPoseFrame? {
        let frames = capture.frames
        guard !frames.isEmpty else { return nil }
        if timestamp <= frames[0].timestamp { return frames[0] }
        if timestamp >= frames[frames.count - 1].timestamp { return frames[frames.count - 1] }

        // Binary search for the surrounding pair.
        var lo = 0
        var hi = frames.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if frames[mid].timestamp <= timestamp { lo = mid } else { hi = mid }
        }
        let a = frames[lo]
        let b = frames[hi]
        let span = b.timestamp - a.timestamp
        guard span > 1e-6 else { return a }
        let t = min(1.0, max(0.0, (timestamp - a.timestamp) / span))

        var joints: [SwingJoint: NormalizedPoint] = [:]
        for joint in SwingJoint.allCases {
            switch (a[joint], b[joint]) {
            case let (pa?, pb?):
                joints[joint] = lerp(pa, pb, t)
            case let (pa?, nil):
                if t < 0.5 { joints[joint] = pa }
            case let (nil, pb?):
                if t >= 0.5 { joints[joint] = pb }
            case (nil, nil):
                break
            }
        }
        return SwingPoseFrame(timestamp: timestamp, joints: joints)
    }

    /// Returns the portion of the split hand path drawn up to the given playback timestamp.
    public static func handPath(
        handPath: [NormalizedPoint],
        keyframes: SwingKeyframes,
        frames: [SwingPoseFrame],
        upTo timestamp: Double
    ) -> SwingSplitHandPath {
        let full = splitHandPath(handPath: handPath, keyframes: keyframes)
        guard !handPath.isEmpty,
              frames.indices.contains(keyframes.address),
              frames.indices.contains(keyframes.finish) else {
            return full
        }

        let addressTime = frames[keyframes.address].timestamp
        let finishTime = frames[keyframes.finish].timestamp
        if timestamp < addressTime {
            return SwingSplitHandPath(backswing: [], downswing: [], markers: [])
        }
        if timestamp >= finishTime {
            return full
        }

        // Find fractional offset within keyframes.address ... keyframes.finish.
        let count = min(handPath.count, keyframes.finish - keyframes.address + 1)
        var relIndex = 0
        var frac = 0.0
        for offset in 0..<(count - 1) {
            let t0 = frames[keyframes.address + offset].timestamp
            let t1 = frames[keyframes.address + offset + 1].timestamp
            if timestamp <= t1 {
                relIndex = offset
                let span = t1 - t0
                frac = span > 1e-6 ? min(1.0, max(0.0, (timestamp - t0) / span)) : 0.0
                break
            }
            relIndex = offset + 1
            frac = 0.0
        }

        let currentPoint: NormalizedPoint
        if relIndex + 1 < count, frac > 1e-6 {
            currentPoint = lerp(handPath[relIndex], handPath[relIndex + 1], frac)
        } else {
            currentPoint = handPath[min(relIndex, count - 1)]
        }

        let topIdx = min(max(0, keyframes.top - keyframes.address), count - 1)
        let backswing: [NormalizedPoint]
        let downswing: [NormalizedPoint]

        if relIndex < topIdx {
            var pts = Array(handPath[0...relIndex])
            if frac > 1e-6 { pts.append(currentPoint) }
            backswing = pts
            downswing = []
        } else {
            backswing = Array(handPath[0...topIdx])
            var pts = Array(handPath[topIdx...min(relIndex, count - 1)])
            if frac > 1e-6, relIndex < count - 1 { pts.append(currentPoint) }
            downswing = pts
        }

        let visibleMarkers = full.markers.filter { marker in
            let idx = keyframes.index(for: marker.phase)
            return frames.indices.contains(idx) && frames[idx].timestamp <= timestamp + 1e-6
        }
        return SwingSplitHandPath(backswing: backswing, downswing: downswing, markers: visibleMarkers)
    }

    // MARK: 6. Earlier swing comparison alignment

    /// Aligns an earlier swing's split hand path to the current swing at Address, preserving its exact shape.
    public static func alignedComparison(
        current: SwingSplitHandPath,
        reference: SwingSplitHandPath,
        label: String
    ) -> SwingComparisonPath? {
        guard let currentAddress = current.backswing.first,
              let refAddress = reference.backswing.first,
              reference.backswing.count + reference.downswing.count >= 2 else { return nil }
        let offset = NormalizedPoint(x: currentAddress.x - refAddress.x, y: currentAddress.y - refAddress.y)
        let translate: (NormalizedPoint) -> NormalizedPoint = { p in
            NormalizedPoint(x: p.x + offset.x, y: p.y + offset.y)
        }
        return SwingComparisonPath(
            label: label,
            backswing: reference.backswing.map(translate),
            downswing: reference.downswing.map(translate),
            markers: reference.markers.map { SwingPathMarker(phase: $0.phase, point: translate($0.point)) },
            alignmentOffset: offset
        )
    }

    // MARK: Helpers

    private static func distance(_ a: NormalizedPoint, _ b: NormalizedPoint) -> Double {
        hypot(b.x - a.x, b.y - a.y)
    }

    private static func lerp(_ a: NormalizedPoint, _ b: NormalizedPoint, _ t: Double) -> NormalizedPoint {
        NormalizedPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
    }
}
