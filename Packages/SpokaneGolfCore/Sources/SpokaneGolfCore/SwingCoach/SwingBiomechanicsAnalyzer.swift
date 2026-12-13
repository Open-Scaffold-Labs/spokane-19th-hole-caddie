import Foundation

/// Turns a pose sequence into metrics, ranked findings, drills and a 0...100 swing score.
///
/// Camera: down-the-line clips (camera behind the golfer, looking along the target line) and face-on clips (camera
/// facing the golfer) both work, with the whole body in view. The view is detected from the Address shoulder width:
/// seen width / estimated true shoulder width >= 0.8 is face-on (shoulders square to the camera), otherwise down the
/// line. The golfer can override it (`analyze(_:cameraView:)`); `SwingAnalysisReport.cameraViewSource` says which.
///
/// Scale (inches): an adult's shoulder width is taken as 16 in. Down the line the shoulders overlap at Address, so
/// the scale comes from the in-plane torso instead: true shoulder width is 0.8 of the torso length (shoulder center
/// to hip center) at Address. Face on, the torso bends toward the camera and is foreshortened, but the shoulders are
/// square to the lens, so the scale is the Address shoulder width itself. Inch figures are estimates good to
/// roughly ±20% for typical adult builds.
///
/// Shoulder and hip turn (see `SwingTurnMath`): each reading is a median over the five frames around Top, so one bad
/// frame cannot move it. Down the line the line shows W·sin(turn) in its full 2D length (tilt included); W is
/// measured from the clip (the larger of the Top reading and the Finish median, where the chest faces the target)
/// instead of guessed from the torso, and the turn is the angle from Address. Face on the line shows W·cos(turn) as a
/// horizontal gap; Apple Vision never stacks the two keypoints, so the gap is calibrated for the residual separation
/// it leaves at a full turn, and a turn past 90° is reported only for a large, persistent crossing. A turn at or past
/// the point where the view cannot tell any more reads as a lower bound ("90°+"). Hip turn is measured down the line
/// only: face on, the hip keypoints barely narrow, so it is left out rather than guessed.
///
/// Hip move: down the line, the hip center's sideways move toward the ball from Address to Impact is early
/// extension. Face on, the same sideways move is a slide toward the target (normal, shown without any fault).
///
/// Head travel: the vertical change of the nose at Impact compared with Address, each a median over three frames,
/// so a head turn or nod at the top does not count.
public enum SwingBiomechanicsAnalyzer {
    public static let referenceShoulderWidthInches = 16.0
    public static let shoulderWidthToTorsoRatio = 0.80
    public static let hipWidthToTorsoRatio = 0.55
    /// Hip move toward the ball above this, in inches, counts as early extension.
    public static let earlyExtensionThresholdInches = 2.0
    /// Head travel above this, in inches, is flagged.
    public static let headTravelThresholdInches = 2.5
    /// Tempo outside this band is flagged (the tour band shown on screen is 2.7–3.3).
    public static let tempoFlagBand: ClosedRange<Double> = 2.5...3.5
    /// The wall cue sits this far behind the hip center at Address.
    public static let wallOffsetInches = 4.0
    /// Address seen shoulder width / estimated true shoulder width at or above this means a face-on clip. Real
    /// face-on clips sit near 1.0 and real down-the-line clips near 0.3, so 0.8 also leaves a camera up to about 50°
    /// off the target line on the down-the-line side, where the off-axis math handles it.
    public static let faceOnWidthRatio = 0.8

    /// Detects the camera view from the Address shoulder width. Down the line when shoulders are missing.
    public static func detectCameraView(address: SwingPoseFrame, trueShoulderWidth: Double, aspect: Double) -> SwingCameraView {
        guard let l = address.leftShoulder, let r = address.rightShoulder, trueShoulderWidth > 0 else { return .downTheLine }
        let seen = abs(l.x - r.x) * aspect
        return seen / trueShoulderWidth >= faceOnWidthRatio ? .faceOn : .downTheLine
    }

