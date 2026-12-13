import XCTest
@testable import SpokaneGolfCore

/// Synthetic checks for the accuracy fixes: clip-calibrated down-the-line width, face-on crossover handling, the
/// camera-view override, keyframes that ignore a setup waggle, and reports saved before the new fields existed.
final class SwingAccuracyTests: XCTestCase {
    private let aspect = SampleSwingSequence.aspectRatio

    // MARK: Helpers

    /// Scales the shoulder and hip pair widths around their centers (a golfer who looks narrower than the torso estimate).
    private func narrowed(_ capture: SwingCapture, by scale: Double) -> SwingCapture {
        let frames = capture.frames.map { frame -> SwingPoseFrame in
            var joints = frame.joints
            for (l, r) in [(SwingJoint.leftShoulder, SwingJoint.rightShoulder), (.leftHip, .rightHip)] {
                guard let a = joints[l], let b = joints[r] else { continue }
                let cx = (a.x + b.x) / 2, cy = (a.y + b.y) / 2
                joints[l] = NormalizedPoint(x: cx + (a.x - cx) * scale, y: cy + (a.y - cy) * scale)
                joints[r] = NormalizedPoint(x: cx + (b.x - cx) * scale, y: cy + (b.y - cy) * scale)
            }
            return SwingPoseFrame(timestamp: frame.timestamp, joints: joints)
        }
        return SwingCapture(frames: frames, aspectRatio: capture.aspectRatio, isSampleData: false)
    }

    /// Frames with only shoulders, for the turn math: `gap(i)` is the signed horizontal shoulder gap in height units.
    private func shoulderFrames(count: Int, gap: (Int) -> Double) -> [SwingPoseFrame] {
        (0..<count).map { i in
            let half = gap(i) / 2 / aspect
            return SwingPoseFrame(timestamp: Double(i) / 30, joints: [
                .leftShoulder: NormalizedPoint(x: 0.5 + half, y: 0.4),
                .rightShoulder: NormalizedPoint(x: 0.5 - half, y: 0.4),
            ])
        }
    }

    // MARK: Down the line: width comes from the clip

    func testDownTheLineWidthIsCalibratedFromTheClipNotTheTorso() throws {
        // Vision reports shoulders about 30% narrower than 0.8 × torso. A torso-based width reads this full turn as ~45°.
        let capture = narrowed(SampleSwingSequence.capture(.clean), by: 0.7)
        let report = try SwingBiomechanicsAnalyzer.analyze(capture)
        XCTAssertEqual(report.cameraView, .downTheLine)
        let shoulder = try XCTUnwrap(report.metric(.shoulderTurnAtTop))
        XCTAssertEqual(shoulder.value, 90, accuracy: 4)
        XCTAssertEqual(shoulder.isLowerBound, true)
        XCTAssertEqual(shoulder.formattedValue, "90°+")
        XCTAssertEqual(try XCTUnwrap(report.metric(.hipTurnAtTop)).value, 47, accuracy: 5)
        XCTAssertNil(report.finding(.shortShoulderTurn))
    }

    func testDownTheLineShortTurnStillReadsShortWhenCalibratedFromTheFinish() throws {
        let capture = narrowed(SampleSwingSequence.capture(.earlyExtension), by: 0.7)
        let shoulder = try XCTUnwrap(SwingBiomechanicsAnalyzer.analyze(capture).metric(.shoulderTurnAtTop))
        XCTAssertEqual(shoulder.value, 72, accuracy: 5)
        XCTAssertNotEqual(shoulder.isLowerBound, true)
    }

    func testDownTheLineUsesTheTiltedTwoDimensionalLength() throws {
        // A shoulder line at the top that is tilted 30° in the image: horizontal gap 0.0866, full length 0.1.
        let k = SwingKeyframes(address: 2, top: 20, impact: 28, finish: 38)
        func frames(tilt: Bool) -> [SwingPoseFrame] {
            (0..<40).map { i in
                let length: Double = i <= 2 ? 0.0 : (i >= 38 ? 0.1 : (i >= 18 && i <= 22 ? 0.1 : 0.04))
                let dx = tilt ? length * 0.866 : length
                let dy = tilt ? length * 0.5 : 0
                return SwingPoseFrame(timestamp: Double(i) / 30, joints: [
                    .leftShoulder: NormalizedPoint(x: 0.5 + dx / 2 / aspect, y: 0.4 + dy / 2),
                    .rightShoulder: NormalizedPoint(x: 0.5 - dx / 2 / aspect, y: 0.4 - dy / 2),
                ])
            }
        }
        let tilted = try XCTUnwrap(SwingTurnMath.downTheLine(frames: frames(tilt: true), pair: (.leftShoulder, .rightShoulder), aspect: aspect, keyframes: k, fallbackWidth: 0.125))
        let flat = try XCTUnwrap(SwingTurnMath.downTheLine(frames: frames(tilt: false), pair: (.leftShoulder, .rightShoulder), aspect: aspect, keyframes: k, fallbackWidth: 0.125))
        XCTAssertEqual(tilted.degrees, flat.degrees, accuracy: 0.5, "tilt must not shrink the turn")
        XCTAssertTrue(tilted.isLowerBound)
    }

