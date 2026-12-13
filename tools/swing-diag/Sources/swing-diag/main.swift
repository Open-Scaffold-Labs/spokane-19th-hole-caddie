import AVFoundation
import CoreGraphics
import Foundation
import SpokaneGolfCore
import Vision

// swing-diag: run the Swing Coach analyzer on swing clips from the command line (macOS only).
//
//   swift run swing-diag [--view dtl|faceon] [--dump-json <dir>] [--detail] <clip.mov> [<clip.mov> ...]
//
// One summary line per clip. --view forces the camera view (default: auto-detect). --dump-json writes each clip's
// SwingCapture as <name>.json (the format the tests under Packages/SpokaneGolfCore/Tests/.../Fixtures/SwingClips use).
// --detail also prints the findings, notes and the four coach answers.

// MARK: Pose extraction (mirrors App/Spokane19thHoleCaddie/SwingCoach/OnDeviceSwingPoseExtractor.swift)

let maximumFrames = 120
let preferredFramesPerSecond = 30.0
let minimumJointConfidence: Float = 0.3
let densePassMinimumDuration = 4.0
let maximumDenseFrames = 180

let jointNames: [(SwingJoint, VNHumanBodyPoseObservation.JointName)] = [
    (.nose, .nose),
    (.leftShoulder, .leftShoulder), (.rightShoulder, .rightShoulder),
    (.leftElbow, .leftElbow), (.rightElbow, .rightElbow),
    (.leftWrist, .leftWrist), (.rightWrist, .rightWrist),
    (.leftHip, .leftHip), (.rightHip, .rightHip),
    (.leftKnee, .leftKnee), (.rightKnee, .rightKnee),
    (.leftAnkle, .leftAnkle), (.rightAnkle, .rightAnkle),
]

func makeGenerator(_ asset: AVAsset) -> AVAssetImageGenerator {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 720, height: 720)
    let tolerance = CMTime(value: 1, timescale: 60)
    generator.requestedTimeToleranceBefore = tolerance
    generator.requestedTimeToleranceAfter = tolerance
    return generator
}

func pose(in image: CGImage, at timestamp: Double) throws -> SwingPoseFrame? {
    let request = VNDetectHumanBodyPoseRequest()
    let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
    try handler.perform([request])
    guard let observation = request.results?.max(by: { $0.confidence < $1.confidence }) else { return nil }
    let points = try observation.recognizedPoints(.all)
    // Vision also exports a NormalizedPoint type, so name the Swing Coach engine's point explicitly.
    var joints: [SwingJoint: SpokaneGolfCore.NormalizedPoint] = [:]
    for (joint, name) in jointNames {
        guard let point = points[name], point.confidence >= minimumJointConfidence else { continue }
        joints[joint] = SpokaneGolfCore.NormalizedPoint(x: Double(point.location.x), y: 1 - Double(point.location.y))
    }
    return joints.isEmpty ? nil : SwingPoseFrame(timestamp: timestamp, joints: joints)
}

func readFrames(_ generator: AVAssetImageGenerator, times: [Double]) async -> SwingCapture {
    var frames: [SwingPoseFrame] = []
    var aspectRatio = 1.0
    for seconds in times {
        guard let result = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)) else { continue }
        aspectRatio = Double(result.image.width) / Double(max(1, result.image.height))
        if let frame = try? pose(in: result.image, at: result.actualTime.seconds) { frames.append(frame) }
    }
    return SwingCapture(frames: frames, aspectRatio: aspectRatio, isSampleData: false)
}

func swingWindow(in capture: SwingCapture, duration: Double) -> ClosedRange<Double>? {
    guard let keyframes = try? SwingKeyframeDetector.detect(capture.frames, aspectRatio: capture.aspectRatio) else { return nil }
    let t = { (index: Int) in capture.frames[index].timestamp }
    let downswing = t(keyframes.impact) - t(keyframes.top)
    let start = max(0, t(keyframes.address) - 0.5)
    let end = min(duration, t(keyframes.finish) + 0.5, t(keyframes.impact) + max(1.5, 3 * downswing))
    return end > start ? start...end : nil
}

func extractPoses(from url: URL) async throws -> SwingCapture {
    let asset = AVURLAsset(url: url)
    let duration = try await asset.load(.duration).seconds
    guard duration.isFinite, duration > 0 else { throw SwingAnalysisError.notEnoughFrames(0) }
    let generator = makeGenerator(asset)
    let count = min(maximumFrames, max(1, Int(duration * preferredFramesPerSecond)))
    let step = duration / Double(count)
    let coarse = await readFrames(generator, times: (0..<count).map { Double($0) * step })
    guard duration > densePassMinimumDuration, let window = swingWindow(in: coarse, duration: duration) else { return coarse }
    let denseCount = min(maximumDenseFrames, max(1, Int((window.upperBound - window.lowerBound) * preferredFramesPerSecond)))
    let denseStep = (window.upperBound - window.lowerBound) / Double(denseCount)
    let dense = await readFrames(generator, times: (0..<denseCount).map { window.lowerBound + Double($0) * denseStep })
    guard (try? SwingKeyframeDetector.detect(dense.frames, aspectRatio: dense.aspectRatio)) != nil else { return coarse }
    return dense
}

