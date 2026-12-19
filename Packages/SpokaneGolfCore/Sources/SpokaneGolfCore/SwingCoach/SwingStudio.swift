import Foundation

/// Geometry of a single uninterrupted selection. Positive angles are clockwise in upright pixels.
/// A missing reading is different from a measured zero. No frame pixels are serialized.
public struct StudioScene: Codable, Sendable, Equatable {
    public let roll: Double?
    public let unstable: Bool
    public let samples: Int

    public init(votes: [Double]) {
        let valid = votes.filter { $0.isFinite && abs($0) <= 14 }.sorted()
        samples = valid.count
        let middle = valid.isEmpty ? 0 : valid[valid.count / 2]
        let agreeing = valid.filter { abs($0 - middle) <= 2 }
        unstable = samples >= 2 && ((valid.last ?? 0) - (valid.first ?? 0) > 4)
        roll = !unstable && agreeing.count >= 3 && agreeing.count * 4 >= samples * 3
            ? agreeing.reduce(0, +) / Double(agreeing.count) : nil
    }

    /// Search for long vertical edges on BOTH sides of the action. Sum signed contrast to
    /// reject texture. A single edge, body lean, feet or sloping ground cannot supply the roll.
    public static func vote(luma: [UInt8], width w: Int, height h: Int) -> Double? {
        guard (48...256).contains(w), (48...256).contains(h), luma.count == w * h else { return nil }
        func best(_ range: Range<Int>) -> Int? {
            var peaks = [Int]()
            for degree in -14...14 {
                let slope = tan(Double(degree) * .pi / 180)
                var peak = 0
                for x in range {
                    var sum = 0
                    for y in (h / 8)..<(h - h / 8) {
                        let u = x - Int((Double(y - h / 2) * slope).rounded())
                        guard u > 0, u + 1 < w else { continue }
                        let d = Int(luma[y*w + u+1]) - Int(luma[y*w + u-1])
                        sum += min(70, max(-70, d))
                    }
                    peak = max(peak, abs(sum))
                }
                peaks.append(peak)
            }
            guard let high = peaks.max(), high >= 19 * h, let index = peaks.firstIndex(of: high),
                  !peaks.indices.contains(where: { abs($0 - index) >= 4 && peaks[$0] * 5 >= high * 4 }) else { return nil }
            return index - 14
        }
        guard let left = best(2..<(w / 3)), let right = best((w - w / 3)..<(w - 2)),
              abs(left - right) <= 2 else { return nil }
        return Double(left + right) / 2
    }
}

public enum StudioPanel: String, CaseIterable, Sendable {
    case coach = "Coach", measurements = "Details", compare = "Compare"
}

/// Values are derived again from the original track on every view edit and on reopening a saved swing.
/// The existing four checkpoints index source timestamps. Impact is the low-hand event, never ball sensing.
public struct SwingStudy: Sendable {
    public let view: SwingCameraView?
    public let roll: Double?
    public let stable: Bool
    public let complete: Bool
    public let viewRatio: Double?
    public let trunkDegrees: Double?
    public let elbowDegrees: Double?
    public let backswing: Double?
    public let downswing: Double?
    public let handRise: Double?
    public let frames: Int
    private let aspect: Double
    private let torso: Double?
    public let projectedReference: Double?
    public let canCompare: Bool
    /// A playback timing ratio. Return is a hand landmark, not detected ball contact.
    public var rhythm: Double? {
        guard let backswing, let downswing, backswing > 0, downswing > 0 else { return nil }
        return backswing / downswing
    }
    public var viewLabel: String { view?.title ?? "Angled or uncertain" }

    /// Signed rotation in isotropic image coordinates. Never mutate the stored observations.
    public static func level(_ p: NormalizedPoint, aspect: Double, roll: Double) -> NormalizedPoint {
        let x = (p.x - 0.5) * aspect, y = p.y - 0.5
        let a = roll * .pi / 180
        return NormalizedPoint(x: x * cos(a) + y * sin(a), y: y * cos(a) - x * sin(a))
    }

