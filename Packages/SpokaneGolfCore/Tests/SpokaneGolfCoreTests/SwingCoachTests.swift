import XCTest
@testable import SpokaneGolfCore

final class SwingCoachTests: XCTestCase {
    private var clean: SwingCapture { SampleSwingSequence.capture(.clean) }
    private var faulted: SwingCapture { SampleSwingSequence.capture(.earlyExtension) }

    // MARK: Keyframes

    func testKeyframesAreOrderedAndNearTheModelledTimes() throws {
        for capture in [clean, faulted] {
            let k = try SwingKeyframeDetector.detect(capture.frames, aspectRatio: capture.aspectRatio)
            XCTAssertTrue(k.isStrictlyOrdered)
            XCTAssertLessThan(k.address, k.top)
            XCTAssertLessThan(k.top, k.impact)
            XCTAssertLessThan(k.impact, k.finish)
            XCTAssertLessThan(k.finish, capture.frames.count)
        }
        // Clean sample: address ends at 0.40 s, top at 1.18 s, impact at 1.44 s, finish at 1.84 s.
        let k = try SwingKeyframeDetector.detect(clean.frames, aspectRatio: clean.aspectRatio)
        let t = { (i: Int) in self.clean.frames[i].timestamp }
        XCTAssertEqual(t(k.address), 0.40, accuracy: 0.05)
        XCTAssertEqual(t(k.top), 1.18, accuracy: 0.05)
        XCTAssertEqual(t(k.impact), 1.44, accuracy: 0.05)
        XCTAssertEqual(t(k.finish), 1.84, accuracy: 0.10)
    }

    func testKeyframeDetectionIsDeterministic() throws {
        let a = try SwingBiomechanicsAnalyzer.analyze(faulted)
        let b = try SwingBiomechanicsAnalyzer.analyze(faulted)
        XCTAssertEqual(a, b)
    }

    func testTopIsTheHighestBackswingHandPoint() throws {
        let k = try SwingKeyframeDetector.detect(clean.frames, aspectRatio: clean.aspectRatio)
        let ys = clean.frames[k.address...k.impact].compactMap { $0.hands?.y }
        let topY = try XCTUnwrap(clean.frames[k.top].hands?.y)
        XCTAssertEqual(topY, try XCTUnwrap(ys.min()), accuracy: 0.01)
    }

    // MARK: Early extension

    func testEarlyExtensionIsMeasuredInInchesAndRecommendsTheWallDrill() throws {
        let report = try SwingBiomechanicsAnalyzer.analyze(faulted)
        let shift = try XCTUnwrap(report.metric(.hipShiftTowardBall))
        XCTAssertEqual(shift.value, 4.5, accuracy: 0.3)
        XCTAssertEqual(shift.unit, .inches)
        XCTAssertEqual(shift.status, .above)
        let finding = try XCTUnwrap(report.finding(.earlyExtension))
        XCTAssertEqual(report.biggestFault?.fault, .earlyExtension)
        XCTAssertEqual(finding.drill.kind, .wallDrill)
        XCTAssertEqual(finding.phase, .impact)
        XCTAssertTrue(finding.overlays.contains(.hipShiftArrow))
        XCTAssertTrue(finding.overlays.contains(.addressLine))
        XCTAssertEqual(report.drills.first?.kind, .wallDrill)
    }

    func testCleanSwingHasNoEarlyExtension() throws {
        let report = try SwingBiomechanicsAnalyzer.analyze(clean)
        XCTAssertNil(report.finding(.earlyExtension))
        XCTAssertEqual(try XCTUnwrap(report.metric(.hipShiftTowardBall)).value, 0.5, accuracy: 0.3)
    }

