package com.openscaffoldlabs.spokanegolf.core.swing

import kotlinx.serialization.Serializable
import java.math.BigDecimal
import java.math.RoundingMode
import kotlin.math.floor

// Swing Coach domain models. Pure Kotlin so the engine runs and is tested on the JVM with no Android types.
//
// Coordinate convention: every joint is a normalized image point, 0..1 on both axes, with the origin at the top-left
// of the upright video frame and y growing downward. MediaPipe already reports landmarks this way (see
// MediaPipeLandmarkMapping), so no flip is needed. Because the axes are normalized separately, distances are only
// meaningful after x is multiplied by the frame aspect ratio (width / height); the analyzer does that.

/** A normalized image point (0..1, origin top-left, y down). */
@Serializable
data class NormalizedPoint(val x: Double, val y: Double) {
    internal val isFinite: Boolean get() = x.isFinite() && y.isFinite()
}

/** The body joints the Swing Coach reads. Left and right are the golfer's own left and right. */
enum class SwingJoint {
    NOSE,
    LEFT_SHOULDER, RIGHT_SHOULDER,
    LEFT_ELBOW, RIGHT_ELBOW,
    LEFT_WRIST, RIGHT_WRIST,
    LEFT_HIP, RIGHT_HIP,
    LEFT_KNEE, RIGHT_KNEE,
    LEFT_ANKLE, RIGHT_ANKLE;

    companion object {
        /** Pairs drawn as the skeleton. */
        val skeletonBones: List<Pair<SwingJoint, SwingJoint>> = listOf(
            LEFT_SHOULDER to RIGHT_SHOULDER,
            LEFT_SHOULDER to LEFT_ELBOW, LEFT_ELBOW to LEFT_WRIST,
            RIGHT_SHOULDER to RIGHT_ELBOW, RIGHT_ELBOW to RIGHT_WRIST,
            LEFT_SHOULDER to LEFT_HIP, RIGHT_SHOULDER to RIGHT_HIP,
            LEFT_HIP to RIGHT_HIP,
            LEFT_HIP to LEFT_KNEE, LEFT_KNEE to LEFT_ANKLE,
            RIGHT_HIP to RIGHT_KNEE, RIGHT_KNEE to RIGHT_ANKLE,
        )
    }
}

/** Which hand leads the golfer's grip. Carried for the screen; the analyzer finds the ball side from the hands. */
enum class SwingHandedness { RIGHT, LEFT }

/**
 * One sampled video frame: its time and whichever joints were tracked. Missing joints are simply absent.
 * Points outside 0..1 are clamped; non-finite points are dropped as untracked.
 */
class SwingPoseFrame(val timestamp: Double, joints: Map<SwingJoint, NormalizedPoint>) {
    val joints: Map<SwingJoint, NormalizedPoint> = joints
        .filterValues { it.isFinite }
        .mapValues { (_, p) -> NormalizedPoint(p.x.coerceIn(0.0, 1.0), p.y.coerceIn(0.0, 1.0)) }

    operator fun get(joint: SwingJoint): NormalizedPoint? = joints[joint]

    val head: NormalizedPoint? get() = joints[SwingJoint.NOSE]
    val leftShoulder: NormalizedPoint? get() = joints[SwingJoint.LEFT_SHOULDER]
    val rightShoulder: NormalizedPoint? get() = joints[SwingJoint.RIGHT_SHOULDER]
    val leftElbow: NormalizedPoint? get() = joints[SwingJoint.LEFT_ELBOW]
    val rightElbow: NormalizedPoint? get() = joints[SwingJoint.RIGHT_ELBOW]
    val leftWrist: NormalizedPoint? get() = joints[SwingJoint.LEFT_WRIST]
    val rightWrist: NormalizedPoint? get() = joints[SwingJoint.RIGHT_WRIST]
    val leftHip: NormalizedPoint? get() = joints[SwingJoint.LEFT_HIP]
    val rightHip: NormalizedPoint? get() = joints[SwingJoint.RIGHT_HIP]
    val leftKnee: NormalizedPoint? get() = joints[SwingJoint.LEFT_KNEE]
    val rightKnee: NormalizedPoint? get() = joints[SwingJoint.RIGHT_KNEE]
    val leftAnkle: NormalizedPoint? get() = joints[SwingJoint.LEFT_ANKLE]
    val rightAnkle: NormalizedPoint? get() = joints[SwingJoint.RIGHT_ANKLE]