// MARK: Output

func value(_ report: SwingAnalysisReport, _ kind: SwingMetricKind) -> String {
    guard let metric = report.metric(kind) else { return "-" }
    return String(format: "%.1f", metric.value) + (metric.isLowerBound == true ? "+" : "")
        + (metric.displayState == .informational ? "*" : "")
}

/// "scored shoulderTurnAtTop,tempoRatio | not scored hipTurnAtTop" (the * on a number above marks the same readings).
func scoredSummary(_ report: SwingAnalysisReport) -> String {
    let scored = report.metrics.filter { $0.displayState != .informational }.map(\.kind.rawValue)
    let info = report.metrics.filter { $0.displayState == .informational }.map(\.kind.rawValue)
    return "scored [\(scored.joined(separator: ","))] | not scored [\(info.joined(separator: ","))]"
}

func summary(_ name: String, _ capture: SwingCapture, _ report: SwingAnalysisReport) -> String {
    let k = report.keyframes
    let source = report.cameraViewSource == .manual ? "forced" : "auto"
    let view = "\(report.cameraView?.title ?? "?") (\(source))"
    let move = report.cameraView == .faceOn
        ? "slide \(value(report, .hipSlideTowardTarget)) in"
        : "hip shift \(value(report, .hipShiftTowardBall)) in"
    return "\(name) | \(view) | frames \(capture.frames.count) | A/T/I/F \(k.address)/\(k.top)/\(k.impact)/\(k.finish)"
        + " | shoulder \(value(report, .shoulderTurnAtTop)) | hip \(value(report, .hipTurnAtTop)) | \(move)"
        + " | head \(value(report, .headVerticalTravel)) in | tempo \(value(report, .tempoRatio)) | score \(report.swingScore) | \(scoredSummary(report))"
}

// MARK: Main

var paths: [String] = []
var forcedView: SwingCameraView?
var dumpDirectory: URL?
var detail = false
var arguments = Array(CommandLine.arguments.dropFirst())
while !arguments.isEmpty {
    let argument = arguments.removeFirst()
    switch argument {
    case "--view":
        let name = arguments.isEmpty ? "" : arguments.removeFirst()
        switch name {
        case "dtl": forcedView = .downTheLine
        case "faceon": forcedView = .faceOn
        default:
            print("--view takes dtl or faceon")
            exit(2)
        }
    case "--dump-json":
        guard !arguments.isEmpty else { print("--dump-json takes a directory"); exit(2) }
        dumpDirectory = URL(fileURLWithPath: arguments.removeFirst(), isDirectory: true)
    case "--detail":
        detail = true
    default:
        paths.append(argument)
    }
}
guard !paths.isEmpty else {
    print("usage: swing-diag [--view dtl|faceon] [--dump-json <dir>] [--detail] <clip.mov> ...")
    exit(2)
}
if let dumpDirectory { try FileManager.default.createDirectory(at: dumpDirectory, withIntermediateDirectories: true) }

for path in paths {
    let url = URL(fileURLWithPath: path)
    let name = url.deletingPathExtension().lastPathComponent
    do {
        let capture = try await extractPoses(from: url)
        if let dumpDirectory {
            try JSONEncoder().encode(capture).write(to: dumpDirectory.appendingPathComponent("\(name).json"))
        }
        let report = try SwingBiomechanicsAnalyzer.analyze(capture, cameraView: forcedView)
        print(summary(name, capture, report))
        if detail {
            for metric in report.metrics {
                print("  metric: \(metric.kind.rawValue) \(metric.formattedValue) [\(metric.displayState.rawValue)]\(metric.informationalReason.map { " - \($0)" } ?? "")")
            }
            for finding in report.findings { print("  finding: \(finding.title) (-\(finding.severity)) \(finding.detail)") }
            for note in report.notes { print("  note: \(note)") }
            for prompt in SwingCoachPrompt.allCases {
                let answer = SwingCoachAdvisor.answer(prompt, report: report)
                print("  [\(prompt.pillTitle)] \(answer.headline) | \(answer.body.joined(separator: " / "))")
            }
        }
    } catch let error as SwingAnalysisError {
        print("\(name) | error: \(error.message)")
    } catch {
        print("\(name) | error: \(error)")
    }
}
