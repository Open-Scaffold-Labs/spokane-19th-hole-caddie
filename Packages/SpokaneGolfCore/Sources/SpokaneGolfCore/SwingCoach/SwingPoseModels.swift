import Foundation

// Swing Coach domain models. Pure Foundation so the engine runs and is tested on any platform.
//
// Coordinate convention: every joint is a normalized image point, 0...1 on both axes, with the origin at the
// top-left of the upright video frame and y growing downward (the same as SwiftUI). The on-device extractor flips
// Vision's bottom-left origin before building these frames. Because the axes are normalized separately, distances
// are only meaningful after x is multiplied by the frame aspect ratio (width / height); the analyzer does that.

/// A normalized image point (0...1, origin top-left, y down).
public struct NormalizedPoint: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    var isFinite: Bool { x.isFinite && y.isFinite }
}

/// The body joints the Swing Coach reads. Left and right are the golfer's own left and right.
public enum SwingJoint: String, CaseIterable, Codable, Sendable {
    case nose
    case leftShoulder, rightShoulder
    case leftElbow, rightElbow
    case leftWrist, rightWrist
    case leftHip, rightHip
    case leftKnee, rightKnee
    case leftAnkle, rightAnkle

    /// Pairs drawn as the carbon-ink skeleton.
    public static let skeletonBones: [(SwingJoint, SwingJoint)] = [
        (.leftShoulder, .rightShoulder),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist),
        (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.leftShoulder, .leftHip), (.rightShoulder, .rightHip),
        (.leftHip, .rightHip),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle),
        (.rightHip, .rightKnee), (.rightKnee, .rightAnkle),
    ]
}

/// One sampled video frame: its time and whichever joints were tracked. Missing joints are simply absent.
public struct SwingPoseFrame: Codable, Equatable, Sendable {
    /// Seconds from the start of the clip.
    public var timestamp: Double
    public private(set) var joints: [SwingJoint: NormalizedPoint]

    /// Points outside 0...1 are clamped; non-finite points are dropped as untracked.
    public init(timestamp: Double, joints: [SwingJoint: NormalizedPoint]) {
        self.timestamp = timestamp
        var clean: [SwingJoint: NormalizedPoint] = [:]
        for (joint, point) in joints where point.isFinite {
            clean[joint] = NormalizedPoint(x: min(1, max(0, point.x)), y: min(1, max(0, point.y)))
        }
        self.joints = clean
    }

    public subscript(joint: SwingJoint) -> NormalizedPoint? { joints[joint] }

    public var head: NormalizedPoint? { joints[.nose] }
    public var leftShoulder: NormalizedPoint? { joints[.leftShoulder] }
    public var rightShoulder: NormalizedPoint? { joints[.rightShoulder] }
    public var leftElbow: NormalizedPoint? { joints[.leftElbow] }
    public var rightElbow: NormalizedPoint? { joints[.rightElbow] }
    public var leftWrist: NormalizedPoint? { joints[.leftWrist] }
    public var rightWrist: NormalizedPoint? { joints[.rightWrist] }
    public var leftHip: NormalizedPoint? { joints[.leftHip] }
    public var rightHip: NormalizedPoint? { joints[.rightHip] }
    public var leftKnee: NormalizedPoint? { joints[.leftKnee] }
    public var rightKnee: NormalizedPoint? { joints[.rightKnee] }
    public var leftAnkle: NormalizedPoint? { joints[.leftAnkle] }
    public var rightAnkle: NormalizedPoint? { joints[.rightAnkle] }

    /// Midpoint of both wrists, or the one wrist that was tracked.
    public var hands: NormalizedPoint? { Self.midpoint(leftWrist, rightWrist, allowSingle: true) }
    /// Midpoint of both hips. Needs both.
    public var hipCenter: NormalizedPoint? { Self.midpoint(leftHip, rightHip, allowSingle: false) }
    /// Midpoint of both shoulders. Needs both.
    public var shoulderCenter: NormalizedPoint? { Self.midpoint(leftShoulder, rightShoulder, allowSingle: false) }

