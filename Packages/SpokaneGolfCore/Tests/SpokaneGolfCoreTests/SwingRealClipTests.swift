import XCTest
@testable import SpokaneGolfCore

/// Real swings recorded with Apple Vision on a Mac (`Fixtures/SwingClips`, sampled at up to 30 fps, 120 frames, portrait).
/// The bands below are judged by looking at the video frames, not produced by the code under test. Camera view,
/// keyframes and turn angles must land in them. Two clips are long with practice swings first and are sampled coarsely
/// (about 5 to 8 fps), so their bands are wider.
final class SwingRealClipTests: XCTestCase {
    struct Clip {
        let name: String
        let view: SwingCameraView
        let top: ClosedRange<Int>
        let impact: ClosedRange<Int>
        let finish: ClosedRange<Int>
        let shoulderTurn: ClosedRange<Double>
        /// Dense (two-pass extractor) clips are judged by timestamp, since their frame indices differ from the coarse ones.
        var topSeconds: ClosedRange<Double>?
        var impactSeconds: ClosedRange<Double>?
        var addressBeforeSeconds: Double?
    }

    static let clips: [Clip] = [
        Clip(name: "swing_two_dtl", view: .downTheLine, top: 27...31, impact: 37...40, finish: 50...60, shoulderTurn: 80...100),
        Clip(name: "swing_three_dtl", view: .downTheLine, top: 25...29, impact: 32...35, finish: 40...85, shoulderTurn: 80...100),
        // 21.8 s clip sampled at about 5.5 fps with waggles first: the real top is frames 80 to 84. A coarse frame step
        // (0.18 s) makes the Top frame's shoulder line less certain, hence the wider turn band.
        Clip(name: "img_0022", view: .downTheLine, top: 79...85, impact: 94...98, finish: 104...119, shoulderTurn: 70...100),
        Clip(name: "swing_one_faceon", view: .faceOn, top: 33...37, impact: 41...44, finish: 85...95, shoulderTurn: 80...100),
        Clip(name: "swing_four_faceon", view: .faceOn, top: 58...61, impact: 69...71, finish: 80...100, shoulderTurn: 80...100),
        // A setup waggle comes first; the real top is 2.0 to 2.1 s.
        Clip(name: "swing_five_faceon", view: .faceOn, top: 60...64, impact: 68...70, finish: 95...110, shoulderTurn: 80...100),
        // 14.5 s clip sampled at about 8 fps.
        Clip(name: "img_0156", view: .faceOn, top: 49...53, impact: 65...69, finish: 85...105, shoulderTurn: 80...100),
        // The same swings as the app now captures them (two-pass dense extractor for clips over 4 s).
        // Slow swing, hands creep for about 8 s before the top: Address must come from the rest, not the slow takeaway.
        Clip(name: "img_0022_dense", view: .downTheLine, top: 0...999, impact: 0...999, finish: 0...999, shoulderTurn: 80...100,
             topSeconds: 14.5...15.4, impactSeconds: 17.2...17.7, addressBeforeSeconds: 10.0),
        Clip(name: "img_0156_dense", view: .faceOn, top: 0...999, impact: 0...999, finish: 0...999, shoulderTurn: 80...100,
             topSeconds: 5.9...6.5, impactSeconds: 7.7...8.5),
        Clip(name: "swing_one_faceon_dense", view: .faceOn, top: 0...999, impact: 0...999, finish: 0...999, shoulderTurn: 80...100,
             topSeconds: 1.35...1.5, impactSeconds: 1.7...1.8),
        Clip(name: "swing_three_dtl_dense", view: .downTheLine, top: 0...999, impact: 0...999, finish: 0...999, shoulderTurn: 80...100,
             topSeconds: 1.25...1.4, impactSeconds: 1.6...1.7),
    ]

    private func report(_ clip: Clip, cameraView: SwingCameraView? = nil) throws -> SwingAnalysisReport {
        try SwingBiomechanicsAnalyzer.analyze(SwingFixtures.capture(clip.name), cameraView: cameraView)
    }

    func testFixturesDecode() throws {
        for clip in Self.clips {
            let capture = try SwingFixtures.capture(clip.name)
            XCTAssertGreaterThanOrEqual(capture.frames.count, 90, clip.name)
            XCTAssertEqual(capture.aspectRatio, 0.5625, accuracy: 0.001, clip.name)
            XCTAssertFalse(capture.isSampleData)
        }
    }

    func testCameraViewIsDetectedCorrectly() throws {
        for clip in Self.clips {
            let r = try report(clip)
            XCTAssertEqual(r.cameraView, clip.view, clip.name)
            XCTAssertEqual(r.cameraViewSource, .auto, clip.name)
        }
    }

