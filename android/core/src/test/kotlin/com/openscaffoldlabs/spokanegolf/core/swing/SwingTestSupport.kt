package com.openscaffoldlabs.spokanegolf.core.swing

import kotlin.math.PI
import kotlin.math.asin
import kotlin.math.max
import kotlin.math.min

/** Shared builders for the camera-view and joint-swap tests: re-render a sample swing's shoulder and hip pairs. */
internal object SwingTestSupport {
    const val aspect = SampleSwingSequence.aspectRatio
    val shoulderWidth: Double get() = SampleSwingSequence.torsoLength * SwingBiomechanicsAnalyzer.shoulderWidthToTorsoRatio
    val hipWidth: Double get() = SampleSwingSequence.torsoLength * SwingBiomechanicsAnalyzer.hipWidthToTorsoRatio

    /** The modelled turn (degrees) of a joint pair in a down-the-line sample frame, recovered from its signed width. */
    fun modelTurn(a: NormalizedPoint, b: NormalizedPoint, width: Double): Double =
        asin(min(1.0, max(-1.0, (a.x - b.x) * aspect / width))) * 180 / PI

    /** `render(turnDegrees, width)` gives the signed on-screen width (height units). */
    fun rerender(
        settings: SampleSwingSequence.Settings,
        widthScale: Double = 1.0,
        render: (Double, Double) -> Double,
    ): SwingCapture {
        val base = SampleSwingSequence.capture(settings)
        val frames = base.frames.map { frame ->
            val joints = frame.joints.toMutableMap()
            fun redo(l: SwingJoint, r: SwingJoint, width: Double) {
                val a = joints[l] ?: return
                val b = joints[r] ?: return
                val turn = modelTurn(a, b, width)
                val cx = (a.x + b.x) / 2
                val cy = (a.y + b.y) / 2
                val half = render(turn, width * widthScale) / 2 / aspect
                joints[l] = NormalizedPoint(cx + half, if (a.y == b.y) cy else a.y)
                joints[r] = NormalizedPoint(cx - half, if (a.y == b.y) cy else b.y)
            }
            redo(SwingJoint.LEFT_SHOULDER, SwingJoint.RIGHT_SHOULDER, shoulderWidth)
            redo(SwingJoint.LEFT_HIP, SwingJoint.RIGHT_HIP, hipWidth)
            SwingPoseFrame(frame.timestamp, joints)
        }
        return SwingCapture(frames, aspect, isSampleData = false)
    }

    fun faceOn(settings: SampleSwingSequence.Settings, widthScale: Double = 1.1): SwingCapture =
        rerender(settings, widthScale) { turn, width -> width * kotlin.math.cos(turn * PI / 180) }

    fun offAxis(settings: SampleSwingSequence.Settings, degrees: Double): SwingCapture =
        rerender(settings) { turn, width -> width * kotlin.math.sin((turn + degrees) * PI / 180) }
}