    public init(_ capture: SwingCapture, report: SwingAnalysisReport, manual: SwingCameraView? = nil, leftHanded: Bool = false) {
        let k = report.keyframes, f = capture.frames
        aspect = capture.aspectRatio
        let correction = capture.studioScene?.roll.flatMap { $0.isFinite && abs($0) <= 14 ? $0 : nil }
        roll = correction
        frames = f.count
        func point(_ p: NormalizedPoint?) -> NormalizedPoint? {
            p.map { Self.level($0, aspect: capture.aspectRatio, roll: correction ?? 0) }
        }
        func frame(_ index: Int) -> SwingPoseFrame? { f.indices.contains(index) ? f[index] : nil }
        let addresses = (-2...2).compactMap { offset in
            let i = k.address + offset
            return i < k.top ? frame(i) : nil
        }
        let ratios = addresses.compactMap { item -> Double? in
            guard let l = point(item.leftShoulder), let r = point(item.rightShoulder),
                  let c = point(item.shoulderCenter), let h = point(item.hipCenter) else { return nil }
            let span = hypot(c.x - h.x, c.y - h.y)
            return span > 0.04 ? abs(l.x - r.x) / (0.8 * span) : nil
        }.sorted()
        let ratio = ratios.count >= 2 && (ratios.last ?? 0) - (ratios.first ?? 0) < 0.23 ? ratios[ratios.count/2] : nil
        viewRatio = ratio
        // Use an uncertainty band instead of forcing every oblique shot into one of two views.
        let inferred = ratio.flatMap { r -> SwingCameraView? in
            if r <= 0.38 { return .downTheLine }
            if r >= 0.8 && r <= 1.8 { return .faceOn }
            return nil
        }
        let selected = manual ?? inferred
        view = selected
        let start = frame(k.address), top = frame(k.top), low = frame(k.impact)
        let relevant = f.indices.filter { $0 >= k.address && $0 <= k.impact }
        let times = relevant.map { f[$0].timestamp }
        let steps = zip(times, times.dropFirst()).map { $1 - $0 }.sorted()
        let contiguous = !steps.isEmpty && (steps.first ?? 0) > 0 &&
            (steps.last ?? 1) <= min(0.24, 3.5 * steps[steps.count / 2])
        let enough = k.isStrictlyOrdered && frame(k.finish) != nil && k.impact - k.top >= 3 &&
            relevant.count >= 8 && contiguous && relevant.filter { f[$0].hands != nil }.count * 5 >= relevant.count * 4 &&
            start?.hands != nil && top?.hands != nil && low?.hands != nil
        complete = enough
        let drift: Bool = {
            guard let a = start, let b = low else { return true }
            let pairs = [(a.leftAnkle, b.leftAnkle), (a.rightAnkle, b.rightAnkle)]
            let shifts = pairs.compactMap { pair -> Double? in
                guard let p = point(pair.0), let q = point(pair.1) else { return nil }
                return hypot(p.x-q.x, p.y-q.y)
            }
            return (shifts.min() ?? 1) > 0.045
        }()
        let quiet = !drift && capture.studioScene?.unstable != true
        stable = quiet
        backswing = enough ? times[k.top - k.address] - times[0] : nil
        downswing = enough ? times[times.count-1] - times[k.top - k.address] : nil
        let c = point(start?.shoulderCenter), h = point(start?.hipCenter)
        if let c, let h { torso = hypot(c.x-h.x, c.y-h.y) } else { torso = nil }
        if enough, quiet, let c, let h, let a = point(start?.hands), let t = point(top?.hands),
           hypot(c.x-h.x, c.y-h.y) > 0.04 {
            handRise = (a.y-t.y) / hypot(c.x-h.x, c.y-h.y)
        } else { handRise = nil }

        // Plane-specific projections. A manual view label cannot manufacture calibration.
        let usable = quiet && enough && selected != nil && inferred == selected
        canCompare = usable
        func elbow(_ stretch: Double) -> Double? {
            guard let p = point(leftHanded ? top?.rightShoulder : top?.leftShoulder),
                  let q = point(leftHanded ? top?.rightElbow : top?.leftElbow),
                  let r = point(leftHanded ? top?.rightWrist : top?.leftWrist) else { return nil }
            let ax = (p.x-q.x)*stretch, ay = p.y-q.y
            let bx = (r.x-q.x)*stretch, by = r.y-q.y
            let size = hypot(ax,ay) * hypot(bx,by)
            guard size > 0.001 else { return nil }
            return acos(min(1, max(-1, (ax*bx + ay*by)/size))) * 180 / .pi
        }
        func trunk(_ stretch: Double) -> Double? {
            guard let c, let h, h.y - c.y > 0.04 else { return nil }
            return atan2(abs(c.x-h.x)*stretch, h.y-c.y) * 180 / .pi
        }
        elbowDegrees = usable && selected == .faceOn ? elbow(1) : nil
        trunkDegrees = usable && selected == .downTheLine ? trunk(1) : nil

        // Weak-perspective planar sensitivity check, for tests only. A real tilted torso or a
        // bent arm need not occupy this plane. Never feed this candidate into public readings.
        let scale = ratio.map { selected == .faceOn ? $0 : sqrt(max(0, 1 - $0*$0)) } ?? 0
        if usable && scale >= 0.94 && scale <= 1 {
            projectedReference = selected == .faceOn ? elbow(1/scale) : trunk(1/scale)
        } else { projectedReference = nil }
    }