    static func midpoint(_ a: NormalizedPoint?, _ b: NormalizedPoint?, allowSingle: Bool) -> NormalizedPoint? {
        switch (a, b) {
        case let (a?, b?): return NormalizedPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        case let (a?, nil): return allowSingle ? a : nil
        case let (nil, b?): return allowSingle ? b : nil
        case (nil, nil): return nil
        }
    }
}

/// A pose sequence plus the frame shape it came from.
public struct SwingCapture: Codable, Equatable, Sendable {
    public var frames: [SwingPoseFrame]
    /// Upright frame width divided by height (a portrait 9:16 clip is 0.5625).
    public var aspectRatio: Double
    /// True only for the built-in sample swing. The UI must label it.
    public var isSampleData: Bool
    /// Optional so existing locally saved clips remain decodable. Raw landmarks stay in source space.
    public var studioScene: StudioScene? = nil

    public init(frames: [SwingPoseFrame], aspectRatio: Double, isSampleData: Bool) {
        self.frames = frames.sorted { $0.timestamp < $1.timestamp }
        self.aspectRatio = aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 1
        self.isSampleData = isSampleData
    }
}

/// The four checkpoints of a swing, in order.
public enum SwingKeyframePhase: String, CaseIterable, Codable, Comparable, Sendable {
    case address, top, impact, finish

    public var title: String {
        switch self {
        case .address: return "Address"
        case .top: return "Top"
        case .impact: return "Impact"
        case .finish: return "Finish"
        }
    }

    private var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.order < rhs.order }
}

/// Frame indices of the four checkpoints, always strictly increasing.
public struct SwingKeyframes: Codable, Equatable, Sendable {
    public let address: Int
    public let top: Int
    public let impact: Int
    public let finish: Int

    public init(address: Int, top: Int, impact: Int, finish: Int) {
        self.address = address
        self.top = top
        self.impact = impact
        self.finish = finish
    }

    public func index(for phase: SwingKeyframePhase) -> Int {
        switch phase {
        case .address: return address
        case .top: return top
        case .impact: return impact
        case .finish: return finish
        }
    }

    public var isStrictlyOrdered: Bool { address < top && top < impact && impact < finish }
}

/// How Swing Coach numbers should be read. They come from one phone camera, so they are 2D estimates.
public enum SwingMeasurementNotes {
    public static let estimateLabel = "2D camera estimate"
    /// Short source note for the comparison bands shown next to each metric.
    public static let benchmarkNote = "Comparison bands are coaching benchmarks, not a measured tour dataset: turn ranges follow commonly taught down-the-line targets, tempo uses the widely published 3:1 backswing-to-downswing ratio seen in tour players, and hip and head targets are coaching tolerances. Angles assume a 16 in shoulder width and are estimated from a single 2D camera view."
}

/// A reference band a metric is compared against.
public struct TourReferenceRange: Codable, Equatable, Sendable {
    public let lower: Double
    public let upper: Double
    /// Plain-language name of the benchmark, for example "Tour range".
    public let label: String

    public init(lower: Double, upper: Double, label: String) {
        self.lower = lower
        self.upper = upper
        self.label = label
    }

    public func contains(_ value: Double) -> Bool { value >= lower && value <= upper }

