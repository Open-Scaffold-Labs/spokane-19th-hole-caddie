package com.openscaffoldlabs.spokanegolf.core.swing

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.acos
import kotlin.math.asin
import kotlin.math.max
import kotlin.math.min

/**
 * Turns a pose sequence into metrics, ranked findings, drills and a 0..100 swing score.
 *
 * Camera: down-the-line clips (camera behind the golfer, looking along the target line) and face-on clips (camera
 * facing the golfer) both work, with the whole body in view. The view is detected from the Address shoulder width:
 * seen width / estimated true shoulder width >= 0.65 is face-on (shoulders square to the camera), otherwise down the
 * line. A caller may force the view with `cameraViewOverride`.
 *
 * Scale heuristic (shoulder width): an adult's shoulder width is taken as 16 in, and true shoulder width as 0.8 of
 * the in-plane torso length (shoulder center to hip center) at Address. So one torso length is 20 in. Inch figures
 * are estimates good to roughly +/-20% for typical adult builds.
 *
 * Turn angles: down the line, a turned shoulder line shows its signed width as W*sin(turn); the reported turn is
 * |Top - Address| of asin(clamp(signed seen width / W)), so a camera slightly off the target line never clamps the
 * turn to 0. Face on, a turned shoulder line shows W*cos(turn): W is the larger of the torso estimate and the widest
 * the pair is seen anywhere in the clip, turn = acos(min(1, |seen| / W)), and once the pair crosses (its x order flips
 * versus Address) the turn is past 90 and reads 180 - acos(...). Hips use 0.55 of torso length as true hip-joint width.
 *
 * Early extension: the hip center's sideways move toward the ball from Address to Impact. Toward the ball is the
 * side the hands are on at Address.
 */
object SwingBiomechanicsAnalyzer {
    const val referenceShoulderWidthInches = 16.0
    const val shoulderWidthToTorsoRatio = 0.80
    const val hipWidthToTorsoRatio = 0.55

    /** Hip move toward the ball above this, in inches, counts as early extension. */
    const val earlyExtensionThresholdInches = 2.0

    /** Head travel above this, in inches, is flagged. */
    const val headTravelThresholdInches = 2.5

    /** Tempo outside this band is flagged (the coaching band shown on screen is 2.7 to 3.3). */
    val tempoFlagBand: ClosedFloatingPointRange<Double> = 2.5..3.5

    /** The wall cue sits this far behind the hip center at Address. */
    const val wallOffsetInches = 4.0

    /** Address seen shoulder width / estimated true shoulder width at or above this means a face-on clip. */
    const val faceOnWidthRatio = 0.65

    private const val RAD_TO_DEG = 180 / PI

    /** Detects the camera view from the Address shoulder width. Down the line when shoulders are missing. */
    fun detectCameraView(address: SwingPoseFrame, trueShoulderWidth: Double, aspect: Double): SwingCameraView {
        val l = address.leftShoulder
        val r = address.rightShoulder
        if (l == null || r == null || trueShoulderWidth <= 0) return SwingCameraView.DOWN_THE_LINE
        val seen = abs(l.x - r.x) * aspect
        return if (seen / trueShoulderWidth >= faceOnWidthRatio) SwingCameraView.FACE_ON else SwingCameraView.DOWN_THE_LINE
    }

