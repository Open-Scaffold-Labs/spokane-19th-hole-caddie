#if canImport(Vision) && canImport(AVFoundation)
import AVFoundation
import CoreGraphics
import CoreTransferable
import Foundation
import SpokaneGolfCore
import UniformTypeIdentifiers
import Vision

/// A keyframe still kept only in memory for the overlay canvas. Never written to disk or sent anywhere.
struct SwingKeyframeStill: @unchecked Sendable {
    let image: CGImage
}

/// A video the golfer picked, copied into this app's temporary folder so it can be read frame by frame.
/// A private working copy is removed when the golfer closes or replaces the review.
struct SwingMovieFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("swing-\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return SwingMovieFile(url: copy)
        }
    }
}

enum SwingVideoError: Error {
    case unreadableVideo
}

/// Reads poses from a local video entirely on this iPhone: AVFoundation pulls frames, Vision's body-pose request
/// finds the joints. There is no network code here and nothing is uploaded.
struct OnDeviceSwingPoseExtractor: Sendable {
    static let privacyNote = "Analyzed on-device — video never uploaded"
    /// Frames read in the first (whole-clip) pass.
    static let maximumFrames = 120
    static let preferredFramesPerSecond = 30.0
    static let minimumJointConfidence: Float = 0.3
    /// Clips longer than this (the first pass can no longer reach 30 fps) get a second, dense pass around the swing.
    static let densePassMinimumDuration = 4.0
    /// The second pass reads at most this many frames, at up to 30 fps, so a swing keeps fine keyframes.
    static let maximumDenseFrames = 180

    /// Reads up to 120 frames (30 per second for clips up to 4 s, evenly spread for longer ones). A longer clip is then
    /// read a second time at up to 30 fps around the swing the first pass found (from just before the backswing to
    /// well past impact), so a swing in a 15 to 20 s clip is not left with 5 to 8 frames per second.
    func extractPoses(from url: URL, selection: ClosedRange<Double>? = nil) async throws -> SwingCapture {
        let asset = AVURLAsset(url: url)
        let videoLength = try await asset.load(.duration).seconds
        let start = selection?.lowerBound ?? 0
        let duration = min(videoLength, selection?.upperBound ?? videoLength) - start
        guard duration.isFinite, duration > 0 else { throw SwingVideoError.unreadableVideo }
        let generator = Self.makeGenerator(asset)
        let count = min(Self.maximumFrames, max(1, Int(duration * Self.preferredFramesPerSecond)))
        let step = duration / Double(count)
        let coarse = try await readFrames(generator, times: (0..<count).map { start + Double($0) * step })
        guard duration > Self.densePassMinimumDuration,
              let found = Self.swingWindow(in: coarse, duration: start + duration) else { return coarse }
        let window = max(start, found.lowerBound)...found.upperBound

        let denseCount = min(Self.maximumDenseFrames, max(1, Int((window.upperBound - window.lowerBound) * Self.preferredFramesPerSecond)))
        let denseStep = (window.upperBound - window.lowerBound) / Double(denseCount)
        let dense = try await readFrames(generator, times: (0..<denseCount).map { window.lowerBound + Double($0) * denseStep })
        // Keep the dense pass only if it can still be analyzed; otherwise the first pass stands.
        guard (try? SwingKeyframeDetector.detect(dense.frames, aspectRatio: dense.aspectRatio)) != nil else { return coarse }
        return dense
    }

    /// The time range around the swing found in a first-pass capture: from half a second before Address to the later of
    /// 1.5 s and three downswing-times after Impact (never past Finish plus half a second or the end of the clip).
    static func swingWindow(in capture: SwingCapture, duration: Double) -> ClosedRange<Double>? {
        guard let keyframes = try? SwingKeyframeDetector.detect(capture.frames, aspectRatio: capture.aspectRatio) else { return nil }
        let t = { (index: Int) in capture.frames[index].timestamp }
        let downswing = t(keyframes.impact) - t(keyframes.top)
        let start = max(0, t(keyframes.address) - 0.5)
        let end = min(duration, t(keyframes.finish) + 0.5, t(keyframes.impact) + max(1.5, 3 * downswing))
        return end > start ? start...end : nil
    }