    /** Midpoint of both wrists, or the one wrist that was tracked. */
    val hands: NormalizedPoint? get() = midpoint(leftWrist, rightWrist, allowSingle = true)

    /** Midpoint of both hips. Needs both. */
    val hipCenter: NormalizedPoint? get() = midpoint(leftHip, rightHip, allowSingle = false)

    /** Midpoint of both shoulders. Needs both. */
    val shoulderCenter: NormalizedPoint? get() = midpoint(leftShoulder, rightShoulder, allowSingle = false)

    override fun equals(other: Any?): Boolean =
        other is SwingPoseFrame && timestamp == other.timestamp && joints == other.joints

    override fun hashCode(): Int = 31 * timestamp.hashCode() + joints.hashCode()

    override fun toString(): String = "SwingPoseFrame(timestamp=$timestamp, joints=$joints)"

    internal companion object {
        fun midpoint(a: NormalizedPoint?, b: NormalizedPoint?, allowSingle: Boolean): NormalizedPoint? = when {
            a != null && b != null -> NormalizedPoint((a.x + b.x) / 2, (a.y + b.y) / 2)
            a != null -> if (allowSingle) a else null
            b != null -> if (allowSingle) b else null
            else -> null
        }
    }
}

/** A pose sequence plus the frame shape it came from. Frames are sorted by time; a bad aspect ratio becomes 1. */
class SwingCapture(
    frames: List<SwingPoseFrame>, aspectRatio: Double, val isSampleData: Boolean,
    val studioScene: StudioScene? = null,
) {
    val frames: List<SwingPoseFrame> = frames.sortedBy { it.timestamp }

    /** Upright frame width divided by height (a portrait 9:16 clip is 0.5625). */
    val aspectRatio: Double = if (aspectRatio.isFinite() && aspectRatio > 0) aspectRatio else 1.0

    override fun equals(other: Any?): Boolean = other is SwingCapture && frames == other.frames && studioScene == other.studioScene &&
        aspectRatio == other.aspectRatio && isSampleData == other.isSampleData

    override fun hashCode(): Int = (frames.hashCode() * 31 + aspectRatio.hashCode()) * 31 + isSampleData.hashCode()
}

/** The four checkpoints of a swing, in order. */
@Serializable
enum class SwingKeyframePhase(val title: String) {
    ADDRESS("Address"), TOP("Top"), IMPACT("Impact"), FINISH("Finish")
}

/** Frame indices of the four checkpoints, always strictly increasing. */
@Serializable
data class SwingKeyframes(val address: Int, val top: Int, val impact: Int, val finish: Int) {
    fun index(phase: SwingKeyframePhase): Int = when (phase) {
        SwingKeyframePhase.ADDRESS -> address
        SwingKeyframePhase.TOP -> top
        SwingKeyframePhase.IMPACT -> impact
        SwingKeyframePhase.FINISH -> finish
    }

    val isStrictlyOrdered: Boolean get() = address < top && top < impact && impact < finish
}

/** How Swing Coach numbers should be read. They come from one phone camera, so they are 2D estimates. */
object SwingMeasurementNotes {
    const val estimateLabel = "2D camera estimate"

    /** Short source note for the comparison bands shown next to each metric. */
    const val benchmarkNote = "Comparison bands are coaching benchmarks, not a measured dataset: turn ranges follow commonly taught down-the-line targets, tempo uses the widely published 3:1 backswing-to-downswing ratio, and hip and head targets are coaching tolerances. Angles assume a 16 in shoulder width and are estimated from a single 2D camera view."
}