    func testEarlyExtensionIsFoundWhenTheGolferFacesTheOtherWay() throws {
        // Mirror the frame (a left-handed golfer, or the camera on the other side): the ball is now toward smaller x.
        let mirrored = SwingCapture(
            frames: faulted.frames.map { frame in
                SwingPoseFrame(timestamp: frame.timestamp, joints: Dictionary(uniqueKeysWithValues: SwingJoint.allCases.compactMap { joint in
                    frame[joint].map { (joint, NormalizedPoint(x: 1 - $0.x, y: $0.y)) }
                }))
            },
            aspectRatio: faulted.aspectRatio, isSampleData: true
        )
        let report = try SwingBiomechanicsAnalyzer.analyze(mirrored)
        XCTAssertEqual(report.overlay.ballDirection, -1)
        XCTAssertEqual(try XCTUnwrap(report.metric(.hipShiftTowardBall)).value, 4.5, accuracy: 0.3)
        XCTAssertNotNil(report.finding(.earlyExtension))
    }

    func testWallLineSitsBehindTheAddressLine() throws {
        let report = try SwingBiomechanicsAnalyzer.analyze(faulted)
        let address = try XCTUnwrap(report.overlay.addressLineX)
        let wall = try XCTUnwrap(report.overlay.wallLineX)
        XCTAssertLessThan(wall, address, "ball is toward +x, so the wall is toward -x")
    }

    // MARK: Tour ranges

    func testTourReferenceRanges() {
        XCTAssertEqual(TourReferenceRange.shoulderTurn.lower, 85)
        XCTAssertEqual(TourReferenceRange.shoulderTurn.upper, 105)
        XCTAssertEqual(TourReferenceRange.hipTurn.lower, 40)
        XCTAssertEqual(TourReferenceRange.hipTurn.upper, 55)
        XCTAssertTrue(TourReferenceRange.tempo.contains(3.0))
    }

    func testShoulderAndHipTurnAreComparedWithTourRanges() throws {
        let good = try SwingBiomechanicsAnalyzer.analyze(clean)
        XCTAssertEqual(try XCTUnwrap(good.metric(.shoulderTurnAtTop)).value, 90, accuracy: 3)
        XCTAssertEqual(try XCTUnwrap(good.metric(.hipTurnAtTop)).value, 47, accuracy: 3)
        XCTAssertEqual(good.metric(.shoulderTurnAtTop)?.status, .inRange)
        XCTAssertEqual(good.metric(.hipTurnAtTop)?.status, .inRange)

        let bad = try SwingBiomechanicsAnalyzer.analyze(faulted)
        XCTAssertEqual(try XCTUnwrap(bad.metric(.shoulderTurnAtTop)).value, 72, accuracy: 3)
        XCTAssertEqual(try XCTUnwrap(bad.metric(.hipTurnAtTop)).value, 36, accuracy: 3)
        XCTAssertEqual(bad.metric(.shoulderTurnAtTop)?.status, .below)
        XCTAssertEqual(bad.metric(.hipTurnAtTop)?.status, .below)
        XCTAssertEqual(bad.finding(.shortShoulderTurn)?.drill.kind, .turnInABarrel)
        XCTAssertNotNil(bad.finding(.shortHipTurn))
    }

