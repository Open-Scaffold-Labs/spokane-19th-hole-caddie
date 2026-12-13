package com.openscaffoldlabs.spokanegolf.core.swing

import kotlin.math.PI
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * A built-in, deterministic down-the-line pose sequence for previews, screenshots and tests. It is generated from
 * a simple 3D body model projected the way the analyzer reads it, so the measured numbers match the settings below.
 * Always flagged isSampleData; the screen must show [label] next to it.
 */
object SampleSwingSequence {
    const val label = "Sample swing — import a video clip to analyze your own swing"

    enum class Style {
        /** Ideal-form: full turn, quiet hips and head, 3:1 tempo. */
        CLEAN,

        /** Early extension (about 4.5 in), short turn, rising head, quick tempo. */
        EARLY_EXTENSION,
    }

    data class Settings(
        val shoulderTurnAtTop: Double,
        val hipTurnAtTop: Double,
        val hipShiftTowardBallInches: Double,
        val headRiseInches: Double,
        val backswingSeconds: Double,
        val downswingSeconds: Double,
    ) {
        companion object {
            val clean = Settings(
                shoulderTurnAtTop = 90.0, hipTurnAtTop = 47.0, hipShiftTowardBallInches = 0.5,
                headRiseInches = 0.4, backswingSeconds = 0.78, downswingSeconds = 0.26,
            )
            val earlyExtension = Settings(
                shoulderTurnAtTop = 72.0, hipTurnAtTop = 36.0, hipShiftTowardBallInches = 4.5,
                headRiseInches = 3.0, backswingSeconds = 0.70, downswingSeconds = 0.30,
            )
        }
    }

    const val framesPerSecond = 30.0

    /** Portrait 9:16 phone clip. */
    const val aspectRatio = 0.5625

    /** The sample shown on screen before any clip is imported. */
    val preview: SwingCapture get() = capture(Style.EARLY_EXTENSION)

    fun capture(style: Style): SwingCapture = when (style) {
        Style.CLEAN -> capture(Settings.clean)
        Style.EARLY_EXTENSION -> capture(Settings.earlyExtension)
    }

    private data class P(val x: Double, val y: Double)

    // Model geometry in height units (x already multiplied by the aspect ratio). The ball is toward +x.
    private val hip0 = P(0.24, 0.62)
    private val shoulderOffsetAtAddress = P(0.08, -0.20)

    internal val torsoLength: Double
        get() = sqrt(shoulderOffsetAtAddress.x * shoulderOffsetAtAddress.x + shoulderOffsetAtAddress.y * shoulderOffsetAtAddress.y)

