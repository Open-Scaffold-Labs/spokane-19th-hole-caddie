import XCTest
@testable import SpokaneGolfCore

/// A left/right joint swap in a frame or two must not flip a 40° face-on turn to 140°, and a camera about 45° off the
/// target line must still read the true turn.
final class SwingJointSwapGuardTests: XCTestCase {
    private let aspect = SampleSwingSequence.aspectRatio
    private var shoulderWidth: Double { SampleSwingSequence.torsoLength * SwingBiomechanicsAnalyzer.shoulderWidthToTorsoRatio }
    private var hipWidth: Double { SampleSwingSequence.torsoLength * SwingBiomechanicsAnalyzer.hipWidthToTorsoRatio }

    private func modelTurn(_ a: NormalizedPoint, _ b: NormalizedPoint, width: Double) -> Double {
        asin(min(1, max(-1, (a.x - b.x) * aspect / width))) * 180 / Double.pi
    }

    private func rerender(_ settings: SampleSwingSequence.Settings, widthScale: Double = 1, render: (Double, Double) -> Double) -> SwingCapture {
        let base = SampleSwingSequence.capture(settings: settings)
        let frames = base.frames.map { frame -> SwingPoseFrame in
            var joints = frame.joints
            func redo(_ l: SwingJoint, _ r: SwingJoint, width: Double) {
                guard let a = joints[l], let b = joints[r] else { return }
                let turn = modelTurn(a, b, width: width)
                let cx = (a.x + b.x) / 2, cy = (a.y + b.y) / 2
                let half = render(turn, width * widthScale) / 2 / aspect
                joints[l] = NormalizedPoint(x: cx + half, y: a.y == b.y ? cy : a.y)
                joints[r] = NormalizedPoint(x: cx - half, y: a.y == b.y ? cy : b.y)
            }
            redo(.leftShoulder, .rightShoulder, width: shoulderWidth)
            redo(.leftHip, .rightHip, width: hipWidth)
            return SwingPoseFrame(timestamp: frame.timestamp, joints: joints)
        }
        return SwingCapture(frames: frames, aspectRatio: aspect, isSampleData: false)
    }

    private func faceOn(_ settings: SampleSwingSequence.Settings) -> SwingCapture {
        rerender(settings, widthScale: 1.1) { turn, width in width * cos(turn * Double.pi / 180) }
    }

    private func offAxis(_ settings: SampleSwingSequence.Settings, degrees: Double) -> SwingCapture {
        rerender(settings) { turn, width in width * sin((turn + degrees) * Double.pi / 180) }
    }

    /// Swaps left and right shoulders and hips in the given frames.
    private func swapped(_ capture: SwingCapture, frames indices: Set<Int>) -> SwingCapture {
        let frames = capture.frames.enumerated().map { index, frame -> SwingPoseFrame in
            guard indices.contains(index) else { return frame }
            var joints = frame.joints
            for (l, r) in [(SwingJoint.leftShoulder, SwingJoint.rightShoulder), (.leftHip, .rightHip)] {
                let a = joints[l], b = joints[r]
                joints[l] = b
                joints[r] = a
            }
            return SwingPoseFrame(timestamp: frame.timestamp, joints: joints)
        }
        return SwingCapture(frames: frames, aspectRatio: capture.aspectRatio, isSampleData: capture.isSampleData)
    }

    private func topIndex(_ capture: SwingCapture) throws -> Int {
        try SwingKeyframeDetector.detect(capture.frames, aspectRatio: capture.aspectRatio).top
    }

    // MARK: Swap guard

    func testAnUnswappedClipIsLeftAlone() throws {
        let capture = faceOn(.clean)
        let result = SwingJointSwapGuard.corrected(capture.frames, aspectRatio: aspect)
        XCTAssertEqual(result.correctedPairFrames, 0)
        XCTAssertNil(result.note)
        XCTAssertEqual(result.frames, capture.frames)
        let report = try SwingBiomechanicsAnalyzer.analyze(capture)
        XCTAssertFalse(report.notes.contains { $0.contains("swapped") })
    }

    func testSampleClipsAreNeverTouchedByTheGuard() {
        for style in [SampleSwingSequence.Style.clean, .earlyExtension] {
            let capture = SampleSwingSequence.capture(style)
            XCTAssertEqual(SwingJointSwapGuard.corrected(capture.frames, aspectRatio: aspect).correctedPairFrames, 0)
        }
    }