    @Throws(SwingAnalysisError::class)
    fun analyze(capture: SwingCapture, cameraViewOverride: SwingCameraView? = null): SwingAnalysisReport {
        val aspect = capture.aspectRatio
        // A left/right swap in a few frames would flip a 40 degree turn to 140, so put swapped pairs back first.
        val swapGuard = SwingJointSwapGuard.corrected(capture.frames, aspect)
        val frames = swapGuard.frames
        val keyframes = SwingKeyframeDetector.detect(frames, aspect)
        val track = SwingKeyframeDetector.handTrack(frames, aspect)

        val addressFrame = frames[keyframes.address]
        val topFrame = frames[keyframes.top]
        val impactFrame = frames[keyframes.impact]

        val torso = SwingKeyframeDetector.torsoLength(addressFrame, aspect)
        if (torso == null || torso <= 0.01) throw SwingAnalysisError.BodyNotTracked
        val trueShoulderWidth = torso * shoulderWidthToTorsoRatio
        val trueHipWidth = torso * hipWidthToTorsoRatio
        val inchesPerUnit = referenceShoulderWidthInches / trueShoulderWidth
        val cameraView = cameraViewOverride ?: detectCameraView(addressFrame, trueShoulderWidth, aspect)

        fun maxSeen(a: (SwingPoseFrame) -> NormalizedPoint?, b: (SwingPoseFrame) -> NormalizedPoint?): Double =
            frames.mapNotNull { frame ->
                val p = a(frame)
                val q = b(frame)
                if (p == null || q == null) null else abs(p.x - q.x) * aspect
            }.maxOrNull() ?: 0.0

        val maxSeenShoulderWidth = maxSeen({ it.leftShoulder }, { it.rightShoulder })
        val maxSeenHipWidth = maxSeen({ it.leftHip }, { it.rightHip })

        val hipAtAddress = addressFrame.hipCenter
        val hipAtImpact = impactFrame.hipCenter
        val handsAtAddress = track[keyframes.address]
        val ballDirection: Double =
            if (hipAtAddress == null) 1.0 else if (handsAtAddress.x - hipAtAddress.x * aspect >= 0) 1.0 else -1.0

        val metrics = mutableListOf<SwingMetric>()
        val findings = mutableListOf<SwingFinding>()
        val notes = mutableListOf<String>()
        swapGuard.note?.let { notes.add(it) }

        // Shoulder turn at Top.
        var shoulderTurn: Double? = null
        val sTurn = turnDegrees(
            topFrame.leftShoulder, topFrame.rightShoulder,
            baseline = addressFrame.leftShoulder to addressFrame.rightShoulder,
            trueWidth = trueShoulderWidth, maxSeenWidth = maxSeenShoulderWidth, view = cameraView, aspect = aspect,
        )
        if (sTurn != null) {
            shoulderTurn = sTurn
            val metric = SwingMetric(SwingMetricKind.SHOULDER_TURN_AT_TOP, sTurn, SwingMetricUnit.DEGREES, SwingKeyframePhase.TOP, CoachingReferenceRange.shoulderTurn)
            metrics.add(metric)
            if (sTurn < CoachingReferenceRange.shoulderTurn.lower) {
                findings.add(SwingFinding(
                    fault = SwingFaultKind.SHORT_SHOULDER_TURN, title = "Short shoulder turn",
                    detail = "Your shoulders turn about ${metric.formattedValue} at the top. The coaching range is ${metric.formattedReference}.",
                    severity = min(20, roundedInt(CoachingReferenceRange.shoulderTurn.lower - sTurn)),
                    phase = SwingKeyframePhase.TOP, overlays = listOf(SwingOverlayKind.SKELETON, SwingOverlayKind.TURN_ANGLES),
                    drill = SwingDrill.of(SwingDrillKind.TURN_IN_A_BARREL)))
            } else if (sTurn > CoachingReferenceRange.shoulderTurn.upper) {
                findings.add(SwingFinding(
                    fault = SwingFaultKind.OVER_ROTATED_SHOULDERS, title = "Shoulders over-turning",
                    detail = "Your shoulders turn about ${metric.formattedValue} at the top, past the coaching range of ${metric.formattedReference}.",
                    severity = min(15, roundedInt(sTurn - CoachingReferenceRange.shoulderTurn.upper)),
                    phase = SwingKeyframePhase.TOP, overlays = listOf(SwingOverlayKind.SKELETON, SwingOverlayKind.TURN_ANGLES),
                    drill = SwingDrill.of(SwingDrillKind.TURN_IN_A_BARREL)))
            }
        } else {
            notes.add("Shoulders were not tracked at the top, so shoulder turn was not measured.")
        }

        // Hip turn at Top.
        var hipTurn: Double? = null
        val hTurn = turnDegrees(
            topFrame.leftHip, topFrame.rightHip,
            baseline = addressFrame.leftHip to addressFrame.rightHip,
            trueWidth = trueHipWidth, maxSeenWidth = maxSeenHipWidth, view = cameraView, aspect = aspect,
        )
        if (hTurn != null) {
            hipTurn = hTurn
            val metric = SwingMetric(SwingMetricKind.HIP_TURN_AT_TOP, hTurn, SwingMetricUnit.DEGREES, SwingKeyframePhase.TOP, CoachingReferenceRange.hipTurn)
            metrics.add(metric)
            if (hTurn < CoachingReferenceRange.hipTurn.lower) {
                findings.add(SwingFinding(
                    fault = SwingFaultKind.SHORT_HIP_TURN, title = "Short hip turn",
                    detail = "Your hips turn about ${metric.formattedValue} at the top. The coaching range is ${metric.formattedReference}.",
                    severity = min(15, roundedInt(CoachingReferenceRange.hipTurn.lower - hTurn)),
                    phase = SwingKeyframePhase.TOP, overlays = listOf(SwingOverlayKind.SKELETON, SwingOverlayKind.TURN_ANGLES),
                    drill = SwingDrill.of(SwingDrillKind.TURN_IN_A_BARREL)))
            } else if (hTurn > CoachingReferenceRange.hipTurn.upper) {
                findings.add(SwingFinding(
                    fault = SwingFaultKind.OVER_ROTATED_HIPS, title = "Hips over-turning",
                    detail = "Your hips turn about ${metric.formattedValue} at the top, past the coaching range of ${metric.formattedReference}. That makes it hard to lead the downswing with them.",
                    severity = min(15, roundedInt(hTurn - CoachingReferenceRange.hipTurn.upper)),
                    phase = SwingKeyframePhase.TOP, overlays = listOf(SwingOverlayKind.SKELETON, SwingOverlayKind.TURN_ANGLES),
                    drill = SwingDrill.of(SwingDrillKind.TURN_IN_A_BARREL)))
            }
        } else {
            notes.add("Hips were not tracked at the top, so hip turn was not measured.")
        }

        // Early extension: hip center toward the ball at Impact.
        if (hipAtAddress != null && hipAtImpact != null) {
            val shift = (hipAtImpact.x - hipAtAddress.x) * aspect * ballDirection * inchesPerUnit
            val metric = SwingMetric(SwingMetricKind.HIP_SHIFT_TOWARD_BALL, shift, SwingMetricUnit.INCHES, SwingKeyframePhase.IMPACT, CoachingReferenceRange.hipShiftTowardBall)
            metrics.add(metric)
            if (shift > earlyExtensionThresholdInches) {
                findings.add(SwingFinding(
                    fault = SwingFaultKind.EARLY_EXTENSION, title = "Early extension",
                    detail = "Your hips move about ${metric.formattedValue} toward the ball from address to impact. That stands you up and leaves the club no room, which leads to blocks and hooks.",
                    severity = min(30, roundedInt(6 * (shift - 1))),
                    phase = SwingKeyframePhase.IMPACT,
                    overlays = listOf(SwingOverlayKind.SKELETON, SwingOverlayKind.ADDRESS_LINE, SwingOverlayKind.HIP_SHIFT_ARROW),
                    drill = SwingDrill.of(SwingDrillKind.WALL_DRILL)))
            }
        } else {
            notes.add("Hips were not tracked at address and impact, so early extension was not measured.")
        }

        // Head vertical travel from Address to Impact.
        val headYs = frames.subList(keyframes.address, keyframes.impact + 1).mapNotNull { it.head?.y }
        val lo = headYs.minOrNull()
        val hi = headYs.maxOrNull()
        val startY = addressFrame.head?.y
        val endY = impactFrame.head?.y
        if (headYs.size >= 2 && lo != null && hi != null && startY != null && endY != null) {
            val travel = (hi - lo) * inchesPerUnit
            val metric = SwingMetric(SwingMetricKind.HEAD_VERTICAL_TRAVEL, travel, SwingMetricUnit.INCHES, SwingKeyframePhase.IMPACT, CoachingReferenceRange.headVerticalTravel)
            metrics.add(metric)
            if (travel > headTravelThresholdInches) {
                val direction = if (endY < startY) "rises" else "drops"
                findings.add(SwingFinding(
                    fault = SwingFaultKind.HEAD_MOVEMENT, title = "Head moving up and down",
                    detail = "Your head $direction and travels about ${metric.formattedValue} between address and impact. Aim for under 2 in.",
                    severity = min(15, roundedInt(4 * (travel - 1.5))),
                    phase = SwingKeyframePhase.IMPACT, overlays = listOf(SwingOverlayKind.SKELETON),
                    drill = SwingDrill.of(SwingDrillKind.STEADY_HEAD)))
            }
        } else {
            notes.add("Your head was not tracked from address to impact, so head movement was not measured.")
        }

        // Tempo.
        val backswing = frames[keyframes.top].timestamp - frames[keyframes.address].timestamp
        val downswing = frames[keyframes.impact].timestamp - frames[keyframes.top].timestamp
        if (backswing > 0 && downswing > 0) {
            val ratio = backswing / downswing
            val metric = SwingMetric(SwingMetricKind.TEMPO_RATIO, ratio, SwingMetricUnit.RATIO, SwingKeyframePhase.TOP, CoachingReferenceRange.tempo)
            metrics.add(metric)
            if (ratio < tempoFlagBand.start) {
                findings.add(SwingFinding(
                    fault = SwingFaultKind.QUICK_TEMPO, title = "Quick from the top",
                    detail = "Your tempo is ${metric.formattedValue}. The coaching target is close to 3:1; a quicker ratio usually means rushing the transition.",
                    severity = min(15, roundedInt(10 * (3 - ratio))),
                    phase = SwingKeyframePhase.TOP, overlays = listOf(SwingOverlayKind.SKELETON, SwingOverlayKind.HAND_PATH),
                    drill = SwingDrill.of(SwingDrillKind.TEMPO_THREE_TO_ONE)))
            } else if (ratio > tempoFlagBand.endInclusive) {
                findings.add(SwingFinding(
                    fault = SwingFaultKind.SLOW_TEMPO, title = "Slow, long backswing",
                    detail = "Your tempo is ${metric.formattedValue}. The coaching target is close to 3:1; a longer ratio often means a stall at the top.",
                    severity = min(15, roundedInt(10 * (ratio - 3))),
                    phase = SwingKeyframePhase.TOP, overlays = listOf(SwingOverlayKind.SKELETON, SwingOverlayKind.HAND_PATH),
                    drill = SwingDrill.of(SwingDrillKind.TEMPO_THREE_TO_ONE)))
            }
        } else {
            notes.add("Frame times were missing, so tempo was not measured.")
        }

        val ranked = findings.sortedWith(compareByDescending<SwingFinding> { it.severity }.thenBy { it.fault.ordinal })
        val drills = mutableListOf<SwingDrill>()
        for (finding in ranked) {
            if (drills.none { it.kind == finding.drill.kind }) drills.add(finding.drill)
        }
        val score = max(0, min(100, 100 - ranked.sumOf { it.severity }))

        val addressLineX = hipAtAddress?.x
        val wallLineX = addressLineX?.let { x ->
            val offset = wallOffsetInches / inchesPerUnit / aspect
            min(1.0, max(0.0, x - ballDirection * offset))
        }
        val handPath = track.subList(keyframes.address, keyframes.finish + 1).map { NormalizedPoint(it.x / aspect, it.y) }
        val swingPlane = SwingOverlayMath.swingPlane(cameraView, frames[keyframes.address])
        val overlay = SwingOverlayGeometry(
            addressLineX = addressLineX, wallLineX = wallLineX,
            hipCenterAtAddress = hipAtAddress, hipCenterAtImpact = hipAtImpact,
            handPath = handPath, ballDirection = ballDirection,
            shoulderTurnDegrees = shoulderTurn, hipTurnDegrees = hipTurn,
            swingPlane = swingPlane,
        )

        return SwingAnalysisReport(
            isSampleData = capture.isSampleData, frameCount = frames.size, keyframes = keyframes,
            metrics = metrics, findings = ranked, drills = drills, swingScore = score, overlay = overlay, notes = notes,
            cameraView = cameraView,
        )
    }