    /// Runs Vision on the frame nearest each time and keeps the ones where a body was found.
    private func readFrames(_ generator: AVAssetImageGenerator, times: [Double]) async throws -> SwingCapture {
        var frames: [SwingPoseFrame] = []
        var aspectRatio = 1.0
        var votes: [Double] = []
        for (index, seconds) in times.enumerated() {
            try Task.checkCancellation()
            guard let result = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)) else { continue }
            let actual = result.actualTime.seconds
            guard actual.isFinite, actual >= 0, actual > (frames.last?.timestamp ?? -1) else { continue }
            let image = result.image
            if index % max(1, times.count / 6) == 0, let angle = Self.sceneVote(image) { votes.append(angle) }
            aspectRatio = Double(image.width) / Double(max(1, image.height))
            if let frame = try Self.pose(in: image, at: result.actualTime.seconds) {
                frames.append(frame)
            }
        }
        var capture = SwingCapture(frames: frames, aspectRatio: aspectRatio, isSampleData: false)
        capture.studioScene = StudioScene(votes: votes)
        return capture
    }

    private static func sceneVote(_ image: CGImage) -> Double? {
        let scale = 160.0 / Double(max(image.width, image.height))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { data -> Bool in
            guard let context = CGContext(data: data.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? StudioScene.vote(luma: pixels, width: width, height: height) : nil
    }

    /// One still per keyframe time, for drawing under the overlays.
    func stills(from url: URL, at times: [SwingKeyframePhase: Double]) async -> [SwingKeyframePhase: SwingKeyframeStill] {
        let generator = Self.makeGenerator(AVURLAsset(url: url))
        var stills: [SwingKeyframePhase: SwingKeyframeStill] = [:]
        for (phase, seconds) in times {
            if let result = try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)) {
                stills[phase] = SwingKeyframeStill(image: result.image)
            }
        }
        return stills
    }

    private static func makeGenerator(_ asset: AVAsset) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        let tolerance = CMTime.zero
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        return generator
    }

    /// Runs Vision's body-pose request on one upright frame and keeps the most confident person.
    static func pose(in image: CGImage, at timestamp: Double) throws -> SwingPoseFrame? {
        let request = VNDetectHumanBodyPoseRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        try handler.perform([request])
        guard let observation = request.results?.max(by: { $0.confidence < $1.confidence }) else { return nil }
        let points = try observation.recognizedPoints(.all)
        // Vision (iOS 18+) also exports a NormalizedPoint type, so name the Swing Coach engine's point explicitly.
        var joints: [SwingJoint: SpokaneGolfCore.NormalizedPoint] = [:]
        for (joint, name) in jointNames {
            guard let point = points[name], point.confidence >= minimumJointConfidence else { continue }
            // Vision's origin is bottom-left; the Swing Coach engine uses top-left with y down.
            joints[joint] = SpokaneGolfCore.NormalizedPoint(x: Double(point.location.x), y: 1 - Double(point.location.y))
        }
        return joints.isEmpty ? nil : SwingPoseFrame(timestamp: timestamp, joints: joints)
    }

    static var jointNames: [(SwingJoint, VNHumanBodyPoseObservation.JointName)] {
        [
            (.nose, .nose),
            (.leftShoulder, .leftShoulder), (.rightShoulder, .rightShoulder),
            (.leftElbow, .leftElbow), (.rightElbow, .rightElbow),
            (.leftWrist, .leftWrist), (.rightWrist, .rightWrist),
            (.leftHip, .leftHip), (.rightHip, .rightHip),
            (.leftKnee, .leftKnee), (.rightKnee, .rightKnee),
            (.leftAnkle, .leftAnkle), (.rightAnkle, .rightAnkle),
        ]
    }
}
#endif