    /// Analyzes a swing. `cameraView` nil means auto-detect from the Address shoulder width; pass a view to override it.
    public static func analyze(_ capture: SwingCapture, cameraView override: SwingCameraView? = nil) throws -> SwingAnalysisReport {
        let aspect = capture.aspectRatio
        // Keyframes and the camera view read only the hands and the width of the shoulders, so a left/right swap
        // does not change them.
        let keyframes = try SwingKeyframeDetector.detect(capture.frames, aspectRatio: aspect)
        let addressShoulders = capture.frames[keyframes.address]
        guard let addressTorso = SwingKeyframeDetector.torsoLength(addressShoulders, aspectRatio: aspect), addressTorso > 0.01 else {
            throw SwingAnalysisError.bodyNotTracked
        }
        let detectedView = detectCameraView(address: addressShoulders, trueShoulderWidth: addressTorso * shoulderWidthToTorsoRatio, aspect: aspect)
        let cameraView = override ?? detectedView
        // A left/right swap in a few frames would flip a 40° down-the-line turn to 140°, so put swapped pairs back
        // first. Face on, only the size of the gap is read, and the guard would flip real near-overlap noise.
        let swapGuard = cameraView == .downTheLine
            ? SwingJointSwapGuard.corrected(capture.frames, aspectRatio: aspect)
            : SwingJointSwapGuard.Result(frames: capture.frames, correctedPairFrames: 0)
        let frames = swapGuard.frames
        let track = try SwingKeyframeDetector.handTrack(frames, aspectRatio: aspect)

        let addressFrame = frames[keyframes.address]
        let impactFrame = frames[keyframes.impact]

        let torso = addressTorso
        let torsoShoulderWidth = torso * shoulderWidthToTorsoRatio
        let trueHipWidth = torso * hipWidthToTorsoRatio
        let shoulderPair: (SwingJoint, SwingJoint) = (.leftShoulder, .rightShoulder)
        let hipPair: (SwingJoint, SwingJoint) = (.leftHip, .rightHip)
        // Face on, scale from the Address shoulder width (never below half the torso estimate, so a wrong manual
        // choice on a down-the-line clip cannot blow the inches up).
        let addressShoulderGap = SwingTurnMath.median(
            SwingTurnMath.samples(frames, shoulderPair, aspect: aspect, center: keyframes.address, radius: 1,
                                  bounds: 0...(keyframes.top - 1)).map { abs($0.dx) }) ?? 0
        let inchesPerUnit: Double = {
            switch cameraView {
            case .downTheLine: return referenceShoulderWidthInches / torsoShoulderWidth
            case .faceOn: return referenceShoulderWidthInches / max(addressShoulderGap, 0.5 * torsoShoulderWidth)
            }
        }()

        func hipX(_ center: Int, bounds: ClosedRange<Int>) -> Double? {
            let xs = (max(bounds.lowerBound, center - 1)...min(bounds.upperBound, center + 1)).compactMap { frames[$0].hipCenter?.x }
            return SwingTurnMath.median(xs).map { $0 * aspect }
        }
        let hipAtAddress = addressFrame.hipCenter
        let hipAtImpact = impactFrame.hipCenter
        let addressHipX = hipX(keyframes.address, bounds: 0...(keyframes.top - 1))
        let impactHipX = hipX(keyframes.impact, bounds: (keyframes.top + 1)...(frames.count - 1))
        let handsAtAddress = track[keyframes.address]
        let ballDirection: Double = {
            guard let hip = hipAtAddress else { return 1 }
            return handsAtAddress.x - hip.x * aspect >= 0 ? 1 : -1
        }()

        var metrics: [SwingMetric] = []
        var findings: [SwingFinding] = []
        var notes: [String] = []
        if let swapNote = swapGuard.note { notes.append(swapNote) }
        if override != nil, override != detectedView {
            notes.append("You chose \(cameraView.title.lowercased()), but this clip looks like \(detectedView.title.lowercased()), so the numbers may be off.")
        }

        func turn(_ pair: (SwingJoint, SwingJoint), fallbackWidth: Double,
                  saturationShare: Double = SwingTurnMath.saturationShare) -> SwingTurnMath.Reading? {
            switch cameraView {
            case .downTheLine:
                return SwingTurnMath.downTheLine(frames: frames, pair: pair, aspect: aspect, keyframes: keyframes, fallbackWidth: fallbackWidth,
                                                 saturationShare: saturationShare)
            case .faceOn:
                return SwingTurnMath.faceOn(frames: frames, pair: pair, aspect: aspect, keyframes: keyframes)
            }
        }

        // Shoulder turn at Top.
        var shoulderTurn: Double?
        if let reading = turn(shoulderPair, fallbackWidth: torsoShoulderWidth) {
            let value = reading.degrees
            shoulderTurn = value
            let metric = SwingMetric(kind: .shoulderTurnAtTop, value: value, unit: .degrees, phase: .top,
                                     reference: .shoulderTurn, isLowerBound: reading.isLowerBound)
            metrics.append(metric)
            if value < TourReferenceRange.shoulderTurn.lower, !reading.isLowerBound {
                findings.append(SwingFinding(
                    fault: .shortShoulderTurn, title: "Short shoulder turn",
                    detail: "Your shoulders turn about \(metric.formattedValue) at the top. Tour players turn \(metric.formattedReference).",
                    severity: min(20, Int((TourReferenceRange.shoulderTurn.lower - value).rounded())),
                    phase: .top, overlays: [.skeleton, .turnAngles], drill: .drill(.turnInABarrel)))
            } else if value > TourReferenceRange.shoulderTurn.upper, !reading.isLowerBound {
                findings.append(SwingFinding(
                    fault: .overRotatedShoulders, title: "Shoulders over-turning",
                    detail: "Your shoulders turn about \(metric.formattedValue) at the top, past the tour \(metric.formattedReference).",
                    severity: min(15, Int((value - TourReferenceRange.shoulderTurn.upper).rounded())),
                    phase: .top, overlays: [.skeleton, .turnAngles], drill: .drill(.turnInABarrel)))
            }
            if reading.isLowerBound {
                notes.append(cameraView == .faceOn
                    ? "Face on, a full shoulder turn and a bigger one look the same, so the turn reads \"about \(Int(value.rounded()))° or more\"."
                    : "Down the line, a shoulder line square to the camera is as wide as it gets, so the turn reads \"about \(Int(value.rounded()))° or more\".")
            }
        } else {
            notes.append("Shoulders were not tracked at the top, so shoulder turn was not measured.")
        }

        // Hip turn at Top. Face on, hip keypoints barely narrow, so any number would be a guess.
        var hipTurn: Double?
        switch cameraView {
        case .faceOn:
            notes.append("Hip turn is not measured face on, because the camera barely sees the hips narrow. Film down the line to measure it.")
        case .downTheLine:
            if let reading = turn(hipPair, fallbackWidth: trueHipWidth, saturationShare: SwingTurnMath.hipSaturationShare) {
                let value = reading.degrees
                hipTurn = value
                let metric = SwingMetric(kind: .hipTurnAtTop, value: value, unit: .degrees, phase: .top, reference: .hipTurn,
                                         isLowerBound: reading.isLowerBound)
                metrics.append(metric)
                if reading.isLowerBound {
                    notes.append("The hip line is as wide as this view can show it, so hip turn reads \"about \(Int(value.rounded()))° or more\" and is not judged against the tour range.")
                }
                if value < TourReferenceRange.hipTurn.lower, !reading.isLowerBound {
                    findings.append(SwingFinding(
                        fault: .shortHipTurn, title: "Short hip turn",
                        detail: "Your hips turn about \(metric.formattedValue) at the top. Tour players turn \(metric.formattedReference).",
                        severity: min(15, Int((TourReferenceRange.hipTurn.lower - value).rounded())),
                        phase: .top, overlays: [.skeleton, .turnAngles], drill: .drill(.turnInABarrel)))
                } else if value > TourReferenceRange.hipTurn.upper, !reading.isLowerBound {
                    findings.append(SwingFinding(
                        fault: .overRotatedHips, title: "Hips over-turning",
                        detail: "Your hips turn about \(metric.formattedValue) at the top, past the tour \(metric.formattedReference). That makes it hard to lead the downswing with them.",
                        severity: min(15, Int((value - TourReferenceRange.hipTurn.upper).rounded())),
                        phase: .top, overlays: [.skeleton, .turnAngles], drill: .drill(.turnInABarrel)))
                }
            } else {
                notes.append("Hips were not tracked at the top, so hip turn was not measured.")
            }
        }

        // Hip move from Address to Impact: early extension down the line, a slide toward the target face on.
        if let a = addressHipX, let b = impactHipX {
            switch cameraView {
            case .downTheLine:
                let shift = (b - a) * ballDirection * inchesPerUnit
                let metric = SwingMetric(kind: .hipShiftTowardBall, value: shift, unit: .inches, phase: .impact, reference: .hipShiftTowardBall)
                metrics.append(metric)
                if shift > earlyExtensionThresholdInches {
                    findings.append(SwingFinding(
                        fault: .earlyExtension, title: "Early extension",
                        detail: "Your hips move about \(metric.formattedValue) toward the ball from address to impact. That stands you up and leaves the club no room, which leads to blocks and hooks.",
                        severity: min(30, Int((6 * (shift - 1)).rounded())),
                        phase: .impact, overlays: [.skeleton, .addressLine, .hipShiftArrow], drill: .drill(.wallDrill)))
                }
            case .faceOn:
                // The hands sit on the trail side at the top, so the target is the other way.
                let targetDirection: Double = track[keyframes.top].x >= a ? -1 : 1
                let slide = (b - a) * targetDirection * inchesPerUnit
                metrics.append(SwingMetric(kind: .hipSlideTowardTarget, value: slide, unit: .inches, phase: .impact, reference: .hipSlideTowardTarget))
                notes.append("Early extension is only measured down the line. Face on, the hips moving sideways toward the target is a normal slide, so it is shown without a fault.")
            }
        } else {
            notes.append("Hips were not tracked at address and impact, so the hip move was not measured.")
        }

        // Head vertical travel: nose height at Impact compared with Address, each a 3-frame median.
        func noseY(_ center: Int, bounds: ClosedRange<Int>) -> Double? {
            SwingTurnMath.median((max(bounds.lowerBound, center - 1)...min(bounds.upperBound, center + 1)).compactMap { frames[$0].head?.y })
        }
        if let startY = noseY(keyframes.address, bounds: 0...(keyframes.top - 1)),
           let endY = noseY(keyframes.impact, bounds: (keyframes.top + 1)...(frames.count - 1)) {
            let travel = abs(endY - startY) * inchesPerUnit
            let metric = SwingMetric(kind: .headVerticalTravel, value: travel, unit: .inches, phase: .impact, reference: .headVerticalTravel)
            metrics.append(metric)
            if travel > headTravelThresholdInches {
                let direction = endY < startY ? "rises" : "drops"
                findings.append(SwingFinding(
                    fault: .headMovement, title: "Head moving up and down",
                    detail: "Your head \(direction) about \(metric.formattedValue) between address and impact. Aim for under 2 in.",
                    severity: min(15, Int((4 * (travel - 1.5)).rounded())),
                    phase: .impact, overlays: [.skeleton], drill: .drill(.steadyHead)))
            }
        } else {
            notes.append("Your head was not tracked from address to impact, so head movement was not measured.")
        }

        // Tempo.
        let backswing = frames[keyframes.top].timestamp - frames[keyframes.address].timestamp
        let downswing = frames[keyframes.impact].timestamp - frames[keyframes.top].timestamp
        if backswing > 0, downswing > 0 {
            let ratio = backswing / downswing
            let metric = SwingMetric(kind: .tempoRatio, value: ratio, unit: .ratio, phase: .top, reference: .tempo)
            metrics.append(metric)
            if ratio < tempoFlagBand.lowerBound {
                findings.append(SwingFinding(
                    fault: .quickTempo, title: "Quick from the top",
                    detail: "Your tempo is \(metric.formattedValue). Tour players are close to 3:1; a quicker ratio usually means rushing the transition.",
                    severity: min(15, Int((10 * (3 - ratio)).rounded())),
                    phase: .top, overlays: [.skeleton, .handPath], drill: .drill(.tempoThreeToOne)))
            } else if ratio > tempoFlagBand.upperBound {
                findings.append(SwingFinding(
                    fault: .slowTempo, title: "Slow, long backswing",
                    detail: "Your tempo is \(metric.formattedValue). Tour players are close to 3:1; a longer ratio often means a stall at the top.",
                    severity: min(15, Int((10 * (ratio - 3)).rounded())),
                    phase: .top, overlays: [.skeleton, .handPath], drill: .drill(.tempoThreeToOne)))
            }
        } else {
            notes.append("Frame times were missing, so tempo was not measured.")
        }

        let faultOrder = SwingFaultKind.allCases
        findings.sort {
            if $0.severity != $1.severity { return $0.severity > $1.severity }
            return (faultOrder.firstIndex(of: $0.fault) ?? 0) < (faultOrder.firstIndex(of: $1.fault) ?? 0)
        }
        var drills: [SwingDrill] = []
        for finding in findings where !drills.contains(where: { $0.kind == finding.drill.kind }) {
            drills.append(finding.drill)
        }
        let score = max(0, min(100, 100 - findings.map(\.severity).reduce(0, +)))

        let addressLineX = hipAtAddress?.x
        let wallLineX = addressLineX.map { x in
            let offset = wallOffsetInches / inchesPerUnit / aspect
            return min(1, max(0, x - ballDirection * offset))
        }
        let handPath = track[keyframes.address...keyframes.finish].map { NormalizedPoint(x: $0.x / aspect, y: $0.y) }
        let overlay = SwingOverlayGeometry(
            addressLineX: addressLineX, wallLineX: wallLineX,
            hipCenterAtAddress: hipAtAddress, hipCenterAtImpact: hipAtImpact,
            handPath: handPath, ballDirection: ballDirection,
            shoulderTurnDegrees: shoulderTurn, hipTurnDegrees: hipTurn
        )

        return SwingAnalysisReport(
            isSampleData: capture.isSampleData, frameCount: frames.count, keyframes: keyframes,
            metrics: metrics, findings: findings, drills: drills, swingScore: score, overlay: overlay, notes: notes,
            cameraView: cameraView, cameraViewSource: override == nil ? .auto : .manual
        )
    }
}