    func testSwappedFaceOnTopFrameDoesNotFlipTheHipTurnTo140() throws {
        let capture = faceOn(.clean)
        let top = try topIndex(capture)
        let clean = try SwingBiomechanicsAnalyzer.analyze(capture)
        let cleanHip = try XCTUnwrap(clean.metric(.hipTurnAtTop)).value
        XCTAssertEqual(cleanHip, 47, accuracy: 4)

        let glitched = swapped(capture, frames: [top])
        let report = try SwingBiomechanicsAnalyzer.analyze(glitched)
        let hip = try XCTUnwrap(report.metric(.hipTurnAtTop)).value
        XCTAssertEqual(hip, cleanHip, accuracy: 1, "a swapped top frame must not read \(180 - cleanHip)°")
        XCTAssertLessThan(hip, 90)
        XCTAssertEqual(try XCTUnwrap(report.metric(.shoulderTurnAtTop)).value, try XCTUnwrap(clean.metric(.shoulderTurnAtTop)).value, accuracy: 1)
        XCTAssertTrue(report.notes.contains { $0.contains("swapped") }, "the report says it corrected a swap")
    }

    func testSwapThatStaysSwappedFromTheTopOnwardIsAlsoCorrected() throws {
        let capture = faceOn(.earlyExtension)
        let top = try topIndex(capture)
        let clean = try SwingBiomechanicsAnalyzer.analyze(capture)
        let tail = Set(top..<capture.frames.count)
        let report = try SwingBiomechanicsAnalyzer.analyze(swapped(capture, frames: tail))
        XCTAssertEqual(try XCTUnwrap(report.metric(.hipTurnAtTop)).value, try XCTUnwrap(clean.metric(.hipTurnAtTop)).value, accuracy: 1)
        XCTAssertLessThan(try XCTUnwrap(report.metric(.hipTurnAtTop)).value, 90)
    }

    func testSwappedDownTheLineTopFrameKeepsTheTurn() throws {
        let capture = offAxis(.clean, degrees: 0)
        let top = try topIndex(capture)
        let clean = try SwingBiomechanicsAnalyzer.analyze(capture)
        let report = try SwingBiomechanicsAnalyzer.analyze(swapped(capture, frames: [top]))
        XCTAssertEqual(try XCTUnwrap(report.metric(.hipTurnAtTop)).value, try XCTUnwrap(clean.metric(.hipTurnAtTop)).value, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(report.metric(.shoulderTurnAtTop)).value, try XCTUnwrap(clean.metric(.shoulderTurnAtTop)).value, accuracy: 1)
    }

    func testRealCrossingPastNinetyDegreesIsNotMistakenForASwap() throws {
        var settings = SampleSwingSequence.Settings.clean
        settings.shoulderTurnAtTop = 89
        let capture = rerender(settings, widthScale: 1.1) { turn, width in width * cos((turn * 105.0 / 89.0) * Double.pi / 180) }
        XCTAssertEqual(SwingJointSwapGuard.corrected(capture.frames, aspectRatio: aspect).correctedPairFrames, 0)
        XCTAssertGreaterThan(try XCTUnwrap(SwingBiomechanicsAnalyzer.analyze(capture).metric(.shoulderTurnAtTop)).value, 95)
    }

    // MARK: Camera about 45° off the target line

    func testFortyFiveDegreeCameraStillReadsTheRealTurn() throws {
        for offset in [-40.0, -45.0, -50.0] {
            let clean = try SwingBiomechanicsAnalyzer.analyze(offAxis(.clean, degrees: offset))
            XCTAssertEqual(try XCTUnwrap(clean.metric(.shoulderTurnAtTop)).value, 90, accuracy: 5, "shoulders at \(offset)°")
            XCTAssertEqual(try XCTUnwrap(clean.metric(.hipTurnAtTop)).value, 47, accuracy: 5, "hips at \(offset)°")
            let short = try SwingBiomechanicsAnalyzer.analyze(offAxis(.earlyExtension, degrees: offset))
            XCTAssertEqual(try XCTUnwrap(short.metric(.shoulderTurnAtTop)).value, 72, accuracy: 5, "short shoulders at \(offset)°")
            XCTAssertEqual(try XCTUnwrap(short.metric(.hipTurnAtTop)).value, 36, accuracy: 5, "short hips at \(offset)°")
        }
    }

    func testFortyFiveDegreeCameraWithSwappedFrameKeepsTheTurn() throws {
        let capture = offAxis(.clean, degrees: -45)
        let top = try topIndex(capture)
        let clean = try SwingBiomechanicsAnalyzer.analyze(capture)
        let report = try SwingBiomechanicsAnalyzer.analyze(swapped(capture, frames: [top]))
        XCTAssertEqual(try XCTUnwrap(report.metric(.shoulderTurnAtTop)).value, try XCTUnwrap(clean.metric(.shoulderTurnAtTop)).value, accuracy: 3)
        // At 45° the hip line is almost end-on at the top (about 2° of seen width), so a swap there cannot be told from
        // noise and costs a few degrees at most. It must never become a 90°+ error.
        XCTAssertEqual(try XCTUnwrap(report.metric(.hipTurnAtTop)).value, try XCTUnwrap(clean.metric(.hipTurnAtTop)).value, accuracy: 6)
    }
}
