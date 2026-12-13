import Foundation

/// Finds Address, Top, Impact and Finish from the hand track. Deterministic: the same frames always give the same
/// indices.
///
/// Method (image y grows downward, so "higher hands" means smaller y, and "the hands drop" means y increases):
/// 1. Hands are the wrist midpoint (or the single tracked wrist). Frames with no wrist are filled by linear
///    interpolation between tracked neighbors. Search steps use a 3-frame moving average of that track; impact is
///    placed on the unsmoothed track.
/// 2. The movement threshold is 6% of the in-plane torso length at the start of the clip (or 0.013 of frame height
///    when the torso is not tracked), so it scales with how big the golfer is in the frame.
/// 3. Anchor: the downswing is the fastest downward hand move in the clip, measured as the biggest drop in hand
///    height over about a quarter of a second (at least two frames). Practice swings, waggles and forward presses
///    are smaller and slower, so they never win, wherever they sit in the clip.
/// 4. Walking forward from the anchor, the hands keep dropping until they have reached their lowest point; the
///    follow-through begins once they climb back 35% of the way up.
/// 5. Top is the highest hand point before the anchor, searched back over six times the Top-to-lowest time (at
///    least one second), so a slow-motion clip gets a proportionally longer window.
/// 6. Impact is the first frame at which the hands have dropped 95% of the way from Top to their lowest point.
///    (The hand path is flat at the bottom, so "the lowest frame" can be a frame or two after the club meets the
///    ball; the first frame of that last 5% is the earlier, safer pick.)
/// 7. Address is the last still frame before the backswing: scanning back from Top, the first frame whose hands
///    stayed within half a movement threshold over the three frames before it and that sits well away from Top.
///    A slow takeaway counts as backswing (not address), and so does anything before it that is not still.
/// 8. Finish is the highest hand point of the follow-through, searched for eight Top-to-Impact times after Impact
///    (at least two seconds), so the golfer lowering the club or walking off later in the clip is not the finish.
public enum SwingKeyframeDetector {
    public static let minimumFrames = 8
    static let movementFractionOfTorso = 0.06
    static let fallbackMovementThreshold = 0.013
    /// Length of the window the fastest downward hand move is measured over, in seconds.
    static let anchorWindowSeconds = 0.25
    /// The anchor window never spans more frames than this, whatever the timestamps say.
    static let anchorWindowMaxFrames = 8
    /// The downswing has to drop the hands at least this many movement thresholds, or the clip has no swing in it.
    static let minimumDropInThresholds = 2.0
    /// The follow-through begins when the hands climb back this share of the way up from their lowest point.
    static let followThroughShare = 0.35
    /// The first Top search reaches back this many times the anchor-to-lowest time, the final one this many times the
    /// Top-to-lowest time (both never less than a second).
    static let firstLookbackMultiple = 5.0
    static let topLookbackMultiple = 6.0
    static let topLookbackMinimumSeconds = 1.0
    /// Address hands are still when they stay within this share of the movement threshold over `stillFrames` frames.
    static let stillShare = 0.5
    static let stillFrames = 3
    /// A still frame only counts as Address when it is at least this share of the farthest distance from Top.
    static let restDistanceShare = 0.6
    /// Impact is the first frame the hands have dropped this share of the way from Top to their lowest point.
    static let impactShareOfDrop = 0.95
    /// The finish is searched for this long after Impact: this many Top-to-Impact times, and never less than this.
    static let finishWindowMultiple = 8.0
    static let finishWindowMinimumSeconds = 2.0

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