    /// Shoulder turn at the top of the backswing, degrees.
    public static let shoulderTurn = TourReferenceRange(lower: 85, upper: 105, label: "Tour range")
    /// Hip turn at the top of the backswing, degrees.
    public static let hipTurn = TourReferenceRange(lower: 40, upper: 55, label: "Tour range")
    /// Backswing time divided by downswing time. Tour players cluster around 3.0 to 1; the band is the range a swing
    /// is not flagged for (the same band the quick and slow tempo findings use). The lower edge sits below 3 because
    /// the ratio starts at the takeaway: on the 11 real clips that reads about 0.2 lower than from Address.
    public static let tempo = TourReferenceRange(lower: 2.3, upper: 3.5, label: "Target, about 3 to 1")
    /// Hip movement toward the ball between Address and Impact, inches. More than this is early extension.
    public static let hipShiftTowardBall = TourReferenceRange(lower: -2, upper: 2, label: "Target")
    /// Head travel up or down between Address and Impact, inches. More than this is flagged.
    public static let headVerticalTravel = TourReferenceRange(lower: 0, upper: 2.5, label: "Target")
    /// Face on only: hip center slide toward the target between Address and Impact, inches. There is no published
    /// benchmark for this, so the band is only a sanity range: a few inches of slide is normal.
    public static let hipSlideTowardTarget = TourReferenceRange(lower: 0, upper: 8, label: "Typical")
}

public enum SwingMetricKind: String, CaseIterable, Codable, Sendable {
    case shoulderTurnAtTop
    case hipTurnAtTop
    case hipShiftTowardBall
    case hipSlideTowardTarget
    case headVerticalTravel
    case tempoRatio

    public var title: String {
        switch self {
        case .shoulderTurnAtTop: return "Shoulder turn at top"
        case .hipTurnAtTop: return "Hip turn at top"
        case .hipShiftTowardBall: return "Hip shift toward ball at impact"
        case .hipSlideTowardTarget: return "Hip slide toward target at impact"
        case .headVerticalTravel: return "Head travel, address to impact"
        case .tempoRatio: return "Tempo, backswing to downswing"
        }
    }
}

public enum SwingMetricUnit: String, Codable, Sendable {
    case degrees, inches, ratio
}

public enum SwingMetricStatus: String, Codable, Sendable {
    case inRange, below, above
}

/// Whether a reading can be trusted enough to judge and score. An informational reading is likely a measurement
/// artifact (a saturated turn, an impossible tempo, an angled camera): it is shown grey with a reason, raises no
/// finding and is left out of the score.
public enum SwingMetricReliability: String, Codable, Sendable {
    case measured, informational
}

/// How the screen paints a metric: green in range, red out of range, grey informational. Never red for a reading
/// that is not measured.
public enum SwingMetricDisplayState: String, Codable, Sendable {
    case inRange, outOfRange, informational
}

public struct SwingMetric: Codable, Equatable, Sendable {
    public let kind: SwingMetricKind
    public let value: Double
    public let unit: SwingMetricUnit
    public let phase: SwingKeyframePhase
    public let reference: TourReferenceRange
    /// True when the camera view cannot tell how far past `value` the measurement went, so it reads "about this much
    /// or more" (a full shoulder turn, for example). Nil on reports saved before this field existed.
    public let isLowerBound: Bool?
    /// `.informational` readings are shown grey, never judged and never scored. Reports saved before this field existed
    /// read as `.measured`.
    public let reliability: SwingMetricReliability
    /// One plain-language line saying why a reading is informational. Nil when it is measured.
    public let reliabilityNote: String?

    public init(kind: SwingMetricKind, value: Double, unit: SwingMetricUnit, phase: SwingKeyframePhase,
                reference: TourReferenceRange, isLowerBound: Bool? = nil,
                reliability: SwingMetricReliability = .measured, reliabilityNote: String? = nil) {
        self.kind = kind
        self.value = value
        self.unit = unit
        self.phase = phase
        self.reference = reference
        self.isLowerBound = isLowerBound
        self.reliability = reliability
        self.reliabilityNote = reliabilityNote
    }

    private enum CodingKeys: String, CodingKey {
        case kind, value, unit, phase, reference, isLowerBound, reliability, reliabilityNote
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(SwingMetricKind.self, forKey: .kind)
        value = try c.decode(Double.self, forKey: .value)
        unit = try c.decode(SwingMetricUnit.self, forKey: .unit)
        phase = try c.decode(SwingKeyframePhase.self, forKey: .phase)
        reference = try c.decode(TourReferenceRange.self, forKey: .reference)
        isLowerBound = try c.decodeIfPresent(Bool.self, forKey: .isLowerBound)
        reliability = try c.decodeIfPresent(SwingMetricReliability.self, forKey: .reliability) ?? .measured
        reliabilityNote = try c.decodeIfPresent(String.self, forKey: .reliabilityNote)
    }

