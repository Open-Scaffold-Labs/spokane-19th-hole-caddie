import Foundation

/// Finds Address, Top, Impact and Finish from the hand track. Deterministic: the same frames always give the same
/// indices.
///
/// Method (image y grows downward, so "higher hands" means smaller y):
/// 1. Hands are the wrist midpoint (or the single tracked wrist). Frames with no wrist are filled by linear
///    interpolation between tracked neighbors. Address, top and finish use a 3-frame moving average of that track;
///    impact uses the unsmoothed track.
/// 2. The movement threshold is 6% of the in-plane torso length at the start of the clip (or 0.013 of frame height
///    when the torso is not tracked), so it scales with how big the golfer is in the frame.
/// 3. Address is the last frame before the hands first move more than the threshold from where they started, walked
///    back to the last frame still within a quarter of that threshold (so a slow takeaway counts as backswing).
/// 4. Top is the highest hand point reached before the hands drop back at least 60% of the way to address height.
/// 5. Impact is the downswing frame where the hands come closest to their address position, searched until the
///    hands climb back above halfway on the follow-through.
/// 6. Finish is the first frame after impact where the hands reach their highest follow-through point.
public enum SwingKeyframeDetector {
    public static let minimumFrames = 8
    static let movementFractionOfTorso = 0.06
    static let fallbackMovementThreshold = 0.013
    /// Hands within this share of the movement threshold of their start are still at address.
    static let stillFraction = 0.25

    public static func detect(_ frames: [SwingPoseFrame], aspectRatio: Double = 1) throws -> SwingKeyframes {
        let track = try handTrack(frames, aspectRatio: aspectRatio)
        return try detect(track: track, frames: frames, aspectRatio: aspectRatio)
    }

    /// Interpolated (unsmoothed) hand positions in height units (x multiplied by the aspect ratio), one per frame.
    static func handTrack(_ frames: [SwingPoseFrame], aspectRatio: Double) throws -> [NormalizedPoint] {
        guard frames.count >= minimumFrames else { throw SwingAnalysisError.notEnoughFrames(frames.count) }
        let raw: [NormalizedPoint?] = frames.map { frame in
            frame.hands.map { NormalizedPoint(x: $0.x * aspectRatio, y: $0.y) }
        }
        let trackedCount = raw.compactMap { $0 }.count
        guard trackedCount >= minimumFrames else { throw SwingAnalysisError.handsNotTracked }
        return interpolate(raw)
    }

    /// `rawTrack` is the interpolated, unsmoothed hand track. Smoothing steadies the address and top searches; impact
    /// is picked on the raw track because the hands move fastest there and a moving average drags it a frame late.
    static func detect(track rawTrack: [NormalizedPoint], frames: [SwingPoseFrame], aspectRatio: Double) throws -> SwingKeyframes {
        let track = smooth(rawTrack)
        let n = track.count
        let threshold = movementThreshold(frames, aspectRatio: aspectRatio)
        let start = track[0]

        guard let takeaway = track.indices.first(where: { distance(track[$0], start) > threshold }) else {
            throw SwingAnalysisError.keyframesNotFound
        }
        // Walk back from the takeaway to the last frame that was still within a quarter of the threshold of the start,
        // so slow first inches of the takeaway count as backswing time.
        var address = max(0, takeaway - 1)
        while address > 0, distance(track[address], start) > threshold * stillFraction { address -= 1 }
        let addressHands = track[address]

        // Top: running highest point, confirmed once the hands fall back 60% of the way to address height.
        var candidate = takeaway
        var top: Int?
        for i in takeaway..<n {
            if track[i].y < track[candidate].y { candidate = i }
            let rise = addressHands.y - track[candidate].y
            if rise > threshold, track[i].y >= track[candidate].y + 0.6 * rise {
                top = candidate
                break
            }
        }
        guard let top, top > address else { throw SwingAnalysisError.keyframesNotFound }
        let topY = track[top].y
        let rise = addressHands.y - topY

        // Impact: closest return to the address hand position on the way down.
        var reachedLow = false
        var searchEnd = n
        for k in (top + 1)..<n {
            if track[k].y >= topY + 0.6 * rise { reachedLow = true }
            if reachedLow, track[k].y < addressHands.y - 0.5 * rise {
                searchEnd = k
                break
            }
        }
        guard reachedLow, top + 1 < searchEnd else { throw SwingAnalysisError.keyframesNotFound }
        let rawAddressHands = rawTrack[address]
        var impact = top + 1
        for k in (top + 1)..<searchEnd where distance(rawTrack[k], rawAddressHands) < distance(rawTrack[impact], rawAddressHands) {
            impact = k
        }
        guard impact + 1 < n else { throw SwingAnalysisError.keyframesNotFound }

        // Finish: first frame at the highest follow-through point.
        let after = (impact + 1)..<n
        guard let highestY = after.map({ track[$0].y }).min() else { throw SwingAnalysisError.keyframesNotFound }
        let tolerance = threshold * 0.15
        guard let finish = after.first(where: { track[$0].y <= highestY + tolerance }) else {
            throw SwingAnalysisError.keyframesNotFound
        }
        // The hands must actually come back up after impact.
        guard addressHands.y - highestY > threshold else { throw SwingAnalysisError.keyframesNotFound }

        let keyframes = SwingKeyframes(address: address, top: top, impact: impact, finish: finish)
        guard keyframes.isStrictlyOrdered else { throw SwingAnalysisError.keyframesNotFound }
        return keyframes
    }

    static func movementThreshold(_ frames: [SwingPoseFrame], aspectRatio: Double) -> Double {
        for frame in frames.prefix(5) {
            if let torso = torsoLength(frame, aspectRatio: aspectRatio), torso > 0 {
                return torso * movementFractionOfTorso
            }
        }
        return fallbackMovementThreshold
    }

    static func torsoLength(_ frame: SwingPoseFrame, aspectRatio: Double) -> Double? {
        guard let s = frame.shoulderCenter, let h = frame.hipCenter else { return nil }
        let dx = (s.x - h.x) * aspectRatio
        let dy = s.y - h.y
        return (dx * dx + dy * dy).squareRoot()
    }

    static func distance(_ a: NormalizedPoint, _ b: NormalizedPoint) -> Double {
        let dx = a.x - b.x
        let dy = a.y - b.y
        return (dx * dx + dy * dy).squareRoot()
    }

    static func interpolate(_ raw: [NormalizedPoint?]) -> [NormalizedPoint] {
        let known = raw.indices.filter { raw[$0] != nil }
        guard let first = known.first, let last = known.last else { return [] }
        var result = [NormalizedPoint](repeating: raw[first]!, count: raw.count)
        for i in raw.indices {
            if let p = raw[i] { result[i] = p; continue }
            if i < first { result[i] = raw[first]!; continue }
            if i > last { result[i] = raw[last]!; continue }
            let lo = known.last { $0 < i }!
            let hi = known.first { $0 > i }!
            let t = Double(i - lo) / Double(hi - lo)
            let a = raw[lo]!, b = raw[hi]!
            result[i] = NormalizedPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
        return result
    }

    static func smooth(_ points: [NormalizedPoint]) -> [NormalizedPoint] {
        guard points.count > 2 else { return points }
        return points.indices.map { i in
            let lo = max(0, i - 1), hi = min(points.count - 1, i + 1)
            let slice = points[lo...hi]
            let count = Double(slice.count)
            return NormalizedPoint(x: slice.map(\.x).reduce(0, +) / count, y: slice.map(\.y).reduce(0, +) / count)
        }
    }
}
