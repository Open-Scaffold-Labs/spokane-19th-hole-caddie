import Foundation

/// The shoulder and hip turn math, kept apart from the analyzer so it can be tested on its own. All lengths are in
/// height units (x already multiplied by the aspect ratio).
///
/// Both views read a short window of frames around a keyframe and take the median, so one bad frame (a left/right
/// label flip, a joint jumping) cannot move the answer.
enum SwingTurnMath {
    /// A turn reading. `isLowerBound` means the view cannot tell how far past this the turn went (it reads "about this
    /// much or more").
    struct Reading: Equatable {
        let degrees: Double
        let isLowerBound: Bool
    }

    /// Face on, the left and right shoulder keypoints never land on top of each other, even when the chest is square
    /// to the side. On the four face-on fixtures that show a full turn, the horizontal gap between the two shoulders at
    /// the top (median over five frames around Top) is about 0.05, 0.46, 0.52 and 0.65 of their Address gap. This is
    /// the widest of them: a gap at or under this share of the Address gap reads as a turn of about 90° (or more).
    /// Between that and the Address gap, the turn is recovered from
    /// cos²(turn) = (r² − ρ²) / (1 − ρ²), where r is the gap relative to Address, so r = 1 is 0° and r = ρ is 90°.
    static let faceOnResidualSeparation = 0.65

    /// Frames either side of a keyframe that are read together.
    static let windowRadius = 2
    /// A down-the-line reading counts as "the full width" at or above this share of the widest the line is seen.
    static let saturationShare = 0.98
    /// Hips: the hip line is short and W comes from the clip's own Top or Finish reading, so a reading near the full
    /// width cannot be told from a saturated one (a hip turn of 76° at Top is not a believable amateur number). From
    /// this share of W (about 64°) up, the hip turn reads "about this much or more" and raises no over-turn fault.
    static let hipSaturationShare = 0.9
    /// The address baseline is a camera-off-axis angle; past this the camera is closer to face on (the view detector
    /// calls seen/true width 0.8 and above face on), so it can never explain a larger baseline.
    static let maxBaselineRatio = 0.8
    /// Frames either side of Address read for the down-the-line baseline.
    static let baselineRadius = 2

    struct PairSample {
        let dx: Double
        let dy: Double
        var length: Double { (dx * dx + dy * dy).squareRoot() }
    }

    static func sample(_ frame: SwingPoseFrame, _ pair: (SwingJoint, SwingJoint), aspect: Double) -> PairSample? {
        guard let a = frame[pair.0], let b = frame[pair.1] else { return nil }
        return PairSample(dx: (a.x - b.x) * aspect, dy: a.y - b.y)
    }

    /// Samples in `center ± radius`, kept inside `bounds`.
    static func samples(_ frames: [SwingPoseFrame], _ pair: (SwingJoint, SwingJoint), aspect: Double, center: Int,
                        radius: Int = windowRadius, bounds: ClosedRange<Int>) -> [PairSample] {
        let lo = max(bounds.lowerBound, center - radius)
        let hi = min(bounds.upperBound, center + radius)
        guard lo <= hi else { return [] }
        return (lo...hi).compactMap { sample(frames[$0], pair, aspect: aspect) }
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }

    static let degrees = 180 / Double.pi

    /// An Address gap wider than this share of W means the camera is off the target line (about 13° or more). A
    /// smaller gap is shoulder tilt and noise, not a baseline turn, and is ignored (the three archived down-the-line
    /// clips measure 0.0 to 0.2 here).
    static let offAxisShare = 0.23
    /// Face on, the widest gap seen before Impact replaces the Address gap as W only when it is this much wider
    /// (the golfer set up a little closed to the camera).
    static let faceOnWideShare = 1.15

