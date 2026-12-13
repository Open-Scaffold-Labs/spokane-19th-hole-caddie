import XCTest
@testable import SpokaneGolfCore

/// A left/right joint swap in a frame or two must not flip a 40° face-on turn to 140° (or a down-the-line hip turn), and
/// a camera about 45° off the target line must still read the true turn.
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

    /// Face-on gap for a turn: width·cos(turn) with Vision's residual separation. Always positive: with the residual,
    /// a clean sweep through 90° keeps the same order of the two joints (see `crossingGap` for a real crossing).
    private func faceOnGap(turn: Double, width: Double) -> Double {
        let c = cos(turn * Double.pi / 180)
        let rho = SwingTurnMath.faceOnResidualSeparation
        return width * (c * c * (1 - rho * rho) + rho * rho).squareRoot()
    }

    /// A persistent crossing: follows `faceOnGap` up to 80°, then ramps straight through overlap to -0.75·width by 95°
    /// (a large, persistent crossing past the residual separation on the other side), without a one-frame jump.
    private func crossingGap(turn: Double, width: Double) -> Double {
        guard turn > 80 else { return faceOnGap(turn: turn, width: width) }
        let start = faceOnGap(turn: 80, width: width)
        return start + (-0.75 * width - start) * min(1, (turn - 80) / 15)
    }

    private func faceOn(_ settings: SampleSwingSequence.Settings) -> SwingCapture {
        rerender(settings, widthScale: 1.1) { turn, width in faceOnGap(turn: turn, width: width) }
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

    func testSwappedFaceOnTopFrameDoesNotFlipTheShoulderTurnTo140() throws {
        let capture = faceOn(.earlyExtension)
        let top = try topIndex(capture)
        let clean = try SwingBiomechanicsAnalyzer.analyze(capture)
        let cleanShoulder = try XCTUnwrap(clean.metric(.shoulderTurnAtTop)).value
        XCTAssertEqual(cleanShoulder, 72, accuracy: 4)

        // The turn is a median over five frames around Top, so one or two flipped frames cannot move it. (A flip that
        // lasts three or more frames looks exactly like a real, persistent crossing and is read as one.)
        for frames in [Set([top]), Set([top - 1, top]), Set([top, top + 1])] {
            let report = try SwingBiomechanicsAnalyzer.analyze(swapped(capture, frames: frames))
            let shoulder = try XCTUnwrap(report.metric(.shoulderTurnAtTop)).value
            XCTAssertEqual(shoulder, cleanShoulder, accuracy: 2, "swapped frames \(frames.sorted()) must not read \(180 - cleanShoulder)°")
            XCTAssertLessThan(shoulder, 90)
        }
    }

    func testDownTheLineSwapThatStaysSwappedFromTheTopOnwardIsAlsoCorrected() throws {
        let capture = offAxis(.earlyExtension, degrees: 0)
        let top = try topIndex(capture)
        let clean = try SwingBiomechanicsAnalyzer.analyze(capture)
        let tail = Set(top..<capture.frames.count)
        let report = try SwingBiomechanicsAnalyzer.analyze(swapped(capture, frames: tail))
        XCTAssertEqual(try XCTUnwrap(report.metric(.hipTurnAtTop)).value, try XCTUnwrap(clean.metric(.hipTurnAtTop)).value, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(report.metric(.shoulderTurnAtTop)).value, try XCTUnwrap(clean.metric(.shoulderTurnAtTop)).value, accuracy: 1)
        XCTAssertLessThan(try XCTUnwrap(report.metric(.hipTurnAtTop)).value, 90)
    }

    func testSwappedDownTheLineTopFrameIsNotedAndCorrected() throws {
        let capture = offAxis(.clean, degrees: 0)
        let top = try topIndex(capture)
        let report = try SwingBiomechanicsAnalyzer.analyze(swapped(capture, frames: [top]))
        XCTAssertTrue(report.notes.contains { $0.contains("swapped") }, "the report says it corrected a swap")
    }

    func testFaceOnClipsAreNotRunThroughTheSwapGuard() throws {
        // Near overlap the face-on pair flips sign with tracker noise; the guard would "correct" real frames.
        let report = try SwingBiomechanicsAnalyzer.analyze(faceOn(.clean))
        XCTAssertFalse(report.notes.contains { $0.contains("swapped") })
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
        let capture = rerender(settings, widthScale: 1.1) { turn, width in crossingGap(turn: turn * 105.0 / 89.0, width: width) }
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