/** A reference band a metric is compared against. */
@Serializable
data class CoachingReferenceRange(val lower: Double, val upper: Double, val label: String) {
    fun contains(value: Double): Boolean = value >= lower && value <= upper

    companion object {
        /** Shoulder turn at the top of the backswing, degrees. */
        val shoulderTurn = CoachingReferenceRange(85.0, 105.0, "Coaching range")

        /** Hip turn at the top of the backswing, degrees. */
        val hipTurn = CoachingReferenceRange(40.0, 55.0, "Coaching range")

        /** Backswing time divided by downswing time. The widely taught target is about 3.0 to 1. */
        val tempo = CoachingReferenceRange(2.7, 3.3, "Coaching range")

        /** Hip movement toward the ball between Address and Impact, inches. More than this is early extension. */
        val hipShiftTowardBall = CoachingReferenceRange(-2.0, 2.0, "Target")

        /** Head travel up or down between Address and Impact, inches. */
        val headVerticalTravel = CoachingReferenceRange(0.0, 2.0, "Target")
    }
}

@Serializable
enum class SwingMetricKind(val title: String) {
    SHOULDER_TURN_AT_TOP("Shoulder turn at top"),
    HIP_TURN_AT_TOP("Hip turn at top"),
    HIP_SHIFT_TOWARD_BALL("Hip shift toward ball at impact"),
    HEAD_VERTICAL_TRAVEL("Head travel, address to impact"),
    TEMPO_RATIO("Tempo, backswing to downswing"),
}

@Serializable
enum class SwingMetricUnit { DEGREES, INCHES, RATIO }

@Serializable
enum class SwingMetricStatus { IN_RANGE, BELOW, ABOVE }

@Serializable
data class SwingMetric(
    val kind: SwingMetricKind,
    val value: Double,
    val unit: SwingMetricUnit,
    val phase: SwingKeyframePhase,
    val reference: CoachingReferenceRange,
) {
    val status: SwingMetricStatus
        get() = when {
            value < reference.lower -> SwingMetricStatus.BELOW
            value > reference.upper -> SwingMetricStatus.ABOVE
            else -> SwingMetricStatus.IN_RANGE
        }

    /** For example "72°", "4.5 in" or "2.4:1". */
    val formattedValue: String get() = format(value, unit)
    val formattedReference: String
        get() = if (unit == SwingMetricUnit.RATIO) {
            "${format(reference.lower, unit, suffix = false)}–${format(reference.upper, unit, suffix = false)} to 1"
        } else {
            "${format(reference.lower, unit, suffix = false)}–${format(reference.upper, unit)}"
        }

    internal companion object {
        fun format(value: Double, unit: SwingMetricUnit, suffix: Boolean = true): String = when (unit) {
            SwingMetricUnit.DEGREES -> roundedInt(value).toString() + if (suffix) "°" else ""
            SwingMetricUnit.INCHES -> oneDecimal(value) + if (suffix) " in" else ""
            SwingMetricUnit.RATIO -> oneDecimal(value) + if (suffix) ":1" else ""
        }
    }
}

/** Rounds half away from zero, like Swift's `rounded()`. */
internal fun roundedInt(value: Double): Int = (if (value < 0) -floor(-value + 0.5) else floor(value + 0.5)).toInt()

/** One decimal place from the exact binary value, half-even, with a negative zero keeping its sign (like `%.1f`). */
internal fun oneDecimal(value: Double): String {
    val text = BigDecimal(value).setScale(1, RoundingMode.HALF_EVEN).toPlainString()
    return if (value < 0 && !text.startsWith("-")) "-$text" else text
}