    /// Down the line. The camera looks along the target line, so a shoulder (or hip) line shows its length W·sin(turn)
    /// in the image. That length is the full 2D distance between the two joints, not just the horizontal part: at the
    /// top the line is tilted (it is square to the forward-bent spine), and that tilt is part of the length.
    ///
    /// W, the true width as the camera sees it, comes from the clip itself: the larger of the Top reading and the
    /// median length over the Finish, where the chest has come all the way around to face the target. The torso
    /// based estimate (`fallbackWidth`) was far too wide for what Apple Vision reports, so it only bounds W to
    /// 0.5...1.5 of itself (a clip with no usable finish), and it replaces the clip's W when the Address gap is
    /// already wide: a camera well off the target line never sees the full width at any point of the swing.
    /// The turn is |asin(top / W) − asin(Address gap / W)| using the signed horizontal gap at Address (median over five
    /// frames, and never more than what a camera short of face on can explain), so a camera a little off the target
    /// line does not shrink the turn.
    static func downTheLine(frames: [SwingPoseFrame], pair: (SwingJoint, SwingJoint), aspect: Double,
                            keyframes k: SwingKeyframes, fallbackWidth: Double,
                            saturationShare: Double = SwingTurnMath.saturationShare) -> Reading? {
        let last = frames.count - 1
        let topSamples = samples(frames, pair, aspect: aspect, center: k.top, bounds: (k.address + 1)...max(k.address + 1, k.impact - 1))
        guard let topDx = median(topSamples.map(\.dx)), let topDy = median(topSamples.map(\.dy)) else { return nil }
        let topLength = (topDx * topDx + topDy * topDy).squareRoot()
        let topSign: Double = topDx >= 0 ? 1 : -1
        let finishLength = median(samples(frames, pair, aspect: aspect, center: k.finish, bounds: (k.impact + 1)...max(k.impact + 1, last)).map(\.length))
        let baseDx = median(samples(frames, pair, aspect: aspect, center: k.address, radius: baselineRadius, bounds: 0...(k.top - 1)).map(\.dx)) ?? 0
        var width = min(1.5 * fallbackWidth, max(0.5 * fallbackWidth, max(topLength, finishLength ?? 0)))
        let offAxis = abs(baseDx) / width > offAxisShare
        if offAxis { width = max(width, fallbackWidth) }
        guard width > 0 else { return nil }
        let topRatio = topSign * topLength / width
        let topAngle = asin(min(1, max(-1, topRatio))) * degrees
        let baseAngle = offAxis ? asin(min(maxBaselineRatio, max(-maxBaselineRatio, baseDx / width))) * degrees : 0
        return Reading(degrees: abs(topAngle - baseAngle), isLowerBound: abs(topRatio) >= saturationShare)
    }

    /// Face on. The line shows its horizontal gap W·cos(turn), W being the gap when square to the camera, so the
    /// Address gap (or the widest the pair is seen on the way up, if the golfer starts a little closed). Past
    /// overlap the pair flips, but Vision's labels flip near overlap too and its keypoints stay apart, so the gap at
    /// the top is read as a median over a few frames and calibrated with `faceOnResidualSeparation`. A turn "past
    /// 90°" is reported only when the median gap is on the other side of overlap by more than that residual, which
    /// takes a persistent, large crossing, never one flipped frame.
    static func faceOn(frames: [SwingPoseFrame], pair: (SwingJoint, SwingJoint), aspect: Double,
                       keyframes k: SwingKeyframes) -> Reading? {
        let addressSamples = samples(frames, pair, aspect: aspect, center: k.address, radius: 1, bounds: 0...(k.top - 1))
        guard let addressDx = median(addressSamples.map(\.dx)), abs(addressDx) > 0 else { return nil }
        let baseSign: Double = addressDx >= 0 ? 1 : -1
        let addressGap = abs(addressDx)
        let gaps = (0...k.impact).compactMap { sample(frames[$0], pair, aspect: aspect) }.map { abs($0.dx) }.sorted()
        let wideGap = gaps.isEmpty ? 0 : gaps[Int(Double(gaps.count - 1) * 0.9)]
        let width = wideGap > faceOnWideShare * addressGap ? wideGap : addressGap
        let topSamples = samples(frames, pair, aspect: aspect, center: k.top, bounds: (k.address + 1)...max(k.address + 1, k.impact - 1))
        guard let topDx = median(topSamples.map(\.dx)) else { return nil }
        let signedRatio = topDx * baseSign / width
        let rho = faceOnResidualSeparation
        func angle(_ ratio: Double) -> Double {
            let r = min(1, abs(ratio))
            let cosSquared = max(0, r * r - rho * rho) / (1 - rho * rho)
            return acos(min(1, cosSquared.squareRoot())) * degrees
        }
        let crossed = signedRatio < -rho
        let topAngle = crossed ? 180 - angle(signedRatio) : angle(signedRatio)
        return Reading(degrees: max(0, topAngle - angle(addressGap / width)), isLowerBound: abs(signedRatio) <= rho || crossed)
    }
}
