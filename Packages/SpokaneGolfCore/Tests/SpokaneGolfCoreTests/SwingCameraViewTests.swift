import XCTest
@testable import SpokaneGolfCore

/// Face-on and off-axis clips: shoulder and hip turn must read realistic, non-zero values (a face-on phone video
/// used to report 0° shoulder turn because the down-the-line formula clamped a narrowing shoulder line to zero).
final class SwingCameraViewTests: XCTestCase {
    private let aspect = SampleSwingSequence.aspectRatio
    private var shoulderWidth: Double { SampleSwingSequence.torsoLength * SwingBiomechanicsAnalyzer.shoulderWidthToTorsoRatio }
    private var hipWidth: Double { SampleSwingSequence.torsoLength * SwingBiomechanicsAnalyzer.hipWidthToTorsoRatio }

    /// The modelled turn (degrees) of a joint pair in a down-the-line sample frame, recovered from its signed width.
    private func modelTurn(_ a: NormalizedPoint, _ b: NormalizedPoint, width: Double) -> Double {
        asin(min(1, max(-1, (a.x - b.x) * aspect / width))) * 180 / Double.pi
    }

    /// Re-renders a sample swing's shoulder and hip pairs around their centers with `render(turnDegrees, width)`
    /// giving the signed on-screen width (height units).
    private func rerender(_ settings: SampleSwingSequence.Settings,
                          widthScale: Double = 1,
                          render: (Double, Double) -> Double) -> SwingCapture {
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

    private func faceOn(_ settings: SampleSwingSequence.Settings, widthScale: Double = 1.1) -> SwingCapture {
        rerender(settings, widthScale: widthScale) { turn, width in width * cos(turn * Double.pi / 180) }
    }

    private func offAxisDownTheLine(_ settings: SampleSwingSequence.Settings, offsetDegrees: Double) -> SwingCapture {
        rerender(settings) { turn, width in width * sin((turn + offsetDegrees) * Double.pi / 180) }
    }

    func testDownTheLineSampleIsDetectedAsDownTheLine() throws {
        let report = try SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.capture(.clean))
        XCTAssertEqual(report.cameraView, .downTheLine)
        XCTAssertEqual(try XCTUnwrap(report.metric(.shoulderTurnAtTop)).value, 90, accuracy: 3)
        XCTAssertEqual(try XCTUnwrap(report.metric(.hipTurnAtTop)).value, 47, accuracy: 3)
    }

    func testFaceOnCleanSwingReportsRealisticNonZeroTurns() throws {
        let report = try SwingBiomechanicsAnalyzer.analyze(faceOn(.clean))
        XCTAssertEqual(report.cameraView, .faceOn)
        let shoulder = try XCTUnwrap(report.metric(.shoulderTurnAtTop)).value
        let hip = try XCTUnwrap(report.metric(.hipTurnAtTop)).value
        XCTAssertGreaterThan(shoulder, 0)
        XCTAssertGreaterThan(hip, 0)
        XCTAssertEqual(shoulder, 90, accuracy: 4)
        XCTAssertEqual(hip, 47, accuracy: 4)
        XCTAssertTrue((60.0...100.0).contains(shoulder))
        XCTAssertTrue((30.0...55.0).contains(hip))
        XCTAssertNil(report.finding(.shortShoulderTurn))
        XCTAssertEqual(report.overlay.shoulderTurnDegrees ?? 0, shoulder, accuracy: 0.001)
    }

    func testFaceOnShortTurnIsMeasuredAndFlagged() throws {
        let report = try SwingBiomechanicsAnalyzer.analyze(faceOn(.earlyExtension))
        XCTAssertEqual(report.cameraView, .faceOn)
        XCTAssertEqual(try XCTUnwrap(report.metric(.shoulderTurnAtTop)).value, 72, accuracy: 4)
        XCTAssertEqual(try XCTUnwrap(report.metric(.hipTurnAtTop)).value, 36, accuracy: 4)
        XCTAssertNotNil(report.finding(.shortShoulderTurn))
    }

    func testFaceOnWhenGolferIsWiderThanTheTorsoEstimateUsesTheWidestSeenWidth() throws {
        // 25% wider than the torso estimate: W comes from the clip, not the estimate, so the turn stays accurate.
        let report = try SwingBiomechanicsAnalyzer.analyze(faceOn(.clean, widthScale: 1.25))
        XCTAssertEqual(try XCTUnwrap(report.metric(.shoulderTurnAtTop)).value, 90, accuracy: 4)
        XCTAssertEqual(try XCTUnwrap(report.metric(.hipTurnAtTop)).value, 47, accuracy: 4)
    }

