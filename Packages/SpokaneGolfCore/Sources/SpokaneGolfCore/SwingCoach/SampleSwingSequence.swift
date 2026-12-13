import Foundation

/// A built-in, deterministic down-the-line pose sequence for previews, the Simulator and tests. It is generated from
/// a simple 3D body model projected the way the analyzer reads it, so the measured numbers match the settings below.
/// Always flagged isSampleData; the screen must show SampleSwingSequence.label next to it.
public enum SampleSwingSequence {
    public static let label = "Sample swing — import a video clip to analyze your own swing"

    public enum Style: Sendable {
        /// Tour-like: full turn, quiet hips and head, 3:1 tempo.
        case clean
        /// Early extension (about 4.5 in), short turn, rising head, quick tempo.
        case earlyExtension
    }

    public struct Settings: Sendable {
        public var shoulderTurnAtTop: Double
        public var hipTurnAtTop: Double
        public var hipShiftTowardBallInches: Double
        public var headRiseInches: Double
        public var backswingSeconds: Double
        public var downswingSeconds: Double

        public static let clean = Settings(shoulderTurnAtTop: 90, hipTurnAtTop: 47, hipShiftTowardBallInches: 0.5,
                                           headRiseInches: 0.4, backswingSeconds: 0.78, downswingSeconds: 0.26)
        public static let earlyExtension = Settings(shoulderTurnAtTop: 72, hipTurnAtTop: 36, hipShiftTowardBallInches: 4.5,
                                                    headRiseInches: 3.0, backswingSeconds: 0.70, downswingSeconds: 0.30)
    }

    public static let framesPerSecond = 30.0
    /// Portrait 9:16 phone clip.
    public static let aspectRatio = 0.5625

    /// The sample shown on screen before any clip is imported.
    public static var preview: SwingCapture { capture(.earlyExtension) }

    public static func capture(_ style: Style) -> SwingCapture {
        switch style {
        case .clean: return capture(settings: .clean)
        case .earlyExtension: return capture(settings: .earlyExtension)
        }
    }

    // Model geometry in height units (x already multiplied by the aspect ratio). The ball is toward +x.
    static let hip0 = (x: 0.24, y: 0.62)
    static let shoulderOffsetAtAddress = (x: 0.08, y: -0.20)
    static var torsoLength: Double {
        (shoulderOffsetAtAddress.x * shoulderOffsetAtAddress.x + shoulderOffsetAtAddress.y * shoulderOffsetAtAddress.y).squareRoot()
    }