    /// The value exactly as `formattedValue` shows it: whole degrees, or one decimal for inches and ratios.
    public var displayedValue: Double {
        switch unit {
        case .degrees: return Double(Int(value.rounded()))
        case .inches, .ratio: return Double(String(format: "%.1f", value)) ?? value
        }
    }

    /// Where the number on screen sits against the band, both band edges inclusive. A value that shows as exactly the
    /// band edge is in range, so the colour always matches the number.
    public var status: SwingMetricStatus {
        let shown = displayedValue
        if shown < reference.lower { return .below }
        if shown > reference.upper { return .above }
        return .inRange
    }

    /// A lower-bound reading ("90°+") settles the question only for shoulder turn that already sits inside the band:
    /// a full turn is the expected case and the view cannot say how much bigger it was. Any other lower bound cannot
    /// be judged.
    private var lowerBoundIsConclusive: Bool { kind == .shoulderTurnAtTop && status == .inRange }

    public var displayState: SwingMetricDisplayState {
        if reliability == .informational { return .informational }
        if isLowerBound == true, !lowerBoundIsConclusive { return .informational }
        return status == .inRange ? .inRange : .outOfRange
    }

    /// Plain-language reason a reading is informational. Nil for judged readings.
    public var informationalReason: String? {
        guard displayState == .informational else { return nil }
        return reliabilityNote ?? "The camera cannot show more than this, so it is not judged or scored."
    }

    /// For example "72°", "4.5 in" or "2.4:1". A lower-bound reading adds a plus: "90°+".
    public var formattedValue: String { Self.format(value, unit) + (isLowerBound == true ? "+" : "") }
    public var formattedReference: String {
        "\(Self.format(reference.lower, unit, suffix: false))–\(Self.format(reference.upper, unit))"
    }

    static func format(_ value: Double, _ unit: SwingMetricUnit, suffix: Bool = true) -> String {
        switch unit {
        case .degrees: return "\(Int(value.rounded()))" + (suffix ? "°" : "")
        case .inches: return String(format: "%.1f", value) + (suffix ? " in" : "")
        case .ratio: return String(format: "%.1f", value) + (suffix ? ":1" : "")
        }
    }
}

/// Marks the overlay canvas can draw.
public enum SwingOverlayKind: String, CaseIterable, Codable, Sendable {
    case skeleton
    case handPath
    case addressLine
    case hipShiftArrow
    case wallLine
    case turnAngles
    case swingPlane

    public var title: String {
        switch self {
        case .skeleton: return "Pose"
        case .handPath: return "Hand path"
        case .addressLine: return "Address line"
        case .hipShiftArrow: return "Hip shift"
        case .wallLine: return "Wall"
        case .turnAngles: return "Turn angles"
        case .swingPlane: return "Swing plane"
        }
    }
}

public enum SwingDrillKind: String, CaseIterable, Codable, Sendable {
    case wallDrill
    case turnInABarrel
    case tempoThreeToOne
    case steadyHead
}

public struct SwingDrill: Codable, Equatable, Sendable {
    public let kind: SwingDrillKind
    public let title: String
    public let cue: String
    public let steps: [String]
    public let reps: String
    /// The checkpoint to look at while practicing, and the marks that show it.
    public let phase: SwingKeyframePhase
    public let overlays: [SwingOverlayKind]

