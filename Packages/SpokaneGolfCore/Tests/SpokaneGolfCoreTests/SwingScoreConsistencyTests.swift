import XCTest
@testable import SpokaneGolfCore

/// The swing score must agree across camera views (same swing filmed twice read 50 down the line and 70 face on
/// on a real phone), a reading that is likely a measurement artifact must never move the score or raise a finding,
/// and the colour of a metric must follow the number on screen.
final class SwingScoreConsistencyTests: XCTestCase {
    private let aspect = SampleSwingSequence.aspectRatio
    private var shoulderWidth: Double { SampleSwingSequence.torsoLength * SwingBiomechanicsAnalyzer.shoulderWidthToTorsoRatio }
    private var hipWidth: Double { SampleSwingSequence.torsoLength * SwingBiomechanicsAnalyzer.hipWidthToTorsoRatio }

    // MARK: Same synthetic swing, both views (the render pattern from SwingCameraViewTests)

    /// Face-on gap for a turn: width·cos(turn) plus Vision's residual separation.
    private func faceOnGap(turn: Double, width: Double) -> Double {
        let c = cos(turn * Double.pi / 180)
        let rho = SwingTurnMath.faceOnResidualSeparation
        return width * (c * c * (1 - rho * rho) + rho * rho).squareRoot()
    }

    private func faceOn(_ settings: SampleSwingSequence.Settings) -> SwingCapture {
        let base = SampleSwingSequence.capture(settings: settings)
        let frames = base.frames.map { frame -> SwingPoseFrame in
            var joints = frame.joints
            func redo(_ l: SwingJoint, _ r: SwingJoint, width: Double) {
                guard let a = joints[l], let b = joints[r] else { return }
                let turn = asin(min(1, max(-1, (a.x - b.x) * aspect / width))) * 180 / Double.pi
                let cx = (a.x + b.x) / 2, cy = (a.y + b.y) / 2
                let half = faceOnGap(turn: turn, width: width * 1.1) / 2 / aspect
                joints[l] = NormalizedPoint(x: cx + half, y: a.y == b.y ? cy : a.y)
                joints[r] = NormalizedPoint(x: cx - half, y: a.y == b.y ? cy : b.y)
            }
            redo(.leftShoulder, .rightShoulder, width: shoulderWidth)
            redo(.leftHip, .rightHip, width: hipWidth)
            return SwingPoseFrame(timestamp: frame.timestamp, joints: joints)
        }
        return SwingCapture(frames: frames, aspectRatio: aspect, isSampleData: false)
    }