    /// `rawTrack` is the interpolated, unsmoothed hand track.
    static func detect(track rawTrack: [NormalizedPoint], frames: [SwingPoseFrame], aspectRatio: Double) throws -> SwingKeyframes {
        let track = smooth(rawTrack)
        let n = track.count
        let threshold = movementThreshold(frames, aspectRatio: aspectRatio)
        let times = frames.map(\.timestamp)
        guard times.count == n else { throw SwingAnalysisError.keyframesNotFound }

        // Anchor: the biggest drop in hand height over the anchor window.
        var anchor = 0
        var biggestDrop = -Double.infinity
        for i in 0..<(n - 1) {
            var j = i + 1
            while j < n - 1, j < i + anchorWindowMaxFrames, times[j] - times[i] < anchorWindowSeconds { j += 1 }
            let drop = track[j].y - track[i].y
            if drop > biggestDrop {
                biggestDrop = drop
                anchor = i
            }
        }
        guard biggestDrop > minimumDropInThresholds * threshold else { throw SwingAnalysisError.keyframesNotFound }

        // Lowest hand point of the downswing: keep going until the hands climb back into the follow-through.
        var lowest = anchor
        for q in anchor..<n {
            if track[q].y > track[lowest].y { lowest = q }
            if q > lowest, track[q].y < track[lowest].y - followThroughShare * (track[lowest].y - track[anchor].y) { break }
        }
        guard lowest > anchor else { throw SwingAnalysisError.keyframesNotFound }

        // Top: highest hands before the anchor. The first look-back is sized from the anchor-to-lowest time; once a
        // first Top gives the real downswing time, the look-back is re-sized from it so a slow-motion backswing is
        // not cut short.
        func highestHands(lookback: Double) -> Int {
            var best = anchor
            for q in 0...anchor where times[anchor] - times[q] <= lookback && track[q].y < track[best].y { best = q }
            return best
        }
        let firstTop = highestHands(lookback: max(topLookbackMinimumSeconds, firstLookbackMultiple * (times[lowest] - times[anchor])))
        guard firstTop < lowest else { throw SwingAnalysisError.keyframesNotFound }
        let lookback = max(topLookbackMinimumSeconds, topLookbackMultiple * (times[lowest] - times[firstTop]))
        let top = highestHands(lookback: lookback)
        guard top > 0, top < lowest else { throw SwingAnalysisError.keyframesNotFound }

        // Address: the last still frame before the backswing. "Still" means the hands stayed within half a movement
        // threshold of that frame over the three frames before it, and are well away from the Top hand position (so
        // a pause near the top never counts). Hands that never settle fall back to the frame farthest from Top.
        var farthestFromTop = 0.0
        var farthestFrame = -1
        for q in 0..<top where times[top] - times[q] <= lookback {
            let d = distance(track[q], track[top])
            if d > farthestFromTop {
                farthestFromTop = d
                farthestFrame = q
            }
        }
        guard farthestFrame >= 0 else { throw SwingAnalysisError.keyframesNotFound }
        var address = farthestFrame
        for q in stride(from: top - 1, through: 0, by: -1) where times[top] - times[q] <= lookback {
            guard distance(track[q], track[top]) >= restDistanceShare * farthestFromTop else { continue }
            let history = min(stillFrames, q)
            if (1...max(1, history)).allSatisfy({ q - $0 < 0 || distance(track[q], track[q - $0]) <= stillShare * threshold }) {
                address = q
                break
            }
        }
        guard track[address].y - track[top].y > threshold else { throw SwingAnalysisError.keyframesNotFound }

        // Impact: first frame the (unsmoothed) hands have dropped 95% of the way to their lowest point.
        let topY = track[top].y
        let upper = min(n - 1, lowest + 1)
        guard let lowestRaw = ((top + 1)...upper).map({ rawTrack[$0].y }).max() else { throw SwingAnalysisError.keyframesNotFound }
        let impactY = topY + impactShareOfDrop * (lowestRaw - topY)
        guard let impact = ((top + 1)...upper).first(where: { rawTrack[$0].y >= impactY }), impact + 1 < n else {
            throw SwingAnalysisError.keyframesNotFound
        }

        // Finish: first frame at the highest follow-through point, searched over a window of a few downswing times
        // so the golfer walking off or lowering the club later in the clip is not mistaken for the finish.
        let finishWindow = max(finishWindowMinimumSeconds, finishWindowMultiple * (times[impact] - times[top]))
        var searchEnd = impact + 1
        while searchEnd + 1 < n, times[searchEnd + 1] - times[impact] <= finishWindow { searchEnd += 1 }
        let after = (impact + 1)...searchEnd
        guard let highestY = after.map({ track[$0].y }).min() else { throw SwingAnalysisError.keyframesNotFound }
        let tolerance = threshold * 0.15
        guard let finish = after.first(where: { track[$0].y <= highestY + tolerance }) else {
            throw SwingAnalysisError.keyframesNotFound
        }
        // The hands must actually come back up after impact.
        guard track[address].y - highestY > threshold else { throw SwingAnalysisError.keyframesNotFound }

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