    public static func drill(_ kind: SwingDrillKind) -> SwingDrill {
        switch kind {
        case .wallDrill:
            return SwingDrill(
                kind: kind, title: "Wall drill",
                cue: "Keep your backside on the wall through impact.",
                steps: [
                    "Set up with your backside just touching a wall, or a golf bag standing in for one.",
                    "Make slow half swings without a ball.",
                    "Keep both hips touching the wall until the club is past your trail leg.",
                ],
                reps: "3 sets of 10 slow swings", phase: .impact, overlays: [.skeleton, .addressLine, .wallLine]
            )
        case .turnInABarrel:
            return SwingDrill(
                kind: kind, title: "Turn in a barrel",
                cue: "Turn your chest behind the ball without sliding off it.",
                steps: [
                    "Cross your arms over your chest in your golf posture.",
                    "Picture a barrel around your hips and turn without touching its sides.",
                    "Turn until your lead shoulder is under your chin, then hold for two seconds.",
                ],
                reps: "2 sets of 10 turns", phase: .top, overlays: [.skeleton, .turnAngles]
            )
        case .tempoThreeToOne:
            return SwingDrill(
                kind: kind, title: "3 to 1 tempo drill",
                cue: "Count one-two-three to the top, four at impact.",
                steps: [
                    "Say \"one, two, three\" as you swing back and \"four\" at impact.",
                    "Start with half swings, then build to full swings at the same count.",
                    "Finish and hold your balance for a full second.",
                ],
                reps: "20 swings", phase: .top, overlays: [.skeleton, .handPath]
            )
        case .steadyHead:
            return SwingDrill(
                kind: kind, title: "Steady head drill",
                cue: "Keep your eyes level with the ball until after impact.",
                steps: [
                    "Have a friend hold a club shaft lightly touching the top of your head, or watch your shadow.",
                    "Make half swings without moving the shaft or your shadow up or down.",
                    "Let your head rotate only after the ball is gone.",
                ],
                reps: "3 sets of 8 swings", phase: .impact, overlays: [.skeleton]
            )
        }
    }
}

public enum SwingFaultKind: String, CaseIterable, Codable, Sendable {
    case earlyExtension
    case shortShoulderTurn
    case overRotatedShoulders
    case shortHipTurn
    case overRotatedHips
    case headMovement
    case quickTempo
    case slowTempo
}

/// One thing to work on, with the points it costs the swing score.
public struct SwingFinding: Codable, Equatable, Sendable {
    public let fault: SwingFaultKind
    public let title: String
    public let detail: String
    /// Points this fault costs the swing score (its share of the weighted shortfall). Findings are ranked by this,
    /// highest first.
    public let severity: Int
    public let phase: SwingKeyframePhase
    public let overlays: [SwingOverlayKind]
    public let drill: SwingDrill

    public init(fault: SwingFaultKind, title: String, detail: String, severity: Int, phase: SwingKeyframePhase,
                overlays: [SwingOverlayKind], drill: SwingDrill) {
        self.fault = fault
        self.title = title
        self.detail = detail
        self.severity = severity
        self.phase = phase
        self.overlays = overlays
        self.drill = drill
    }

    func withSeverity(_ severity: Int) -> SwingFinding {
        SwingFinding(fault: fault, title: title, detail: detail, severity: severity, phase: phase, overlays: overlays, drill: drill)
    }
}

/// Precomputed geometry for the overlay canvas, in normalized image coordinates.
public struct SwingOverlayGeometry: Codable, Equatable, Sendable {
    /// x of the hip center at Address (the vertical address line).
    public let addressLineX: Double?
    /// x of the wall cue line: a little behind the hips at Address, on the side away from the ball.
    public let wallLineX: Double?
    public let hipCenterAtAddress: NormalizedPoint?
    public let hipCenterAtImpact: NormalizedPoint?
    /// Hand positions from Address to Finish.
    public let handPath: [NormalizedPoint]
    /// +1 when the ball is toward larger x in the frame, -1 when toward smaller x.
    public let ballDirection: Double
    public let shoulderTurnDegrees: Double?
    public let hipTurnDegrees: Double?
    /// Down-the-line swing plane line from address hands through address shoulders. Nil for face-on or missing joints.
    public let swingPlane: SwingPlaneLine?