    func testOverRotatedHipsAreFlagged() throws {
        var settings = SampleSwingSequence.Settings.clean
        settings.hipTurnAtTop = 62
        let report = try SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.capture(settings: settings))
        XCTAssertEqual(report.metric(.hipTurnAtTop)?.status, .above)
        XCTAssertNotNil(report.finding(.overRotatedHips))
    }

    /// Past about 64° the hip line is as wide as the clip itself ever shows it, so the number is uncertain: it reads as
    /// "or more" and raises no over-rotation fault (no confidently wrong red number).
    func testSaturatedHipTurnIsALowerBoundAndRaisesNoFault() throws {
        var settings = SampleSwingSequence.Settings.clean
        settings.hipTurnAtTop = 70
        let report = try SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.capture(settings: settings))
        XCTAssertEqual(report.metric(.hipTurnAtTop)?.isLowerBound, true)
        XCTAssertNil(report.finding(.overRotatedHips))
        XCTAssertTrue(report.notes.contains { $0.contains("hip turn reads") })
    }

    func testTempoAndHeadStability() throws {
        let good = try SwingBiomechanicsAnalyzer.analyze(clean)
        // Tempo now starts at the takeaway, not Address, so the sample's slow smoothstep start reads a little under 3.
        XCTAssertEqual(try XCTUnwrap(good.metric(.tempoRatio)).value, 3.0, accuracy: 0.5)
        XCTAssertLessThan(try XCTUnwrap(good.metric(.headVerticalTravel)).value, 2)

        let bad = try SwingBiomechanicsAnalyzer.analyze(faulted)
        XCTAssertLessThan(try XCTUnwrap(bad.metric(.tempoRatio)).value, 2.5)
        XCTAssertEqual(bad.finding(.quickTempo)?.drill.kind, .tempoThreeToOne)
        XCTAssertEqual(try XCTUnwrap(bad.metric(.headVerticalTravel)).value, 3.0, accuracy: 0.4)
        XCTAssertNotNil(bad.finding(.headMovement))
        XCTAssertTrue(bad.finding(.headMovement)?.detail.contains("rises") ?? false)
    }

    func testSlowTempoIsFlagged() throws {
        var settings = SampleSwingSequence.Settings.clean
        settings.backswingSeconds = 1.3
        let report = try SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.capture(settings: settings))
        XCTAssertNotNil(report.finding(.slowTempo))
    }

    // MARK: Score

    func testCleanSwingScoresClearlyHigherThanFaultedSwing() throws {
        let good = try SwingBiomechanicsAnalyzer.analyze(clean)
        let bad = try SwingBiomechanicsAnalyzer.analyze(faulted)
        XCTAssertGreaterThanOrEqual(good.swingScore, 90)
        XCTAssertLessThanOrEqual(bad.swingScore, 65)
        XCTAssertTrue(good.findings.isEmpty)
        // A fault's severity is the points it costs the weighted score (each rounded to a whole point).
        XCTAssertEqual(Double(bad.swingScore), Double(100 - bad.findings.map(\.severity).reduce(0, +)), accuracy: Double(bad.findings.count))
        XCTAssertTrue((0...100).contains(bad.swingScore))
    }

    func testFindingsAreRankedBySeverityAndDrillsAreUnique() throws {
        let bad = try SwingBiomechanicsAnalyzer.analyze(faulted)
        XCTAssertEqual(bad.findings.map(\.severity), bad.findings.map(\.severity).sorted(by: >))
        XCTAssertEqual(Set(bad.drills.map(\.kind)).count, bad.drills.count)
    }

    // MARK: Coach answers

    func testCoachAnswersAllFourPrompts() throws {
        let bad = try SwingBiomechanicsAnalyzer.analyze(faulted)

        let overview = SwingCoachAdvisor.answer(.overview, report: bad)
        XCTAssertEqual(overview.headline, "Swing score \(bad.swingScore) of 100")
        // The overview always leads with the shoulder turn and the camera view it was read from.
        XCTAssertTrue(overview.body.first?.hasPrefix("Shoulder turn at top: about 72°") ?? false)
        XCTAssertTrue(overview.body.first?.contains("(camera: Down the line)") ?? false)
        XCTAssertTrue(overview.body.dropFirst().first?.contains("early extension") ?? false)
        XCTAssertEqual(overview.focusPhase, .impact)

        let fault = SwingCoachAdvisor.answer(.biggestFault, report: bad)
        XCTAssertEqual(fault.headline, "Early extension")
        XCTAssertEqual(fault.focusPhase, .impact)
        XCTAssertTrue(fault.overlays.contains(.hipShiftArrow))

        let drill = SwingCoachAdvisor.answer(.drillCue, report: bad)
        XCTAssertEqual(drill.headline, "Wall drill")
        XCTAssertTrue(drill.overlays.contains(.wallLine))
        XCTAssertTrue(drill.body.contains { $0.hasPrefix("Cue:") })

        let tour = SwingCoachAdvisor.answer(.tourComparison, report: bad)
        XCTAssertEqual(tour.focusPhase, .top)
        XCTAssertTrue(tour.overlays.contains(.turnAngles))
        XCTAssertTrue(tour.body.contains { $0.contains("Shoulder turn at top") && $0.contains("85–105°") })
        XCTAssertTrue(tour.body.contains { $0.contains("Hip turn at top") && $0.contains("40–55°") })

        for prompt in SwingCoachPrompt.allCases {
            let answer = SwingCoachAdvisor.answer(prompt, report: bad)
            XCTAssertEqual(answer.prompt, prompt)
            XCTAssertFalse(answer.headline.isEmpty)
            XCTAssertFalse(answer.body.isEmpty)
        }
    }

    func testCoachAnswersForACleanSwing() throws {
        let good = try SwingBiomechanicsAnalyzer.analyze(clean)
        XCTAssertEqual(SwingCoachAdvisor.answer(.biggestFault, report: good).headline, "No major fault found")
        XCTAssertEqual(SwingCoachAdvisor.answer(.drillCue, report: good).headline, "3 to 1 tempo drill")
        XCTAssertTrue(SwingCoachAdvisor.answer(.overview, report: good).body.contains { $0.contains("Nothing measured") })
    }

    func testPillTitles() {
        XCTAssertEqual(SwingCoachPrompt.allCases.map(\.pillTitle), ["How's my swing?", "Biggest fault?", "Drill for it", "Coaching compare"])
    }

    func testQuickAskJumpsToKeyframeAndTogglesOverlays() throws {
        let bad = try SwingBiomechanicsAnalyzer.analyze(faulted)
        var session = SwingCoachSessionState()
        XCTAssertEqual(session.selectedPhase, .address)
        XCTAssertEqual(session.visibleOverlays, SwingCoachSessionState.defaultOverlays)

        let answer = try XCTUnwrap(session.ask(.drillCue, report: bad))
        XCTAssertEqual(session.activePrompt, .drillCue)
        XCTAssertEqual(session.selectedPhase, answer.focusPhase)
        XCTAssertEqual(session.visibleOverlays, Set(answer.overlays))

        session.ask(.tourComparison, report: bad)
        XCTAssertEqual(session.selectedPhase, .top)
        XCTAssertTrue(session.visibleOverlays.contains(.turnAngles))

        XCTAssertNil(session.ask(.tourComparison, report: bad), "asking again clears the question")
        XCTAssertNil(session.activePrompt)
        XCTAssertEqual(session.visibleOverlays, SwingCoachSessionState.defaultOverlays)

        session.toggle(.wallLine)
        XCTAssertTrue(session.visibleOverlays.contains(.wallLine))
        session.toggle(.wallLine)
        XCTAssertFalse(session.visibleOverlays.contains(.wallLine))

        let data = try JSONEncoder().encode(session)
        XCTAssertEqual(try JSONDecoder().decode(SwingCoachSessionState.self, from: data), session)
    }

    // MARK: Sample labelling

    func testSampleIsLabelled() {
        XCTAssertTrue(SampleSwingSequence.preview.isSampleData)
        XCTAssertEqual(SampleSwingSequence.label, "Sample swing — import a video clip to analyze your own swing")
        XCTAssertTrue((try? SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.preview))?.isSampleData ?? false)
    }

    // MARK: Edge cases

    func testEmptyAndShortClipsFailCleanly() {
        XCTAssertThrowsError(try SwingBiomechanicsAnalyzer.analyze(SwingCapture(frames: [], aspectRatio: 1, isSampleData: false))) {
            XCTAssertEqual($0 as? SwingAnalysisError, .notEnoughFrames(0))
        }
        let short = SwingCapture(frames: Array(faulted.frames.prefix(5)), aspectRatio: faulted.aspectRatio, isSampleData: false)
        XCTAssertThrowsError(try SwingBiomechanicsAnalyzer.analyze(short)) {
            XCTAssertEqual($0 as? SwingAnalysisError, .notEnoughFrames(5))
        }
        XCTAssertFalse(SwingAnalysisError.notEnoughFrames(5).message.isEmpty)
    }

    func testNoWristsMeansHandsNotTracked() {
        let frames = faulted.frames.map { SwingPoseFrame(timestamp: $0.timestamp, joints: [.nose: $0.head!]) }
        XCTAssertThrowsError(try SwingBiomechanicsAnalyzer.analyze(SwingCapture(frames: frames, aspectRatio: 0.5625, isSampleData: false))) {
            XCTAssertEqual($0 as? SwingAnalysisError, .handsNotTracked)
        }
    }

    func testStillClipHasNoKeyframes() {
        let still = (0..<30).map { i in SwingPoseFrame(timestamp: Double(i) / 30, joints: faulted.frames[0].joints) }
        XCTAssertThrowsError(try SwingBiomechanicsAnalyzer.analyze(SwingCapture(frames: still, aspectRatio: 0.5625, isSampleData: false))) {
            XCTAssertEqual($0 as? SwingAnalysisError, .keyframesNotFound)
        }
    }

    func testMissingHipsAtAddressMeansBodyNotTracked() {
        let frames = faulted.frames.map { frame in
            SwingPoseFrame(timestamp: frame.timestamp, joints: frame.joints.filter { $0.key != .leftHip && $0.key != .rightHip })
        }
        XCTAssertThrowsError(try SwingBiomechanicsAnalyzer.analyze(SwingCapture(frames: frames, aspectRatio: 0.5625, isSampleData: false))) {
            XCTAssertEqual($0 as? SwingAnalysisError, .bodyNotTracked)
        }
    }

    func testMissingHeadSkipsOnlyTheHeadMetric() throws {
        let frames = faulted.frames.map { frame in
            SwingPoseFrame(timestamp: frame.timestamp, joints: frame.joints.filter { $0.key != .nose })
        }
        let report = try SwingBiomechanicsAnalyzer.analyze(SwingCapture(frames: frames, aspectRatio: 0.5625, isSampleData: false))
        XCTAssertNil(report.metric(.headVerticalTravel))
        XCTAssertNotNil(report.metric(.hipShiftTowardBall))
        XCTAssertTrue(report.notes.contains { $0.contains("head") })
    }

    func testDroppedWristFramesAreInterpolated() throws {
        // Lose every third frame's wrists (motion blur); keyframes and early extension must still be found.
        let frames = faulted.frames.enumerated().map { index, frame in
            index % 3 == 1
                ? SwingPoseFrame(timestamp: frame.timestamp, joints: frame.joints.filter { $0.key != .leftWrist && $0.key != .rightWrist })
                : frame
        }
        let report = try SwingBiomechanicsAnalyzer.analyze(SwingCapture(frames: frames, aspectRatio: 0.5625, isSampleData: false))
        XCTAssertTrue(report.keyframes.isStrictlyOrdered)
        XCTAssertNotNil(report.finding(.earlyExtension))
    }

    func testSingleWristIsEnoughForHands() {
        let frame = SwingPoseFrame(timestamp: 0, joints: [.leftWrist: NormalizedPoint(x: 0.4, y: 0.6)])
        XCTAssertEqual(frame.hands, NormalizedPoint(x: 0.4, y: 0.6))
        XCTAssertNil(frame.hipCenter)
    }

    func testFramesClampOutOfRangeAndDropNonFinitePoints() {
        let frame = SwingPoseFrame(timestamp: 0, joints: [
            .nose: NormalizedPoint(x: -0.2, y: 1.4),
            .leftWrist: NormalizedPoint(x: .nan, y: 0.5),
        ])
        XCTAssertEqual(frame.head, NormalizedPoint(x: 0, y: 1))
        XCTAssertNil(frame.leftWrist)
    }

    func testCaptureSortsFramesAndRejectsBadAspect() {
        let a = SwingPoseFrame(timestamp: 0.2, joints: [:])
        let b = SwingPoseFrame(timestamp: 0.1, joints: [:])
        let capture = SwingCapture(frames: [a, b], aspectRatio: 0, isSampleData: false)
        XCTAssertEqual(capture.frames.map(\.timestamp), [0.1, 0.2])
        XCTAssertEqual(capture.aspectRatio, 1)
    }
}