    fun capture(settings: Settings): SwingCapture {
        val s = settings
        val shoulderWidth = torsoLength * SwingBiomechanicsAnalyzer.shoulderWidthToTorsoRatio
        val hipWidth = torsoLength * SwingBiomechanicsAnalyzer.hipWidthToTorsoRatio
        val inchesPerUnit = SwingBiomechanicsAnalyzer.referenceShoulderWidthInches / shoulderWidth
        val shift = s.hipShiftTowardBallInches / inchesPerUnit
        val headRise = s.headRiseInches / inchesPerUnit

        val addressEnd = 0.40
        val topTime = addressEnd + s.backswingSeconds
        val impactTime = topTime + s.downswingSeconds
        val finishTime = impactTime + 0.40
        val endTime = finishTime + 0.40

        val handsAddress = P(hip0.x + 0.12, hip0.y + 0.11)
        val fullTop = P(hip0.x + 0.0, hip0.y - 0.30)
        val reach = min(1.0, s.shoulderTurnAtTop / 90)
        val handsTop = P(
            handsAddress.x + (fullTop.x - handsAddress.x) * reach,
            handsAddress.y + (fullTop.y - handsAddress.y) * reach,
        )
        val handsImpact = P(handsAddress.x + 0.005 + shift * 0.5, handsAddress.y)
        val handsFinish = P(hip0.x - 0.06, hip0.y - 0.30)

        val impactShoulderTurn = -20.0
        val finishShoulderTurn = -95.0
        val impactHipTurn = -35.0
        val finishHipTurn = -80.0

        val frames = mutableListOf<SwingPoseFrame>()
        val count = roundedInt(endTime * framesPerSecond)
        for (index in 0..count) {
            val t = index.toDouble() / framesPerSecond
            var shoulderTurn = 0.0
            var hipTurn = 0.0
            var e = 0.0
            var rise = 0.0
            var upright = 0.0
            var hands = handsAddress
            if (t <= addressEnd) {
                // Still at address.
            } else if (t <= topTime) {
                val u = smoothstep((t - addressEnd) / s.backswingSeconds)
                shoulderTurn = s.shoulderTurnAtTop * u
                hipTurn = s.hipTurnAtTop * u
                hands = arc(handsAddress, handsTop, u, bulgeX = -0.05, bulgeY = 0.0)
            } else if (t <= impactTime) {
                val u = ((t - topTime) / s.downswingSeconds).pow(2)
                shoulderTurn = s.shoulderTurnAtTop + (impactShoulderTurn - s.shoulderTurnAtTop) * u
                hipTurn = s.hipTurnAtTop + (impactHipTurn - s.hipTurnAtTop) * u
                e = shift * u
                rise = headRise * u
                hands = arc(handsTop, handsImpact, u, bulgeX = -0.03, bulgeY = 0.0)
            } else {
                val u = if (t <= finishTime) 1 - (1 - (t - impactTime) / (finishTime - impactTime)).pow(2) else 1.0
                shoulderTurn = impactShoulderTurn + (finishShoulderTurn - impactShoulderTurn) * u
                hipTurn = impactHipTurn + (finishHipTurn - impactHipTurn) * u
                e = shift
                rise = headRise
                upright = u
                hands = arc(handsImpact, handsFinish, u, bulgeX = 0.06, bulgeY = 0.0)
            }

            val hipCenter = P(hip0.x + e, hip0.y)
            val lean = shoulderOffsetAtAddress.x * (1 - upright) - 0.5 * e
            val shoulderCenter = P(hipCenter.x + lean, hipCenter.y + shoulderOffsetAtAddress.y - 0.015 * upright)
            val sinS = sin(shoulderTurn * PI / 180)
            val sinH = sin(hipTurn * PI / 180)
            val leftShoulder = P(shoulderCenter.x + shoulderWidth / 2 * sinS, shoulderCenter.y + 0.02 * sinS)
            val rightShoulder = P(shoulderCenter.x - shoulderWidth / 2 * sinS, shoulderCenter.y - 0.02 * sinS)
            val leftHip = P(hipCenter.x + hipWidth / 2 * sinH, hipCenter.y + 0.005 * sinH)
            val rightHip = P(hipCenter.x - hipWidth / 2 * sinH, hipCenter.y - 0.005 * sinH)
            val leftWrist = P(hands.x + 0.005, hands.y)
            val rightWrist = P(hands.x - 0.005, hands.y - 0.01)
            val leftElbow = P((leftShoulder.x + leftWrist.x) / 2 + 0.02, (leftShoulder.y + leftWrist.y) / 2 + 0.01)
            val rightElbow = P((rightShoulder.x + rightWrist.x) / 2 - 0.02, (rightShoulder.y + rightWrist.y) / 2 + 0.01)
            val nose = P(hip0.x + 0.15 - 0.09 * upright, hip0.y - 0.27 - rise - 0.02 * upright)
            val leftKnee = P(hip0.x + 0.06 + 0.3 * e, hip0.y + 0.13)
            val rightKnee = P(hip0.x + 0.045 + 0.3 * e, hip0.y + 0.13)
            val leftAnkle = P(hip0.x + 0.025, hip0.y + 0.27)
            val rightAnkle = P(hip0.x + 0.015, hip0.y + 0.27)

            fun p(v: P) = NormalizedPoint(v.x / aspectRatio, v.y)
            frames.add(SwingPoseFrame(t, mapOf(
                SwingJoint.NOSE to p(nose),
                SwingJoint.LEFT_SHOULDER to p(leftShoulder), SwingJoint.RIGHT_SHOULDER to p(rightShoulder),
                SwingJoint.LEFT_ELBOW to p(leftElbow), SwingJoint.RIGHT_ELBOW to p(rightElbow),
                SwingJoint.LEFT_WRIST to p(leftWrist), SwingJoint.RIGHT_WRIST to p(rightWrist),
                SwingJoint.LEFT_HIP to p(leftHip), SwingJoint.RIGHT_HIP to p(rightHip),
                SwingJoint.LEFT_KNEE to p(leftKnee), SwingJoint.RIGHT_KNEE to p(rightKnee),
                SwingJoint.LEFT_ANKLE to p(leftAnkle), SwingJoint.RIGHT_ANKLE to p(rightAnkle),
            )))
        }
        return SwingCapture(frames, aspectRatio, isSampleData = true)
    }

    private fun smoothstep(u: Double): Double {
        val c = min(1.0, max(0.0, u))
        return c * c * (3 - 2 * c)
    }

    private fun arc(a: P, b: P, u: Double, bulgeX: Double, bulgeY: Double): P {
        val s = sin(PI * u)
        return P(a.x + (b.x - a.x) * u + bulgeX * s, a.y + (b.y - a.y) * u + bulgeY * s)
    }
}