    func testSameSyntheticSwingScoresTheSameInBothViews() throws {
        for (name, settings) in [("clean", SampleSwingSequence.Settings.clean), ("earlyExtension", .earlyExtension)] {
            let dtl = try SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.capture(settings: settings))
            let fo = try SwingBiomechanicsAnalyzer.analyze(faceOn(settings))
            XCTAssertEqual(dtl.cameraView, .downTheLine)
            XCTAssertEqual(fo.cameraView, .faceOn)
            print("SYNTH \(name) | DTL \(dtl.swingScore) | FO \(fo.swingScore)")
            for r in [dtl, fo] { print("  ", r.metrics.map { "\($0.kind.rawValue)=\($0.formattedValue)/\($0.displayState.rawValue)" }.joined(separator: " ")) }
            // A swing whose shared metrics are good agrees within 5. The faulted sample also has two faults only down the
            // line can see (early extension, short hips), which face on cannot, so it may read lower down the line.
            XCTAssertEqual(Double(dtl.swingScore), Double(fo.swingScore), accuracy: name == "clean" ? 5 : 10, name)
        }
    }

    // MARK: Real fixtures

    private func fixtureReports() throws -> [(name: String, report: SwingAnalysisReport)] {
        try SwingRealClipTests.clips.map { ($0.name, try SwingBiomechanicsAnalyzer.analyze(SwingFixtures.capture($0.name))) }
    }

    private func shown(_ report: SwingAnalysisReport, _ kind: SwingMetricKind) -> String {
        guard let m = report.metric(kind) else { return "-" }
        return m.formattedValue.replacingOccurrences(of: " in", with: "").replacingOccurrences(of: "°", with: "").replacingOccurrences(of: ":1", with: "")
    }

    /// Prints the table (run with `swift test --filter SwingScoreConsistencyTests/testPrintFixtureScoreTable`).
    func testPrintFixtureScoreTable() throws {
        for (name, r) in try fixtureReports() {
            let k = r.keyframes
            let scored = r.metrics.filter { $0.displayState != .informational }.map { $0.kind.rawValue }
            let info = r.metrics.filter { $0.displayState == .informational }.map { $0.kind.rawValue }
            print("TABLE \(name) | \(r.cameraView?.title ?? "?") | \(k.address)/\(k.top)/\(k.impact)/\(k.finish) | shoulder \(shown(r, .shoulderTurnAtTop)) | hip \(shown(r, .hipTurnAtTop)) | shift \(shown(r, .hipShiftTowardBall)) | slide \(shown(r, .hipSlideTowardTarget)) | head \(shown(r, .headVerticalTravel)) | tempo \(shown(r, .tempoRatio)) | score \(r.swingScore) | scored \(scored) | informational \(info) | findings \(r.findings.map(\.fault.rawValue))")
        }
    }

    func testFixtureScoresAgreeAcrossViewsAndNoArtifactTouchesTheScore() throws {
        let reports = try fixtureReports()
        var dtl: [Double] = [], fo: [Double] = []
        for (name, r) in reports {
            XCTAssertTrue((80...100).contains(r.swingScore), "\(name) scored \(r.swingScore)")
            (r.cameraView == .downTheLine ? { dtl.append(Double(r.swingScore)) } : { fo.append(Double(r.swingScore)) })()
            // Every artifact reading is informational, excluded from the score and raises no finding.
            for m in r.metrics {
                let isLowerBoundGuess = m.isLowerBound == true && !(m.kind == .shoulderTurnAtTop && m.status == .inRange)
                let isArtifact = isLowerBoundGuess
                    || (m.kind == .hipShiftTowardBall && abs(m.value) > SwingReliability.maximumHipShiftInches)
                    || (m.kind == .tempoRatio && !SwingReliability.tempoRange.contains(m.value))
                    || (m.kind == .headVerticalTravel && m.value > SwingReliability.maximumHeadTravelInches)
                if isArtifact {
                    XCTAssertEqual(m.displayState, .informational, "\(name) \(m.kind)")
                    XCTAssertNotNil(m.informationalReason, "\(name) \(m.kind)")
                }
                if m.displayState == .informational {
                    XCTAssertNil(SwingScoring.shortfall(m), "\(name) \(m.kind)")
                    let faults = SwingFaultKind.allCases.filter { SwingBiomechanicsAnalyzer.metricKind(for: $0) == m.kind }
                    for fault in faults { XCTAssertNil(r.finding(fault), "\(name) \(m.kind) raised \(fault)") }
                }
            }
            XCTAssertEqual(r.metric(.hipSlideTowardTarget)?.displayState ?? .informational, .informational, name)
            XCTAssertEqual(SwingScoring.score(r.metrics), r.swingScore, name)
        }
        XCTAssertEqual(dtl.count, 5)
        XCTAssertEqual(fo.count, 6)
        let dtlMean = dtl.reduce(0, +) / Double(dtl.count), foMean = fo.reduce(0, +) / Double(fo.count)
        print("MEANS DTL \(dtlMean) FO \(foMean)")
        XCTAssertLessThanOrEqual(abs(dtlMean - foMean), 8)
    }

    // MARK: Artifacts through the analyzer

    private func report(_ edit: (inout SampleSwingSequence.Settings) -> Void) throws -> SwingAnalysisReport {
        var settings = SampleSwingSequence.Settings.clean
        edit(&settings)
        return try SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.capture(settings: settings))
    }

    func testImpossibleTempoIsInformationalAndRaisesNoFinding() throws {
        // Stretch the time before Top by 3x: the same poses, a 9:1 tempo.
        let base = SampleSwingSequence.capture(.clean)
        let k = try SwingKeyframeDetector.detect(base.frames, aspectRatio: aspect)
        let topTime = base.frames[k.top].timestamp
        let frames = base.frames.map { frame in
            SwingPoseFrame(timestamp: frame.timestamp < topTime ? topTime - (topTime - frame.timestamp) * 3 : frame.timestamp, joints: frame.joints)
        }
        let r = try SwingBiomechanicsAnalyzer.analyze(SwingCapture(frames: frames, aspectRatio: aspect, isSampleData: false))
        let tempo = try XCTUnwrap(r.metric(.tempoRatio))
        XCTAssertGreaterThan(tempo.value, 6)
        XCTAssertEqual(tempo.displayState, .informational)
        XCTAssertNotNil(tempo.informationalReason)
        XCTAssertNil(r.finding(.slowTempo))
        XCTAssertNil(SwingScoring.shortfall(tempo))
    }

    func testHugeHeadTravelIsInformationalAndRaisesNoFinding() throws {
        let r = try report { $0.headRiseInches = 7 }
        let head = try XCTUnwrap(r.metric(.headVerticalTravel))
        XCTAssertGreaterThan(head.value, SwingReliability.maximumHeadTravelInches)
        XCTAssertEqual(head.displayState, .informational)
        XCTAssertNil(r.finding(.headMovement))
    }

    func testHugeHipShiftIsInformationalOnACleanCameraEvenWhenNegative() throws {
        for shift in [8.4, -8.4] {
            let r = try report { $0.hipShiftTowardBallInches = shift }
            let metric = try XCTUnwrap(r.metric(.hipShiftTowardBall))
            XCTAssertGreaterThan(abs(metric.value), SwingReliability.maximumHipShiftInches)
            XCTAssertEqual(metric.displayState, .informational)
            XCTAssertNil(r.finding(.earlyExtension))
        }
    }

    func testSaturatedHipTurnIsInformationalAndNotScored() throws {
        let r = try report { $0.hipTurnAtTop = 70 }
        let hip = try XCTUnwrap(r.metric(.hipTurnAtTop))
        XCTAssertEqual(hip.isLowerBound, true)
        XCTAssertEqual(hip.displayState, .informational)
        XCTAssertNil(SwingScoring.shortfall(hip))
    }

    func testAngledDownTheLineCameraMakesHipShiftInformational() throws {
        // A camera 30° off the target line: the Address shoulder gap is sin(30°) = 0.5 of the true width.
        let base = SampleSwingSequence.capture(.earlyExtension)
        let frames = base.frames.map { frame -> SwingPoseFrame in
            var joints = frame.joints
            if let l = joints[.leftShoulder], let r = joints[.rightShoulder] {
                let cx = (l.x + r.x) / 2, gap = (l.x - r.x) + shoulderWidth * 0.5 / aspect
                joints[.leftShoulder] = NormalizedPoint(x: cx + gap / 2, y: l.y)
                joints[.rightShoulder] = NormalizedPoint(x: cx - gap / 2, y: r.y)
            }
            return SwingPoseFrame(timestamp: frame.timestamp, joints: joints)
        }
        let r = try SwingBiomechanicsAnalyzer.analyze(SwingCapture(frames: frames, aspectRatio: aspect, isSampleData: false), cameraView: .downTheLine)
        let shift = try XCTUnwrap(r.metric(.hipShiftTowardBall))
        XCTAssertEqual(shift.displayState, .informational)
        XCTAssertEqual(shift.informationalReason, "Camera is angled; film from straight behind the target line for hip shift.")
        XCTAssertNil(r.finding(.earlyExtension))
    }

    func testMissingShouldersAroundTopMakeShoulderTurnInformational() throws {
        let base = SampleSwingSequence.capture(.clean)
        let k = try SwingKeyframeDetector.detect(base.frames, aspectRatio: aspect)
        let frames = base.frames.enumerated().map { index, frame -> SwingPoseFrame in
            guard abs(index - k.top) <= 2 else { return frame }
            var joints = frame.joints
            joints[.leftShoulder] = nil
            return SwingPoseFrame(timestamp: frame.timestamp, joints: joints)
        }
        let r = try SwingBiomechanicsAnalyzer.analyze(SwingCapture(frames: frames, aspectRatio: aspect, isSampleData: false))
        if let shoulder = r.metric(.shoulderTurnAtTop) {
            XCTAssertEqual(shoulder.displayState, .informational)
            XCTAssertNil(r.finding(.shortShoulderTurn))
        }
    }

    func testArtifactsNeverChangeTheScore() {
        let good: [SwingMetric] = [
            SwingMetric(kind: .shoulderTurnAtTop, value: 90, unit: .degrees, phase: .top, reference: .shoulderTurn, isLowerBound: true),
            SwingMetric(kind: .tempoRatio, value: 3.0, unit: .ratio, phase: .top, reference: .tempo),
            SwingMetric(kind: .headVerticalTravel, value: 1.0, unit: .inches, phase: .impact, reference: .headVerticalTravel),
        ]
        let artifacts: [SwingMetric] = [
            SwingMetric(kind: .hipTurnAtTop, value: 76, unit: .degrees, phase: .top, reference: .hipTurn, isLowerBound: true),
            SwingMetric(kind: .hipShiftTowardBall, value: -8.4, unit: .inches, phase: .impact, reference: .hipShiftTowardBall,
                        reliability: .informational, reliabilityNote: "angled"),
            SwingMetric(kind: .hipSlideTowardTarget, value: 9, unit: .inches, phase: .impact, reference: .hipSlideTowardTarget,
                        reliability: .informational, reliabilityNote: "reference"),
        ]
        XCTAssertEqual(SwingScoring.score(good), 100)
        XCTAssertEqual(SwingScoring.score(good + artifacts), 100)
        let badTempo = SwingMetric(kind: .tempoRatio, value: 4.8, unit: .ratio, phase: .top, reference: .tempo)
        XCTAssertEqual(SwingScoring.score([good[0], badTempo, good[2]]), SwingScoring.score([good[0], badTempo, good[2]] + artifacts))
        XCTAssertNil(SwingScoring.score(artifacts))
    }

    func testOwnerReportScenarioScoresTheSameInBothViews() {
        // Down the line: hip turn 39.6° (shows 40, in range), shift -8.4 in and tempo 4.8:1 as read on the phone.
        let shoulder = SwingMetric(kind: .shoulderTurnAtTop, value: 90, unit: .degrees, phase: .top, reference: .shoulderTurn, isLowerBound: true)
        let head = SwingMetric(kind: .headVerticalTravel, value: 0.1, unit: .inches, phase: .impact, reference: .headVerticalTravel)
        let tempo = SwingMetric(kind: .tempoRatio, value: 4.8, unit: .ratio, phase: .top, reference: .tempo)
        let hip = SwingMetric(kind: .hipTurnAtTop, value: 39.6, unit: .degrees, phase: .top, reference: .hipTurn)
        let shift = SwingMetric(kind: .hipShiftTowardBall, value: -8.4, unit: .inches, phase: .impact, reference: .hipShiftTowardBall,
                                reliability: .informational, reliabilityNote: "angled")
        let down = SwingScoring.score([shoulder, hip, shift, head, tempo])
        let face = SwingScoring.score([shoulder, head, tempo])
        print("OWNER SCENARIO down \(String(describing: down)) face \(String(describing: face))")
        XCTAssertLessThanOrEqual(abs((down ?? 0) - (face ?? 100)), 5)
    }

    // MARK: Colour follows the number on screen

    func testHipTurnThatShowsFortyIsInRange() {
        let shows40 = SwingMetric(kind: .hipTurnAtTop, value: 39.6, unit: .degrees, phase: .top, reference: .hipTurn)
        XCTAssertEqual(shows40.formattedValue, "40°")
        XCTAssertEqual(shows40.status, .inRange)
        XCTAssertEqual(shows40.displayState, .inRange)
        let shows39 = SwingMetric(kind: .hipTurnAtTop, value: 39.4, unit: .degrees, phase: .top, reference: .hipTurn)
        XCTAssertEqual(shows39.formattedValue, "39°")
        XCTAssertEqual(shows39.status, .below)
        XCTAssertEqual(shows39.displayState, .outOfRange)
    }

    func testBandEdgesAreInclusiveForEveryUnit() {
        let kinds: [(SwingMetricKind, SwingMetricUnit, TourReferenceRange)] = [
            (.shoulderTurnAtTop, .degrees, .shoulderTurn), (.hipTurnAtTop, .degrees, .hipTurn),
            (.hipShiftTowardBall, .inches, .hipShiftTowardBall), (.headVerticalTravel, .inches, .headVerticalTravel),
            (.tempoRatio, .ratio, .tempo),
        ]
        for (kind, unit, band) in kinds {
            let nudge = unit == .degrees ? 0.4 : 0.04
            func metric(_ value: Double) -> SwingMetric { SwingMetric(kind: kind, value: value, unit: unit, phase: .top, reference: band) }
            XCTAssertEqual(metric(band.lower).status, .inRange, "\(kind) lower edge")
            XCTAssertEqual(metric(band.upper).status, .inRange, "\(kind) upper edge")
            XCTAssertEqual(metric(band.lower - nudge).status, .inRange, "\(kind) shows the lower edge")
            XCTAssertEqual(metric(band.upper + nudge).status, .inRange, "\(kind) shows the upper edge")
            let step = unit == .degrees ? 1.0 : 0.1
            XCTAssertEqual(metric(band.lower - step).status, .below, "\(kind) one step below")
            XCTAssertEqual(metric(band.upper + step).status, .above, "\(kind) one step above")
        }
    }

    func testFindingsAndTourCompareAgreeWithTheShownColour() throws {
        // Hip turn 39.6 shows 40: no short-hips finding, "in range" in the tour compare, and in the in-range list.
        let r = try SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.capture(.clean))
        let hip = SwingMetric(kind: .hipTurnAtTop, value: 39.6, unit: .degrees, phase: .top, reference: .hipTurn)
        let tempoOut = SwingMetric(kind: .tempoRatio, value: 4.8, unit: .ratio, phase: .top, reference: .tempo)
        let angled = SwingMetric(kind: .hipShiftTowardBall, value: -8.4, unit: .inches, phase: .impact, reference: .hipShiftTowardBall,
                                 reliability: .informational, reliabilityNote: "Camera is angled; film from straight behind the target line for hip shift.")
        let edited = SwingAnalysisReport(isSampleData: r.isSampleData, frameCount: r.frameCount, keyframes: r.keyframes,
                                         metrics: [hip, tempoOut, angled], findings: [], drills: [], swingScore: 80, overlay: r.overlay,
                                         notes: [], cameraView: .downTheLine, cameraViewSource: .auto)
        let tour = SwingCoachAdvisor.answer(.tourComparison, report: edited).body
        XCTAssertTrue(tour.contains { $0.hasPrefix("Hip turn at top: 40°") && $0.contains("in range") }, tour.joined(separator: " | "))
        XCTAssertTrue(tour.contains { $0.hasPrefix("Tempo") && $0.hasSuffix("above)") }, tour.joined(separator: " | "))
        XCTAssertTrue(tour.contains { $0.hasPrefix("Hip shift") && $0.contains("not scored: Camera is angled") }, tour.joined(separator: " | "))
        let overview = SwingCoachAdvisor.answer(.overview, report: edited).body
        XCTAssertTrue(overview.contains { $0.hasPrefix("In range: hip turn at top 40°") && !$0.contains("hip shift") && !$0.contains("tempo") }, overview.joined(separator: " | "))
        XCTAssertTrue(overview.contains { $0.hasPrefix("Not scored: hip shift toward ball at impact -8.4 in (Camera is angled") }, overview.joined(separator: " | "))
    }

    func testInformationalMetricIsNeverRedOrAmber() {
        let outOfBand = SwingMetric(kind: .hipShiftTowardBall, value: -8.4, unit: .inches, phase: .impact, reference: .hipShiftTowardBall,
                                    reliability: .informational, reliabilityNote: "angled")
        XCTAssertEqual(outOfBand.status, .below)
        XCTAssertEqual(outOfBand.displayState, .informational)
        let hipLowerBound = SwingMetric(kind: .hipTurnAtTop, value: 48, unit: .degrees, phase: .top, reference: .hipTurn, isLowerBound: true)
        XCTAssertEqual(hipLowerBound.displayState, .informational, "a lower-bound hip turn is a minimum, so it is not judged even inside the band")
        XCTAssertNotNil(hipLowerBound.informationalReason)
        let shoulderFull = SwingMetric(kind: .shoulderTurnAtTop, value: 90, unit: .degrees, phase: .top, reference: .shoulderTurn, isLowerBound: true)
        XCTAssertEqual(shoulderFull.displayState, .inRange, "a full shoulder turn read as 90+ is a pass")
        let shoulderShort = SwingMetric(kind: .shoulderTurnAtTop, value: 70, unit: .degrees, phase: .top, reference: .shoulderTurn, isLowerBound: true)
        XCTAssertEqual(shoulderShort.displayState, .informational)
        let measured = SwingMetric(kind: .tempoRatio, value: 4.8, unit: .ratio, phase: .top, reference: .tempo)
        XCTAssertEqual(measured.displayState, .outOfRange)
        XCTAssertNil(measured.informationalReason)
    }

    // MARK: Saved reports

    func testOldReportJSONWithoutReliabilityDecodes() throws {
        let r = try SwingBiomechanicsAnalyzer.analyze(SampleSwingSequence.capture(.earlyExtension))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(r)) as? [String: Any])
        var metrics = try XCTUnwrap(object["metrics"] as? [[String: Any]])
        for i in metrics.indices {
            metrics[i].removeValue(forKey: "reliability")
            metrics[i].removeValue(forKey: "reliabilityNote")
            metrics[i].removeValue(forKey: "isLowerBound")
        }
        object["metrics"] = metrics
        let old = try JSONSerialization.data(withJSONObject: object)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("reliability"))
        let decoded = try JSONDecoder().decode(SwingAnalysisReport.self, from: old)
        XCTAssertEqual(decoded.swingScore, r.swingScore)
        XCTAssertEqual(decoded.metrics.count, r.metrics.count)
        XCTAssertTrue(decoded.metrics.allSatisfy { $0.reliability == .measured && $0.reliabilityNote == nil })
        // A current report round-trips unchanged.
        XCTAssertEqual(try JSONDecoder().decode(SwingAnalysisReport.self, from: JSONEncoder().encode(r)), r)
    }
}