    public static func capture(settings s: Settings) -> SwingCapture {
        let inchesPerUnit = SwingBiomechanicsAnalyzer.referenceShoulderWidthInches
            / (torsoLength * SwingBiomechanicsAnalyzer.shoulderWidthToTorsoRatio)
        let shoulderWidth = torsoLength * SwingBiomechanicsAnalyzer.shoulderWidthToTorsoRatio
        let hipWidth = torsoLength * SwingBiomechanicsAnalyzer.hipWidthToTorsoRatio
        let shift = s.hipShiftTowardBallInches / inchesPerUnit
        let headRise = s.headRiseInches / inchesPerUnit

        let addressEnd = 0.40
        let topTime = addressEnd + s.backswingSeconds
        let impactTime = topTime + s.downswingSeconds
        let finishTime = impactTime + 0.40
        let endTime = finishTime + 0.40

        let handsAddress = (x: hip0.x + 0.12, y: hip0.y + 0.11)
        let fullTop = (x: hip0.x + 0.0, y: hip0.y - 0.30)
        let reach = min(1, s.shoulderTurnAtTop / 90)
        let handsTop = (x: handsAddress.x + (fullTop.x - handsAddress.x) * reach,
                        y: handsAddress.y + (fullTop.y - handsAddress.y) * reach)
        let handsImpact = (x: handsAddress.x + 0.005 + shift * 0.5, y: handsAddress.y)
        let handsFinish = (x: hip0.x - 0.06, y: hip0.y - 0.30)

        let impactShoulderTurn = -20.0, finishShoulderTurn = -95.0
        let impactHipTurn = -35.0, finishHipTurn = -80.0

        var frames: [SwingPoseFrame] = []
        let count = Int((endTime * framesPerSecond).rounded())
        for index in 0...count {
            let t = Double(index) / framesPerSecond
            var shoulderTurn = 0.0, hipTurn = 0.0, e = 0.0, rise = 0.0, upright = 0.0
            var hands = handsAddress
            if t <= addressEnd {
                // Still at address.
            } else if t <= topTime {
                let u = smoothstep((t - addressEnd) / s.backswingSeconds)
                shoulderTurn = s.shoulderTurnAtTop * u
                hipTurn = s.hipTurnAtTop * u
                hands = arc(handsAddress, handsTop, u, bulge: (-0.05, 0))
            } else if t <= impactTime {
                let u = pow((t - topTime) / s.downswingSeconds, 2)
                shoulderTurn = s.shoulderTurnAtTop + (impactShoulderTurn - s.shoulderTurnAtTop) * u
                hipTurn = s.hipTurnAtTop + (impactHipTurn - s.hipTurnAtTop) * u
                e = shift * u
                rise = headRise * u
                hands = arc(handsTop, handsImpact, u, bulge: (-0.03, 0))
            } else {
                let u = t <= finishTime ? 1 - pow(1 - (t - impactTime) / (finishTime - impactTime), 2) : 1
                shoulderTurn = impactShoulderTurn + (finishShoulderTurn - impactShoulderTurn) * u
                hipTurn = impactHipTurn + (finishHipTurn - impactHipTurn) * u
                e = shift
                rise = headRise
                upright = u
                hands = arc(handsImpact, handsFinish, u, bulge: (0.06, 0))
            }

            let hipCenter = (x: hip0.x + e, y: hip0.y)
            let lean = shoulderOffsetAtAddress.x * (1 - upright) - 0.5 * e
            let shoulderCenter = (x: hipCenter.x + lean, y: hipCenter.y + shoulderOffsetAtAddress.y - 0.015 * upright)
            let sinS = sin(shoulderTurn * Double.pi / 180)
            let sinH = sin(hipTurn * Double.pi / 180)
            let leftShoulder = (x: shoulderCenter.x + shoulderWidth / 2 * sinS, y: shoulderCenter.y + 0.02 * sinS)
            let rightShoulder = (x: shoulderCenter.x - shoulderWidth / 2 * sinS, y: shoulderCenter.y - 0.02 * sinS)
            let leftHip = (x: hipCenter.x + hipWidth / 2 * sinH, y: hipCenter.y + 0.005 * sinH)
            let rightHip = (x: hipCenter.x - hipWidth / 2 * sinH, y: hipCenter.y - 0.005 * sinH)
            let leftWrist = (x: hands.x + 0.005, y: hands.y)
            let rightWrist = (x: hands.x - 0.005, y: hands.y - 0.01)
            let leftElbow = (x: (leftShoulder.x + leftWrist.x) / 2 + 0.02, y: (leftShoulder.y + leftWrist.y) / 2 + 0.01)
            let rightElbow = (x: (rightShoulder.x + rightWrist.x) / 2 - 0.02, y: (rightShoulder.y + rightWrist.y) / 2 + 0.01)
            let nose = (x: hip0.x + 0.15 - 0.09 * upright, y: hip0.y - 0.27 - rise - 0.02 * upright)
            let leftKnee = (x: hip0.x + 0.06 + 0.3 * e, y: hip0.y + 0.13)
            let rightKnee = (x: hip0.x + 0.045 + 0.3 * e, y: hip0.y + 0.13)
            let leftAnkle = (x: hip0.x + 0.025, y: hip0.y + 0.27)
            let rightAnkle = (x: hip0.x + 0.015, y: hip0.y + 0.27)

            func p(_ v: (x: Double, y: Double)) -> NormalizedPoint { NormalizedPoint(x: v.x / aspectRatio, y: v.y) }
            frames.append(SwingPoseFrame(timestamp: t, joints: [
                .nose: p(nose),
                .leftShoulder: p(leftShoulder), .rightShoulder: p(rightShoulder),
                .leftElbow: p(leftElbow), .rightElbow: p(rightElbow),
                .leftWrist: p(leftWrist), .rightWrist: p(rightWrist),
                .leftHip: p(leftHip), .rightHip: p(rightHip),
                .leftKnee: p(leftKnee), .rightKnee: p(rightKnee),
                .leftAnkle: p(leftAnkle), .rightAnkle: p(rightAnkle),
            ]))
        }
        return SwingCapture(frames: frames, aspectRatio: aspectRatio, isSampleData: true)
    }

    static func smoothstep(_ u: Double) -> Double {
        let c = min(1, max(0, u))
        return c * c * (3 - 2 * c)
    }

    static func arc(_ a: (x: Double, y: Double), _ b: (x: Double, y: Double), _ u: Double,
                    bulge: (Double, Double)) -> (x: Double, y: Double) {
        let s = sin(Double.pi * u)
        return (x: a.x + (b.x - a.x) * u + bulge.0 * s, y: a.y + (b.y - a.y) * u + bulge.1 * s)
    }
}