    public init(
        addressLineX: Double?,
        wallLineX: Double?,
        hipCenterAtAddress: NormalizedPoint?,
        hipCenterAtImpact: NormalizedPoint?,
        handPath: [NormalizedPoint],
        ballDirection: Double,
        shoulderTurnDegrees: Double?,
        hipTurnDegrees: Double?,
        swingPlane: SwingPlaneLine? = nil
    ) {
        self.addressLineX = addressLineX
        self.wallLineX = wallLineX
        self.hipCenterAtAddress = hipCenterAtAddress
        self.hipCenterAtImpact = hipCenterAtImpact
        self.handPath = handPath
        self.ballDirection = ballDirection
        self.shoulderTurnDegrees = shoulderTurnDegrees
        self.hipTurnDegrees = hipTurnDegrees
        self.swingPlane = swingPlane
    }
}

/// Where the camera was relative to the golfer.
public enum SwingCameraView: String, Codable, CaseIterable, Sendable {
    /// Camera behind the golfer, looking along the target line.
    case downTheLine
    /// Camera facing the golfer, square to the chest.
    case faceOn

    public var title: String {
        switch self {
        case .downTheLine: return "Down the line"
        case .faceOn: return "Face on"
        }
    }
}

/// Whether the camera view was detected from the clip or picked by the golfer.
public enum SwingCameraViewSource: String, Codable, Sendable {
    case auto
    case manual
}

/// Everything the Swing Coach knows about one swing.
public struct SwingAnalysisReport: Codable, Equatable, Sendable {
    public let isSampleData: Bool
    public let frameCount: Int
    public let keyframes: SwingKeyframes
    public let metrics: [SwingMetric]
    /// Ranked, most costly first.
    public let findings: [SwingFinding]
    /// One drill per distinct fault, in finding order.
    public let drills: [SwingDrill]
    /// 0...100.
    public let swingScore: Int
    public let overlay: SwingOverlayGeometry
    /// Things the analyzer could not measure, in plain language.
    public let notes: [String]
    /// Camera view the clip was analyzed as (auto-detected from the Address shoulder width unless the golfer picked
    /// one). Nil on reports saved before camera-view detection existed.
    public let cameraView: SwingCameraView?
    /// Whether `cameraView` was auto-detected or chosen by the golfer. Nil on reports saved before this existed.
    public let cameraViewSource: SwingCameraViewSource?

    public func metric(_ kind: SwingMetricKind) -> SwingMetric? { metrics.first { $0.kind == kind } }
    public func finding(_ fault: SwingFaultKind) -> SwingFinding? { findings.first { $0.fault == fault } }
    public var biggestFault: SwingFinding? { findings.first }
}

/// The four quick-ask questions.
public enum SwingCoachPrompt: String, CaseIterable, Codable, Sendable {
    case overview
    case biggestFault
    case drillCue
    case tourComparison

    public var pillTitle: String {
        switch self {
        case .overview: return "How's my swing?"
        case .biggestFault: return "Biggest fault?"
        case .drillCue: return "Drill for it"
        case .tourComparison: return "Coaching compare"
        }
    }
}

/// A coach answer plus where the screen should jump to show it.
public struct SwingCoachAnswer: Codable, Equatable, Sendable {
    public let prompt: SwingCoachPrompt
    public let headline: String
    public let body: [String]
    public let focusPhase: SwingKeyframePhase
    public let overlays: [SwingOverlayKind]
}

public enum SwingAnalysisError: Error, Equatable, Sendable {
    case notEnoughFrames(Int)
    case handsNotTracked
    case bodyNotTracked
    case keyframesNotFound

    /// Plain-language message for the screen.
    public var message: String {
        switch self {
        case let .notEnoughFrames(count):
            return "Only \(count) usable frames. Import a clip of at least one full swing."
        case .handsNotTracked:
            return "Your hands could not be followed through the swing. Try a clip with your whole body in view."
        case .bodyNotTracked:
            return "Your shoulders and hips could not be found at address. Film from down the line with your whole body in view."
        case .keyframesNotFound:
            return "Could not find address, top, impact and finish in this clip. Trim it to one full swing and try again."
        }
    }
}
