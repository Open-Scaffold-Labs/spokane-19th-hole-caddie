import Foundation

/// Turns a pose sequence into metrics, ranked findings, drills and a 0...100 swing score.
///
/// Camera: the analyzer expects a down-the-line clip (camera behind the golfer, looking along the target line) with
/// the whole body in view. That is the view where early extension and shoulder and hip turn show up in 2D.
///
/// Scale heuristic (shoulder width): an adult's shoulder width is taken as 16 in, and true shoulder width as 0.8 of
/// the in-plane torso length (shoulder center to hip center) at Address. So one torso length is 20 in. The torso is
/// used because, down the line, the shoulders overlap at address and their on-screen width says nothing about size.
/// Inch figures are estimates good to roughly ±20% for typical adult builds.
///
/// Turn angles: down the line, a turned shoulder line shows its width as W·sin(turn). The analyzer estimates W from
/// the torso (above) and reads turn = asin(seen width / W), minus the same reading at Address. One camera cannot tell
/// 95° from 85° (both read near full width), so turns past 90° are reported as 90°. Hips use 0.55 of torso length
/// as true hip-joint width.
///
/// Early extension: the hip center's sideways move toward the ball from Address to Impact. Toward the ball is the
/// side the hands are on at Address.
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

    public static func analyze(_ capture: SwingCapture) throws -> SwingAnalysisReport {
        let frames = capture.frames
        let aspect = capture.aspectRatio
        let keyframes = try SwingKeyframeDetector.detect(frames, aspectRatio: aspect)
        let track = try SwingKeyframeDetector.handTrack(frames, aspectRatio: aspect)

        let addressFrame = frames[keyframes.address]
        let topFrame = frames[keyframes.top]
        let impactFrame = frames[keyframes.impact]

        guard let torso = SwingKeyframeDetector.torsoLength(addressFrame, aspectRatio: aspect), torso > 0.01 else {
            throw SwingAnalysisError.bodyNotTracked
        }
        let trueShoulderWidth = torso * shoulderWidthToTorsoRatio
        let trueHipWidth = torso * hipWidthToTorsoRatio
        let inchesPerUnit = referenceShoulderWidthInches / trueShoulderWidth

        let hipAtAddress = addressFrame.hipCenter
        let hipAtImpact = impactFrame.hipCenter
        let handsAtAddress = track[keyframes.address]
        let ballDirection: Double = {
            guard let hip = hipAtAddress else { return 1 }
            return handsAtAddress.x - hip.x * aspect >= 0 ? 1 : -1
        }()

        var metrics: [SwingMetric] = []
        var findings: [SwingFinding] = []
        var notes: [String] = []

        // Shoulder turn at Top.
        var shoulderTurn: Double?
        if let turn = turnDegrees(topFrame.leftShoulder, topFrame.rightShoulder,
                                  baseline: (addressFrame.leftShoulder, addressFrame.rightShoulder),
                                  trueWidth: trueShoulderWidth, aspect: aspect) {
            shoulderTurn = turn
            let metric = SwingMetric(kind: .shoulderTurnAtTop, value: turn, unit: .degrees, phase: .top, reference: .shoulderTurn)
            metrics.append(metric)
            if turn < TourReferenceRange.shoulderTurn.lower {
                findings.append(SwingFinding(
                    fault: .shortShoulderTurn, title: "Short shoulder turn",
                    detail: "Your shoulders turn about \(metric.formattedValue) at the top. Tour players turn \(metric.formattedReference).",
                    severity: min(20, Int((TourReferenceRange.shoulderTurn.lower - turn).rounded())),
                    phase: .top, overlays: [.skeleton, .turnAngles], drill: .drill(.turnInABarrel)))
            } else if turn > TourReferenceRange.shoulderTurn.upper {
                findings.append(SwingFinding(
                    fault: .overRotatedShoulders, title: "Shoulders over-turning",
                    detail: "Your shoulders turn about \(metric.formattedValue) at the top, past the tour \(metric.formattedReference).",
                    severity: min(15, Int((turn - TourReferenceRange.shoulderTurn.upper).rounded())),
                    phase: .top, overlays: [.skeleton, .turnAngles], drill: .drill(.turnInABarrel)))
            }
        } else {
            notes.append("Shoulders were not tracked at the top, so shoulder turn was not measured.")
        }

        // Hip turn at Top.
        var hipTurn: Double?
        if let turn = turnDegrees(topFrame.leftHip, topFrame.rightHip,
                                  baseline: (addressFrame.leftHip, addressFrame.rightHip),
                                  trueWidth: trueHipWidth, aspect: aspect) {
            hipTurn = turn
            let metric = SwingMetric(kind: .hipTurnAtTop, value: turn, unit: .degrees, phase: .top, reference: .hipTurn)
            metrics.append(metric)
            if turn < TourReferenceRange.hipTurn.lower {
                findings.append(SwingFinding(
                    fault: .shortHipTurn, title: "Short hip turn",
                    detail: "Your hips turn about \(metric.formattedValue) at the top. Tour players turn \(metric.formattedReference).",
                    severity: min(15, Int((TourReferenceRange.hipTurn.lower - turn).rounded())),
                    phase: .top, overlays: [.skeleton, .turnAngles], drill: .drill(.turnInABarrel)))
            } else if turn > TourReferenceRange.hipTurn.upper {
                findings.append(SwingFinding(
                    fault: .overRotatedHips, title: "Hips over-turning",
                    detail: "Your hips turn about \(metric.formattedValue) at the top, past the tour \(metric.formattedReference). That makes it hard to lead the downswing with them.",
                    severity: min(15, Int((turn - TourReferenceRange.hipTurn.upper).rounded())),
                    phase: .top, overlays: [.skeleton, .turnAngles], drill: .drill(.turnInABarrel)))
            }
        } else {
            notes.append("Hips were not tracked at the top, so hip turn was not measured.")
        }

        // Early extension: hip center toward the ball at Impact.
        if let a = hipAtAddress, let b = hipAtImpact {
            let shift = (b.x - a.x) * aspect * ballDirection * inchesPerUnit
            let metric = SwingMetric(kind: .hipShiftTowardBall, value: shift, unit: .inches, phase: .impact, reference: .hipShiftTowardBall)
            metrics.append(metric)
            if shift > earlyExtensionThresholdInches {
                findings.append(SwingFinding(
                    fault: .earlyExtension, title: "Early extension",
                    detail: "Your hips move about \(metric.formattedValue) toward the ball from address to impact. That stands you up and leaves the club no room, which leads to blocks and hooks.",
                    severity: min(30, Int((6 * (shift - 1)).rounded())),
                    phase: .impact, overlays: [.skeleton, .addressLine, .hipShiftArrow], drill: .drill(.wallDrill)))
            }
        } else {
            notes.append("Hips were not tracked at address and impact, so early extension was not measured.")
        }

        // Head vertical travel from Address to Impact.
        let headYs = frames[keyframes.address...keyframes.impact].compactMap { $0.head?.y }
        if headYs.count >= 2, let lo = headYs.min(), let hi = headYs.max(), let startY = addressFrame.head?.y,
           let endY = impactFrame.head?.y {
            let travel = (hi - lo) * inchesPerUnit
            let metric = SwingMetric(kind: .headVerticalTravel, value: travel, unit: .inches, phase: .impact, reference: .headVerticalTravel)
            metrics.append(metric)
            if travel > headTravelThresholdInches {
                let direction = endY < startY ? "rises" : "drops"
                findings.append(SwingFinding(
                    fault: .headMovement, title: "Head moving up and down",
                    detail: "Your head \(direction) and travels about \(metric.formattedValue) between address and impact. Aim for under 2 in.",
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
            metrics: metrics, findings: findings, drills: drills, swingScore: score, overlay: overlay, notes: notes
        )
    }

    /// Turn in degrees from the on-screen width of a joint pair, relative to Address. Nil when a joint is missing.
    static func turnDegrees(_ lead: NormalizedPoint?, _ trail: NormalizedPoint?,
                            baseline: (NormalizedPoint?, NormalizedPoint?), trueWidth: Double, aspect: Double) -> Double? {
        guard let lead, let trail, trueWidth > 0 else { return nil }
        func angle(_ a: NormalizedPoint, _ b: NormalizedPoint) -> Double {
            let seen = abs(a.x - b.x) * aspect
            return asin(min(1, seen / trueWidth)) * 180 / Double.pi
        }
        let top = angle(lead, trail)
        let base: Double
        if let a = baseline.0, let b = baseline.1 { base = angle(a, b) } else { base = 0 }
        return max(0, top - base)
    }
}