/** Marks the overlay canvas can draw. */
@Serializable
enum class SwingOverlayKind(val title: String) {
    SKELETON("Pose"),
    HAND_PATH("Hand path"),
    ADDRESS_LINE("Address line"),
    HIP_SHIFT_ARROW("Hip shift"),
    WALL_LINE("Wall"),
    TURN_ANGLES("Turn angles"),
    SWING_PLANE("Swing plane"),
}

enum class SwingDrillKind { WALL_DRILL, TURN_IN_A_BARREL, TEMPO_THREE_TO_ONE, STEADY_HEAD }

@Serializable
data class SwingDrill(
    val kind: SwingDrillKind,
    val title: String,
    val cue: String,
    val steps: List<String>,
    val reps: String,
    /** The checkpoint to look at while practicing, and the marks that show it. */
    val phase: SwingKeyframePhase,
    val overlays: List<SwingOverlayKind>,
) {
    companion object {
        fun of(kind: SwingDrillKind): SwingDrill = when (kind) {
            SwingDrillKind.WALL_DRILL -> SwingDrill(
                kind = kind, title = "Wall drill",
                cue = "Keep your backside on the wall through impact.",
                steps = listOf(
                    "Set up with your backside just touching a wall, or a golf bag standing in for one.",
                    "Make slow half swings without a ball.",
                    "Keep both hips touching the wall until the club is past your trail leg.",
                ),
                reps = "3 sets of 10 slow swings", phase = SwingKeyframePhase.IMPACT,
                overlays = listOf(SwingOverlayKind.SKELETON, SwingOverlayKind.ADDRESS_LINE, SwingOverlayKind.WALL_LINE),
            )
            SwingDrillKind.TURN_IN_A_BARREL -> SwingDrill(
                kind = kind, title = "Turn in a barrel",
                cue = "Turn your chest behind the ball without sliding off it.",
                steps = listOf(
                    "Cross your arms over your chest in your golf posture.",
                    "Picture a barrel around your hips and turn without touching its sides.",
                    "Turn until your lead shoulder is under your chin, then hold for two seconds.",
                ),
                reps = "2 sets of 10 turns", phase = SwingKeyframePhase.TOP,
                overlays = listOf(SwingOverlayKind.SKELETON, SwingOverlayKind.TURN_ANGLES),
            )
            SwingDrillKind.TEMPO_THREE_TO_ONE -> SwingDrill(
                kind = kind, title = "3 to 1 tempo drill",
                cue = "Count one-two-three to the top, four at impact.",
                steps = listOf(
                    "Say \"one, two, three\" as you swing back and \"four\" at impact.",
                    "Start with half swings, then build to full swings at the same count.",
                    "Finish and hold your balance for a full second.",
                ),
                reps = "20 swings", phase = SwingKeyframePhase.TOP,
                overlays = listOf(SwingOverlayKind.SKELETON, SwingOverlayKind.HAND_PATH),
            )
            SwingDrillKind.STEADY_HEAD -> SwingDrill(
                kind = kind, title = "Steady head drill",
                cue = "Keep your eyes level with the ball until after impact.",
                steps = listOf(
                    "Have a friend hold a club shaft lightly touching the top of your head, or watch your shadow.",
                    "Make half swings without moving the shaft or your shadow up or down.",
                    "Let your head rotate only after the ball is gone.",
                ),
                reps = "3 sets of 8 swings", phase = SwingKeyframePhase.IMPACT,
                overlays = listOf(SwingOverlayKind.SKELETON),
            )
        }
    }
}

enum class SwingFaultKind {
    EARLY_EXTENSION,
    SHORT_SHOULDER_TURN,
    OVER_ROTATED_SHOULDERS,
    SHORT_HIP_TURN,
    OVER_ROTATED_HIPS,
    HEAD_MOVEMENT,
    QUICK_TEMPO,
    SLOW_TEMPO,
}