    /**
     * Turn in degrees from the on-screen width of a joint pair, relative to Address. Null when a joint is missing.
     * [lead]/[trail] and the baseline pair must be passed in the same joint order (left, right) so the sign is stable.
     */
    internal fun turnDegrees(
        lead: NormalizedPoint?, trail: NormalizedPoint?,
        baseline: Pair<NormalizedPoint?, NormalizedPoint?>, trueWidth: Double,
        maxSeenWidth: Double = 0.0, view: SwingCameraView = SwingCameraView.DOWN_THE_LINE,
        aspect: Double,
    ): Double? {
        if (lead == null || trail == null || trueWidth <= 0) return null
        val baseA = baseline.first
        val baseB = baseline.second
        when (view) {
            SwingCameraView.DOWN_THE_LINE -> {
                fun signedAngle(a: NormalizedPoint, b: NormalizedPoint): Double {
                    val signedSeen = (a.x - b.x) * aspect
                    return asin(min(1.0, max(-1.0, signedSeen / trueWidth))) * RAD_TO_DEG
                }
                val top = signedAngle(lead, trail)
                val base = if (baseA != null && baseB != null) signedAngle(baseA, baseB) else 0.0
                return abs(top - base)
            }
            SwingCameraView.FACE_ON -> {
                val width = max(trueWidth, maxSeenWidth)
                if (width <= 0) return null
                val baseSign = if (baseA != null && baseB != null) {
                    if (baseA.x - baseB.x >= 0) 1.0 else -1.0
                } else {
                    if (lead.x - trail.x >= 0) 1.0 else -1.0
                }
                fun angle(a: NormalizedPoint, b: NormalizedPoint): Double {
                    val signedSeen = (a.x - b.x) * aspect * baseSign
                    val unsigned = acos(min(1.0, abs(signedSeen) / width)) * RAD_TO_DEG
                    // The pair crossed (x order flipped versus Address): the line has turned past 90 degrees.
                    return if (signedSeen < 0) 180 - unsigned else unsigned
                }
                val top = angle(lead, trail)
                val base = if (baseA != null && baseB != null) angle(baseA, baseB) else 0.0
                return abs(top - base)
            }
        }
    }
}