    func testFaceOnShouldersCrossingPastNinetyDegrees() throws {
        var settings = SampleSwingSequence.Settings.clean
        settings.shoulderTurnAtTop = 89 // keep the down-the-line model in asin range; render past 90 face on below
        let capture = rerender(settings, widthScale: 1.1) { turn, width in
            width * cos((turn * 105.0 / 89.0) * Double.pi / 180)
        }
        let report = try SwingBiomechanicsAnalyzer.analyze(capture)
        XCTAssertEqual(report.cameraView, .faceOn)
        XCTAssertGreaterThan(try XCTUnwrap(report.metric(.shoulderTurnAtTop)).value, 95)
    }

    func testOffAxisDownTheLineNeverClampsToZero() throws {
        // Camera 30° off the target line: hips start "wider" than they are at the top on screen. The old
        // unsigned max(0, top - base) read hip turn as 0° and shoulder turn as about 30°.
        let report = try SwingBiomechanicsAnalyzer.analyze(offAxisDownTheLine(.clean, offsetDegrees: -30))
        XCTAssertEqual(report.cameraView, .downTheLine)
        XCTAssertEqual(try XCTUnwrap(report.metric(.shoulderTurnAtTop)).value, 90, accuracy: 4)
        XCTAssertEqual(try XCTUnwrap(report.metric(.hipTurnAtTop)).value, 47, accuracy: 4)
    }

    func testSlightOffAxisDownTheLine() throws {
        let report = try SwingBiomechanicsAnalyzer.analyze(offAxisDownTheLine(.earlyExtension, offsetDegrees: -15))
        XCTAssertEqual(report.cameraView, .downTheLine)
        XCTAssertEqual(try XCTUnwrap(report.metric(.shoulderTurnAtTop)).value, 72, accuracy: 4)
        XCTAssertEqual(try XCTUnwrap(report.metric(.hipTurnAtTop)).value, 36, accuracy: 4)
    }

    func testCameraViewThreshold() {
        let w = 0.2
        func frame(seen: Double) -> SwingPoseFrame {
            SwingPoseFrame(timestamp: 0, joints: [
                .leftShoulder: NormalizedPoint(x: 0.5 + seen / 2, y: 0.4),
                .rightShoulder: NormalizedPoint(x: 0.5 - seen / 2, y: 0.4),
            ])
        }
        XCTAssertEqual(SwingBiomechanicsAnalyzer.detectCameraView(address: frame(seen: 0.66 * w), trueShoulderWidth: w, aspect: 1), .faceOn)
        XCTAssertEqual(SwingBiomechanicsAnalyzer.detectCameraView(address: frame(seen: 0.64 * w), trueShoulderWidth: w, aspect: 1), .downTheLine)
        XCTAssertEqual(SwingBiomechanicsAnalyzer.detectCameraView(address: SwingPoseFrame(timestamp: 0, joints: [:]), trueShoulderWidth: w, aspect: 1), .downTheLine)
    }

    func testTurnDegreesDirectFormulas() throws {
        let w = 0.2
        let p = { (x: Double) in NormalizedPoint(x: x, y: 0.5) }
        // Face on: full width at address, zero width at top => 90°.
        let faceOn = try XCTUnwrap(SwingBiomechanicsAnalyzer.turnDegrees(
            p(0.5), p(0.5), baseline: (p(0.6), p(0.4)), trueWidth: w, maxSeenWidth: w, view: .faceOn, aspect: 1))
        XCTAssertEqual(faceOn, 90, accuracy: 0.001)
        // Down the line: signed -30° at address to +60° at top => 90°.
        let s30 = w * sin(30 * Double.pi / 180), s60 = w * sin(60 * Double.pi / 180)
        let dtl = try XCTUnwrap(SwingBiomechanicsAnalyzer.turnDegrees(
            p(0.5 + s60 / 2), p(0.5 - s60 / 2), baseline: (p(0.5 - s30 / 2), p(0.5 + s30 / 2)),
            trueWidth: w, view: .downTheLine, aspect: 1))
        XCTAssertEqual(dtl, 90, accuracy: 0.001)
    }

    func testReportDecodesWithoutCameraView() throws {
        let report = try SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.capture(.clean))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any])
        json.removeValue(forKey: "cameraView")
        let decoded = try JSONDecoder().decode(SwingAnalysisReport.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.cameraView)
    }
}
