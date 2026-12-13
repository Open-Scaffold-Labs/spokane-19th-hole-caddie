import Foundation

/// Pose trackers sometimes hand back the left and right joints of a pair the wrong way round for a frame or two
/// (a face-on turn at 40° then reads as 140°). A real turn changes the on-screen width of a shoulder or hip line a
/// little each frame and passes through zero width when the line crosses; a swap jumps from a wide positive width to a
/// wide negative one in a single frame. This guard finds those jumps and puts the pair back in order.
///
/// It is meant for down-the-line clips, where the sign of the width is the turn direction. Face on, the pair hovers
/// around overlap at the top with a gap near half its widest, flipping sign with the tracker's noise; that is not a
/// label swap, and "fixing" it flips every frame after it. The analyzer reads only the size of the gap face on, so
/// it does not run this guard there.
public enum SwingJointSwapGuard {
    /// A jump counts as a swap only when both widths are at least this share of the widest the pair is seen in the clip.
    /// A real jump would need more than a 50° turn in one frame, which no golf swing does at video frame rates.
    public static let minimumShareOfWidest = 0.4

    public struct Result: Equatable, Sendable {
        public let frames: [SwingPoseFrame]
        /// Pair-frames that were swapped back, counting a shoulder pair and a hip pair separately.
        public let correctedPairFrames: Int

        public var note: String? {
            correctedPairFrames == 0 ? nil
                : "Left and right body points looked swapped in \(correctedPairFrames) \(correctedPairFrames == 1 ? "frame" : "frames"), so they were put back in order."
        }
    }

    private static let pairs: [(SwingJoint, SwingJoint)] = [(.leftShoulder, .rightShoulder), (.leftHip, .rightHip)]

    public static func corrected(_ frames: [SwingPoseFrame], aspectRatio aspect: Double) -> Result {
        var joints = frames.map(\.joints)
        var corrections = 0
        for (left, right) in pairs {
            let widths: [Double?] = frames.map { frame in
                guard let l = frame.joints[left], let r = frame.joints[right] else { return nil }
                return (l.x - r.x) * aspect
            }
            let widest = widths.compactMap { $0 }.map { abs($0) }.max() ?? 0
            guard widest > 0 else { continue }
            let floor = widest * minimumShareOfWidest
            var flipped = false
            var previous: Double?
            for (index, raw) in widths.enumerated() {
                guard let raw else { continue }
                var value = flipped ? -raw : raw
                if let previous, (value > 0) != (previous > 0), abs(value) >= floor, abs(previous) >= floor {
                    flipped.toggle()
                    value = -value
                }
                previous = value
                if flipped, let l = joints[index][left], let r = joints[index][right] {
                    joints[index][left] = r
                    joints[index][right] = l
                    corrections += 1
                }
            }
        }
        let fixed = zip(frames, joints).map { SwingPoseFrame(timestamp: $0.timestamp, joints: $1) }
        return Result(frames: fixed, correctedPairFrames: corrections)
    }
}