    // MARK: Face on: crossover

    func testFaceOnSingleFrameCrossoverNeverSpikesPastAboutNinety() throws {
        let k = SwingKeyframes(address: 2, top: 20, impact: 30, finish: 38)
        // Address gap 0.06; at the top it narrows to 0.03 (about half), with one frame flipped to -0.04.
        func gap(_ i: Int) -> Double {
            switch i {
            case ..<3: return 0.06
            case 18...22: return 0.03
            default: return 0.05
            }
        }
        let clean = try XCTUnwrap(SwingTurnMath.faceOn(frames: shoulderFrames(count: 40, gap: gap), pair: (.leftShoulder, .rightShoulder), aspect: aspect, keyframes: k))
        let glitched = try XCTUnwrap(SwingTurnMath.faceOn(
            frames: shoulderFrames(count: 40) { $0 == 20 ? -0.04 : gap($0) },
            pair: (.leftShoulder, .rightShoulder), aspect: aspect, keyframes: k))
        XCTAssertLessThanOrEqual(clean.degrees, 90.001)
        XCTAssertEqual(glitched.degrees, clean.degrees, accuracy: 0.001)
        // Even two glitched frames in the window leave the median alone.
        let twice = try XCTUnwrap(SwingTurnMath.faceOn(
            frames: shoulderFrames(count: 40) { [19, 20].contains($0) ? -0.04 : gap($0) },
            pair: (.leftShoulder, .rightShoulder), aspect: aspect, keyframes: k))
        XCTAssertEqual(twice.degrees, clean.degrees, accuracy: 0.001)
    }

    func testFaceOnNearOverlapReadsAboutNinetyNotPastIt() throws {
        let k = SwingKeyframes(address: 2, top: 20, impact: 30, finish: 38)
        // Persistent small crossing (gap -0.02 of an address gap of 0.06) is inside the residual separation: "about 90 or more".
        let reading = try XCTUnwrap(SwingTurnMath.faceOn(
            frames: shoulderFrames(count: 40) { 18...22 ~= $0 ? -0.02 : ($0 < 3 ? 0.06 : 0.05) },
            pair: (.leftShoulder, .rightShoulder), aspect: aspect, keyframes: k))
        XCTAssertEqual(reading.degrees, 90, accuracy: 0.001)
        XCTAssertTrue(reading.isLowerBound)
    }

    func testFaceOnLargePersistentCrossingReadsPastNinety() throws {
        let k = SwingKeyframes(address: 2, top: 20, impact: 30, finish: 38)
        let reading = try XCTUnwrap(SwingTurnMath.faceOn(
            frames: shoulderFrames(count: 40) { 17...23 ~= $0 ? -0.05 : ($0 < 3 ? 0.06 : 0.05) },
            pair: (.leftShoulder, .rightShoulder), aspect: aspect, keyframes: k))
        XCTAssertGreaterThan(reading.degrees, 95)
    }

    // MARK: Camera view override

    func testOverrideReturnsTheRequestedViewAndSaysWhoChoseIt() throws {
        let capture = SampleSwingSequence.capture(.clean)
        let auto = try SwingBiomechanicsAnalyzer.analyze(capture)
        XCTAssertEqual(auto.cameraView, .downTheLine)
        XCTAssertEqual(auto.cameraViewSource, .auto)
        XCTAssertEqual(try SwingBiomechanicsAnalyzer.analyze(capture, cameraView: nil), auto)

        let forced = try SwingBiomechanicsAnalyzer.analyze(capture, cameraView: .faceOn)
        XCTAssertEqual(forced.cameraView, .faceOn)
        XCTAssertEqual(forced.cameraViewSource, .manual)
        XCTAssertNil(forced.metric(.hipTurnAtTop), "face on does not measure hip turn")
        XCTAssertNotNil(forced.metric(.hipSlideTowardTarget))
        XCTAssertNil(forced.metric(.hipShiftTowardBall))
        XCTAssertEqual(forced.keyframes, auto.keyframes)

        let same = try SwingBiomechanicsAnalyzer.analyze(capture, cameraView: .downTheLine)
        XCTAssertEqual(same.cameraViewSource, .manual)
        XCTAssertEqual(same.metrics, auto.metrics)
        XCTAssertFalse(same.notes.contains { $0.contains("You chose") })
    }