    func testKeyframesAreStrictlyOrderedAndInTheJudgedBands() throws {
        for clip in Self.clips {
            let k = try report(clip).keyframes
            XCTAssertTrue(k.isStrictlyOrdered, "\(clip.name) \(k)")
            if let topSeconds = clip.topSeconds, let impactSeconds = clip.impactSeconds {
                let frames = try SwingFixtures.capture(clip.name).frames
                XCTAssertTrue(topSeconds.contains(frames[k.top].timestamp), "\(clip.name) top \(frames[k.top].timestamp) s not in \(topSeconds)")
                XCTAssertTrue(impactSeconds.contains(frames[k.impact].timestamp), "\(clip.name) impact \(frames[k.impact].timestamp) s not in \(impactSeconds)")
                if let before = clip.addressBeforeSeconds {
                    XCTAssertLessThan(frames[k.address].timestamp, before, "\(clip.name) address \(frames[k.address].timestamp) s")
                }
                continue
            }
            XCTAssertTrue(clip.top.contains(k.top), "\(clip.name) top \(k.top) not in \(clip.top)")
            XCTAssertTrue(clip.impact.contains(k.impact), "\(clip.name) impact \(k.impact) not in \(clip.impact)")
            XCTAssertTrue(clip.finish.contains(k.finish), "\(clip.name) finish \(k.finish) not in \(clip.finish)")
        }
    }

    func testAddressIsBeforeTheBackswingNotAWaggleNearTheTop() throws {
        // Address is the still frame before the backswing, so it is well before Top even when the clip starts with waggles.
        for clip in Self.clips {
            let capture = try SwingFixtures.capture(clip.name)
            let k = try report(clip).keyframes
            let backswing = capture.frames[k.top].timestamp - capture.frames[k.address].timestamp
            let downswing = capture.frames[k.impact].timestamp - capture.frames[k.top].timestamp
            XCTAssertGreaterThan(backswing / downswing, 1.5, "\(clip.name) tempo \(backswing / downswing)")
            XCTAssertLessThan(backswing / downswing, 4.5, "\(clip.name) tempo \(backswing / downswing)")
        }
    }

    func testShoulderTurnAtTopReadsAFullTurn() throws {
        for clip in Self.clips {
            let metric = try XCTUnwrap(report(clip).metric(.shoulderTurnAtTop), clip.name)
            XCTAssertTrue(clip.shoulderTurn.contains(metric.value), "\(clip.name) shoulder turn \(metric.value) not in \(clip.shoulderTurn)")
        }
    }

    func testFaceOnNeverReadsPastTheCrossoverCeiling() throws {
        for clip in Self.clips where clip.view == .faceOn {
            let value = try XCTUnwrap(report(clip).metric(.shoulderTurnAtTop)).value
            XCTAssertLessThan(value, 105, clip.name)
        }
    }

    func testASingleFrameLabelFlipAtTheTopDoesNotMoveTheFaceOnTurn() throws {
        for clip in Self.clips where clip.view == .faceOn {
            let capture = try SwingFixtures.capture(clip.name)
            let top = try report(clip).keyframes.top
            let clean = try XCTUnwrap(report(clip).metric(.shoulderTurnAtTop)).value
            for flipped in [[top], [top - 1, top]] {
                let frames = capture.frames.enumerated().map { index, frame -> SwingPoseFrame in
                    guard flipped.contains(index) else { return frame }
                    var joints = frame.joints
                    for (l, r) in [(SwingJoint.leftShoulder, SwingJoint.rightShoulder), (.leftHip, .rightHip)] {
                        let a = joints[l], b = joints[r]
                        joints[l] = b
                        joints[r] = a
                    }
                    return SwingPoseFrame(timestamp: frame.timestamp, joints: joints)
                }
                let glitched = SwingCapture(frames: frames, aspectRatio: capture.aspectRatio, isSampleData: false)
                let value = try XCTUnwrap(SwingBiomechanicsAnalyzer.analyze(glitched).metric(.shoulderTurnAtTop)).value
                XCTAssertEqual(value, clean, accuracy: 6, "\(clip.name) flipped \(flipped)")
                XCTAssertLessThan(value, 100, clip.name)
            }
        }
    }