/** One thing to work on, with the points it costs the swing score. */
@Serializable
data class SwingFinding(
    val fault: SwingFaultKind,
    val title: String,
    val detail: String,
    /** Points subtracted from 100. Findings are ranked by this, highest first. */
    val severity: Int,
    val phase: SwingKeyframePhase,
    val overlays: List<SwingOverlayKind>,
    val drill: SwingDrill,
)

/** Precomputed geometry for the overlay canvas, in normalized image coordinates. */
@Serializable
data class SwingOverlayGeometry(
    /** x of the hip center at Address (the vertical address line). */
    val addressLineX: Double?,
    /** x of the wall cue line: a little behind the hips at Address, on the side away from the ball. */
    val wallLineX: Double?,
    val hipCenterAtAddress: NormalizedPoint?,
    val hipCenterAtImpact: NormalizedPoint?,
    /** Hand positions from Address to Finish. */
    val handPath: List<NormalizedPoint>,
    /** +1 when the ball is toward larger x in the frame, -1 when toward smaller x. */
    val ballDirection: Double,
    val shoulderTurnDegrees: Double?,
    val hipTurnDegrees: Double?,
    val swingPlane: SwingPlaneLine? = null,
)

/** Where the camera was relative to the golfer. */
@Serializable
enum class SwingCameraView(val title: String) {
    /** Camera behind the golfer, looking along the target line. */
    DOWN_THE_LINE("Down the line"),

    /** Camera facing the golfer, square to the chest. */
    FACE_ON("Face on"),
}

/** Everything the Swing Coach knows about one swing. */
@Serializable
data class SwingAnalysisReport(
    val isSampleData: Boolean,
    val frameCount: Int,
    val keyframes: SwingKeyframes,
    val metrics: List<SwingMetric>,
    /** Ranked, most costly first. */
    val findings: List<SwingFinding>,
    /** One drill per distinct fault, in finding order. */
    val drills: List<SwingDrill>,
    /** 0..100. */
    val swingScore: Int,
    val overlay: SwingOverlayGeometry,
    /** Things the analyzer could not measure, in plain language. */
    val notes: List<String>,
    /** Camera view the clip was analyzed as. Null on reports saved before camera-view detection existed. */
    val cameraView: SwingCameraView? = null,
) {
    fun metric(kind: SwingMetricKind): SwingMetric? = metrics.firstOrNull { it.kind == kind }
    fun finding(fault: SwingFaultKind): SwingFinding? = findings.firstOrNull { it.fault == fault }
    val biggestFault: SwingFinding? get() = findings.firstOrNull()
}

/** The four quick-ask questions. */
@Serializable
enum class SwingCoachPrompt(val pillTitle: String) {
    OVERVIEW("How's my swing?"),
    BIGGEST_FAULT("Biggest fault?"),
    DRILL_CUE("Drill for it"),
    COACHING_COMPARISON("Coaching compare"),
}

/** A coach answer plus where the screen should jump to show it. */
data class SwingCoachAnswer(
    val prompt: SwingCoachPrompt,
    val headline: String,
    val body: List<String>,
    val focusPhase: SwingKeyframePhase,
    val overlays: List<SwingOverlayKind>,
)

/** Why a clip could not be analyzed. [message] is plain language for the screen. */
sealed class SwingAnalysisError : Exception() {
    data class NotEnoughFrames(val count: Int) : SwingAnalysisError() {
        override val message: String
            get() = "Only $count usable frames. Import a clip of at least one full swing."
    }

    data object HandsNotTracked : SwingAnalysisError() {
        override val message: String
            get() = "Your hands could not be followed through the swing. Try a clip with your whole body in view."
    }

    data object BodyNotTracked : SwingAnalysisError() {
        override val message: String
            get() = "Your shoulders and hips could not be found at address. Film from down the line with your whole body in view."
    }

    data object KeyframesNotFound : SwingAnalysisError() {
        override val message: String
            get() = "Could not find address, top, impact and finish in this clip. Trim it to one full swing and try again."
    }
}