    public var focus: (title: String, evidence: String, drill: String, phase: SwingKeyframePhase) {
        if !complete {
            return ("Check the transition", "A gap in the tracking makes the motion hard to measure.",
                    "Step through the clip. Select a tighter range around one swing and check that the hands stay visible.", .top)
        }
        if !canCompare {
            return ("Rehearse the change of direction", "The angle or movement of the camera makes sideways motion difficult to judge.",
                    "Play the top and return slowly. Make three easy swings with the same change of direction. Compare the timing of the two parts on video.", .top)
        }
        if let elbow = elbowDegrees, elbow < 145 {
            return ("Check your lead arm at the top", "The lead elbow appears bent in this view. A bend can be intentional.",
                    "Pause at the top of three easy rehearsals. Keep the grip comfortable. Compare the shape on your best contact with this frame.", .top)
        }
        if let rise = handRise, rise < 0.6 {
            return ("Keep a repeatable backswing", "The hands travel through a short vertical range on screen.",
                    "Pick a landing spot. Hit three shots with the same club and compare the height of your hands at the top on the closest two.", .top)
        }
        return ("Repeat the transition", "The hands are visible from setup through the top and back near the ball.",
                "Rehearse once in slow motion. Hit three shots with the same club. Compare your hand path at the top on the two best strikes.", .top)
    }

    /// Register the earlier trace in the current image, anchored at the hands. Scale both
    /// axes for framing, then use the address span to reduce small perspective differences
    /// in the horizontal trace. Never use this planar approximation for a fault or a 3D value.
    public func register(_ path: SwingComparisonPath, from other: Self) -> SwingComparisonPath? {
        guard allowsOverlay(with: other), let origin = path.backswing.first,
              let size = torso, let priorSize = other.torso, min(size, priorSize) > 0.04,
              let a = viewRatio, let b = other.viewRatio else { return nil }
        let zoom = size / priorSize
        let factor = view == .faceOn ? a / b : sqrt((1 - a*a) / (1 - b*b))
        guard (0.5...2).contains(zoom), (0.92...1.08).contains(factor) else { return nil }
        let tilt = (other.roll ?? 0) * .pi / 180, current = (roll ?? 0) * .pi / 180
        func map(_ p: NormalizedPoint) -> NormalizedPoint {
            let x = (p.x-origin.x) * other.aspect, y = p.y-origin.y
            let u = (x*cos(tilt) + y*sin(tilt)) * factor * zoom
            let v = (y*cos(tilt) - x*sin(tilt)) * zoom
            return NormalizedPoint(x: origin.x + (u*cos(current) - v*sin(current))/aspect,
                                   y: origin.y + u*sin(current) + v*cos(current))
        }
        return SwingComparisonPath(label: path.label, backswing: path.backswing.map(map),
            downswing: path.downswing.map(map), markers: path.markers.map { SwingPathMarker(phase: $0.phase, point: map($0.point)) },
            alignmentOffset: path.alignmentOffset)
    }

    public func allowsOverlay(with other: Self) -> Bool {
        guard canCompare, other.canCompare, other.view == view, let a = viewRatio, let b = other.viewRatio,
              abs(a-b) <= 0.10, (roll == nil) == (other.roll == nil) else { return false }
        return (a <= 0.38 && b <= 0.38 && view == .downTheLine) || (a >= 0.8 && b >= 0.8 && view == .faceOn)
    }
}