    func testBothViewsAnalyzeTheSampleTheAppShowsFirst() throws {
        // The Swing Coach screen starts on this sample and lets the golfer switch the view without re-importing.
        for view in [nil, SwingCameraView.downTheLine, .faceOn] {
            let report = try SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.preview, cameraView: view)
            XCTAssertTrue(report.keyframes.isStrictlyOrdered)
            XCTAssertEqual(report.cameraView, view ?? .downTheLine)
        }
    }

    // MARK: Keyframes ignore a setup waggle

    func testKeyframesIgnoreAWaggleBeforeTheSwing() throws {
        let base = SampleSwingSequence.capture(.clean)
        let baseKeyframes = try SwingKeyframeDetector.detect(base.frames, aspectRatio: aspect)
        // 2.0 s of waggle first: the hands rise 0.06 and fall back three times, then settle for 0.5 s.
        let waggleFrames = 60
        let shift = Double(waggleFrames) / SampleSwingSequence.framesPerSecond
        var frames: [SwingPoseFrame] = []
        for i in 0..<waggleFrames {
            var joints = base.frames[0].joints
            let lift = i < 45 ? 0.06 * abs(sin(Double(i) / 45 * 3 * Double.pi)) : 0
            for wrist in [SwingJoint.leftWrist, .rightWrist] { joints[wrist]?.y -= lift }
            frames.append(SwingPoseFrame(timestamp: Double(i) / SampleSwingSequence.framesPerSecond, joints: joints))
        }
        frames += base.frames.map { SwingPoseFrame(timestamp: $0.timestamp + shift, joints: $0.joints) }
        let k = try SwingKeyframeDetector.detect(frames, aspectRatio: aspect)
        XCTAssertTrue(k.isStrictlyOrdered)
        XCTAssertEqual(k.top, baseKeyframes.top + waggleFrames, accuracy: 2)
        XCTAssertEqual(k.impact, baseKeyframes.impact + waggleFrames, accuracy: 2)
        XCTAssertGreaterThanOrEqual(k.address, waggleFrames - 2, "address is the still frame just before the backswing")
        let tempo = try XCTUnwrap(SwingBiomechanicsAnalyzer.analyze(SwingCapture(frames: frames, aspectRatio: aspect, isSampleData: false)).metric(.tempoRatio)).value
        XCTAssertEqual(tempo, 3, accuracy: 0.5)
    }

    func testImpactIsNotBeforeTheHandsReachBallHeight() throws {
        let capture = SampleSwingSequence.capture(.clean)
        let k = try SwingKeyframeDetector.detect(capture.frames, aspectRatio: aspect)
        let ys = capture.frames[k.top...k.finish].compactMap { $0.hands?.y }
        let impactY = try XCTUnwrap(capture.frames[k.impact].hands?.y)
        let lowest = try XCTUnwrap(ys.max())
        XCTAssertGreaterThan(impactY, capture.frames[k.top].hands!.y + 0.9 * (lowest - capture.frames[k.top].hands!.y))
    }

    // MARK: Head travel ignores a nod at the top

    func testHeadTravelIgnoresAHeadNodAtTheTop() throws {
        let capture = SampleSwingSequence.capture(.clean)
        let clean = try SwingBiomechanicsAnalyzer.analyze(capture)
        let top = clean.keyframes.top
        let frames = capture.frames.enumerated().map { index, frame -> SwingPoseFrame in
            guard abs(index - top) <= 3, var nose = frame.joints[.nose] else { return frame }
            var joints = frame.joints
            nose.y -= 0.05
            joints[.nose] = nose
            return SwingPoseFrame(timestamp: frame.timestamp, joints: joints)
        }
        let nodded = try SwingBiomechanicsAnalyzer.analyze(SwingCapture(frames: frames, aspectRatio: aspect, isSampleData: true))
        XCTAssertEqual(try XCTUnwrap(nodded.metric(.headVerticalTravel)).value, try XCTUnwrap(clean.metric(.headVerticalTravel)).value, accuracy: 0.2)
        XCTAssertNil(nodded.finding(.headMovement))
    }

    // MARK: Face-on scale

    func testFaceOnInchesComeFromTheAddressShoulderWidth() throws {
        // Face on, the shoulder gap at address is the 16 in, so a 0.1 hip slide with a 0.2 shoulder gap is 8 in.
        let report = try SwingBiomechanicsAnalyzer.analyze(narrowedFaceOn())
        let slide = try XCTUnwrap(report.metric(.hipSlideTowardTarget)).value
        XCTAssertEqual(slide, 8, accuracy: 0.5)
    }

    /// 30 fps face-on clip: shoulder gap 0.2 (height units) at address, hips slide 0.1 toward +x from address to impact.
    private func narrowedFaceOn() -> SwingCapture {
        let rate = SampleSwingSequence.framesPerSecond
        var frames: [SwingPoseFrame] = []
        for i in 0..<60 {
            let t = Double(i) / rate
            // Address to 0.4 s, top at 1.2 s, impact at 1.5 s, finish at 1.9 s.
            let handY: Double
            let handX: Double
            let slide: Double
            switch t {
            case ..<0.4: handY = 0.6; handX = 0.25; slide = 0
            case ..<1.2: let u = (t - 0.4) / 0.8; handY = 0.6 - 0.35 * u; handX = 0.25 - 0.12 * u; slide = 0
            case ..<1.5: let u = (t - 1.2) / 0.3; handY = 0.25 + 0.35 * u * u; handX = 0.13 + 0.12 * u; slide = 0.1 * u
            default: let u = min(1, (t - 1.5) / 0.4); handY = 0.6 - 0.4 * u; handX = 0.25 + 0.1 * u; slide = 0.1
            }
            let hipX = 0.25 + slide
            let gap = 0.2
            frames.append(SwingPoseFrame(timestamp: t, joints: [
                .nose: NormalizedPoint(x: hipX / aspect, y: 0.2),
                .leftShoulder: NormalizedPoint(x: (hipX + gap / 2) / aspect, y: 0.3),
                .rightShoulder: NormalizedPoint(x: (hipX - gap / 2) / aspect, y: 0.3),
                .leftHip: NormalizedPoint(x: (hipX + 0.06) / aspect, y: 0.6),
                .rightHip: NormalizedPoint(x: (hipX - 0.06) / aspect, y: 0.6),
                .leftWrist: NormalizedPoint(x: (handX + 0.005) / aspect, y: handY),
                .rightWrist: NormalizedPoint(x: (handX - 0.005) / aspect, y: handY),
            ]))
        }
        return SwingCapture(frames: frames, aspectRatio: aspect, isSampleData: false)
    }

    // MARK: Old saved reports

    func testReportsSavedBeforeTheNewFieldsStillDecode() throws {
        let report = try SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.capture(.clean))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(report)) as? [String: Any])
        json.removeValue(forKey: "cameraViewSource")
        json.removeValue(forKey: "cameraView")
        let metrics = try XCTUnwrap(json["metrics"] as? [[String: Any]]).map { metric -> [String: Any] in
            var copy = metric
            copy.removeValue(forKey: "isLowerBound")
            return copy
        }
        json["metrics"] = metrics
        let decoded = try JSONDecoder().decode(SwingAnalysisReport.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.cameraViewSource)
        XCTAssertNil(decoded.cameraView)
        XCTAssertTrue(decoded.metrics.allSatisfy { $0.isLowerBound == nil })
        XCTAssertEqual(decoded.metric(.shoulderTurnAtTop)?.formattedValue, "90°")
        // The advisor still answers an old report, with generic turn-angle wording.
        let tour = SwingCoachAdvisor.answer(.tourComparison, report: decoded)
        XCTAssertTrue(tour.body.contains { $0.contains("estimates") })
        XCTAssertFalse(SwingCoachAdvisor.answer(.overview, report: decoded).body.first?.contains("camera") ?? true)
    }

    // MARK: Advisor wording

    func testTourComparisonWordingFollowsTheCameraView() throws {
        let dtl = SwingCoachAdvisor.answer(.tourComparison, report: try SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.capture(.clean)))
        XCTAssertTrue(dtl.body.contains { $0.contains("Down the line") && $0.contains("reads as about 90°") })
        let faceOn = SwingCoachAdvisor.answer(.tourComparison, report: try SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.capture(.clean), cameraView: .faceOn))
        XCTAssertTrue(faceOn.body.contains { $0.contains("Face on") && $0.contains("Hip turn is not measured face on") })
        for answer in [dtl, faceOn] {
            XCTAssertFalse(answer.body.contains { $0.contains("turns past 90° read as 90°") })
        }
    }

    func testOverviewNamesTheCameraAndWhoChoseIt() throws {
        let capture = SampleSwingSequence.capture(.clean)
        let auto = SwingCoachAdvisor.answer(.overview, report: try SwingBiomechanicsAnalyzer.analyze(capture))
        XCTAssertEqual(auto.body.first, "Shoulder turn at top: about 90° or more (camera: Down the line).")
        let manual = SwingCoachAdvisor.answer(.overview, report: try SwingBiomechanicsAnalyzer.analyze(capture, cameraView: .downTheLine))
        XCTAssertEqual(manual.body.first, "Shoulder turn at top: about 90° or more (camera: Down the line, set by you).")
    }
}