    func testFaceOnDoesNotInventEarlyExtensionOrAHipTurn() throws {
        for clip in Self.clips where clip.view == .faceOn {
            let r = try report(clip)
            XCTAssertNil(r.finding(.earlyExtension), clip.name)
            XCTAssertNil(r.metric(.hipShiftTowardBall), clip.name)
            XCTAssertNil(r.metric(.hipTurnAtTop), clip.name)
            XCTAssertNil(r.finding(.shortHipTurn), clip.name)
            XCTAssertTrue(r.notes.contains { $0.contains("Hip turn is not measured face on") }, clip.name)
            let slide = try XCTUnwrap(r.metric(.hipSlideTowardTarget), clip.name)
            XCTAssertTrue((0.0...12.0).contains(slide.value), "\(clip.name) slide \(slide.value)")
        }
    }

    func testHeadTravelAndInchesArePlausible() throws {
        for clip in Self.clips {
            let head = try XCTUnwrap(report(clip).metric(.headVerticalTravel), clip.name).value
            // The inch scale is good to about ±20%, and a golfer who stands up through impact really does move 5 to 6 in.
            XCTAssertTrue((0.0...8.0).contains(head), "\(clip.name) head travel \(head)")
        }
    }

    func testDownTheLineHipTurnAndEarlyExtensionAreMeasured() throws {
        for clip in Self.clips where clip.view == .downTheLine {
            let r = try report(clip)
            let hip = try XCTUnwrap(r.metric(.hipTurnAtTop), clip.name).value
            XCTAssertTrue((25.0...80.0).contains(hip), "\(clip.name) hip turn \(hip)")
            // A hip turn read near the full line width is uncertain: no over-rotation fault from it.
            if try XCTUnwrap(r.metric(.hipTurnAtTop)).isLowerBound == true { XCTAssertNil(r.finding(.overRotatedHips), clip.name) }
            if clip.name.hasPrefix("swing_three") || clip.name.hasPrefix("img_0022") { XCTAssertTrue((40.0...60.0).contains(hip), "\(clip.name) hip turn \(hip)") }
            let shift = try XCTUnwrap(r.metric(.hipShiftTowardBall), clip.name).value
            XCTAssertTrue((-3.0...6.0).contains(shift), "\(clip.name) hip shift \(shift)")
        }
    }

    func testScoresAreNotAbsurdForDecentSwings() throws {
        for clip in Self.clips {
            let score = try report(clip).swingScore
            XCTAssertGreaterThanOrEqual(score, 60, clip.name)
        }
    }

    func testOverviewLeadsWithShoulderTurnAndCamera() throws {
        for clip in Self.clips {
            let answer = SwingCoachAdvisor.answer(.overview, report: try report(clip))
            let first = try XCTUnwrap(answer.body.first)
            XCTAssertTrue(first.hasPrefix("Shoulder turn at top: about "), "\(clip.name): \(first)")
            XCTAssertTrue(first.contains("(camera: \(clip.view.title))"), "\(clip.name): \(first)")
        }
    }

    func testTheOtherViewCanBeForcedAndSaysSo() throws {
        let clip = Self.clips[0]
        let r = try report(clip, cameraView: .faceOn)
        XCTAssertEqual(r.cameraView, .faceOn)
        XCTAssertEqual(r.cameraViewSource, .manual)
        XCTAssertTrue(r.notes.contains { $0.contains("You chose face on") }, r.notes.joined(separator: " | "))
        XCTAssertEqual(try report(clip, cameraView: .downTheLine).notes.filter { $0.contains("You chose") }, [])
        // The keyframes do not depend on the camera view.
        XCTAssertEqual(r.keyframes, try report(clip).keyframes)
    }

    /// Prints the summary table (run with `swift test --filter SwingRealClipTests/testPrintSummaryTable`).
    func testPrintSummaryTable() throws {
        func value(_ r: SwingAnalysisReport, _ kind: SwingMetricKind) -> String {
            r.metric(kind).map { String(format: "%.1f", $0.value) + ($0.isLowerBound == true ? "+" : "") } ?? "-"
        }
        for clip in Self.clips {
            let r = try report(clip)
            let k = r.keyframes
            let move = r.cameraView == .faceOn ? "slide \(value(r, .hipSlideTowardTarget))" : "shift \(value(r, .hipShiftTowardBall))"
            let ts = try SwingFixtures.capture(clip.name).frames.map(\.timestamp)
            let secs = String(format: "%.1f/%.1f/%.1f/%.1fs", ts[k.address], ts[k.top], ts[k.impact], ts[k.finish])
            print("SUMMARY \(clip.name) | \(r.cameraView?.title ?? "?") | \(k.address)/\(k.top)/\(k.impact)/\(k.finish) (\(secs)) | frames \(ts.count) | shoulder \(value(r, .shoulderTurnAtTop)) | hip \(value(r, .hipTurnAtTop)) | \(move) | head \(value(r, .headVerticalTravel)) | tempo \(value(r, .tempoRatio)) | score \(r.swingScore)")
        }
    }
}
