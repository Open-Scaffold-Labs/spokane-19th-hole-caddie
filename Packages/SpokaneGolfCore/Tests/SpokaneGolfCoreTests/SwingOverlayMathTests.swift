import Foundation
@testable import SpokaneGolfCore
import XCTest

final class SwingOverlayMathTests: XCTestCase {
    func testSplitHandPathSplitsAtTopAndSharesTopPoint() throws {
        let capture = SampleSwingSequence.capture(.earlyExtension)
        let report = try SwingBiomechanicsAnalyzer.analyze(capture, cameraView: .downTheLine)
        let split = SwingOverlayMath.splitHandPath(handPath: report.overlay.handPath, keyframes: report.keyframes)

        let expectedTopOffset = report.keyframes.top - report.keyframes.address
        XCTAssertEqual(split.backswing.count, expectedTopOffset + 1)
        XCTAssertEqual(split.downswing.count, report.overlay.handPath.count - expectedTopOffset)
        XCTAssertEqual(split.backswing.first, report.overlay.handPath.first)
        XCTAssertEqual(split.backswing.last, split.downswing.first)
        XCTAssertEqual(split.downswing.last, report.overlay.handPath.last)
        XCTAssertEqual(split.markers.map(\.phase), [.address, .top, .impact, .finish])
        XCTAssertEqual(split.markers[0].point, split.backswing.first)
        XCTAssertEqual(split.markers[1].point, split.backswing.last)
        XCTAssertEqual(split.markers[3].point, split.downswing.last)
    }

    func testSplitHandPathHandlesEmptyInput() {
        let kf = SwingKeyframes(address: 0, top: 5, impact: 8, finish: 10)
        let split = SwingOverlayMath.splitHandPath(handPath: [], keyframes: kf)
        XCTAssertTrue(split.backswing.isEmpty)
        XCTAssertTrue(split.downswing.isEmpty)
        XCTAssertTrue(split.markers.isEmpty)
    }

    func testSmoothCurvePassesThroughTrackedPointsAndStaysBounded() {
        let pts = [
            NormalizedPoint(x: 0.50, y: 0.70),
            NormalizedPoint(x: 0.42, y: 0.62),
            NormalizedPoint(x: 0.35, y: 0.46),
            NormalizedPoint(x: 0.38, y: 0.30),
            NormalizedPoint(x: 0.46, y: 0.24),
        ]
        let segments = SwingOverlayMath.smoothCurve(through: pts)
        XCTAssertEqual(segments.count, pts.count - 1)
        for (i, seg) in segments.enumerated() {
            XCTAssertEqual(seg.start, pts[i])
            XCTAssertEqual(seg.end, pts[i + 1])
            let chord = hypot(seg.end.x - seg.start.x, seg.end.y - seg.start.y)
            let minX = min(seg.start.x, seg.end.x) - 0.13 * chord
            let maxX = max(seg.start.x, seg.end.x) + 0.13 * chord
            let minY = min(seg.start.y, seg.end.y) - 0.13 * chord
            let maxY = max(seg.start.y, seg.end.y) + 0.13 * chord
            for t in stride(from: 0.0, through: 1.0, by: 0.1) {
                let p = seg.point(at: t)
                XCTAssertGreaterThanOrEqual(p.x, minX)
                XCTAssertLessThanOrEqual(p.x, maxX)
                XCTAssertGreaterThanOrEqual(p.y, minY)
                XCTAssertLessThanOrEqual(p.y, maxY)
            }
        }
    }

    func testSmoothCurveHandlesDegenerateInputs() {
        XCTAssertTrue(SwingOverlayMath.smoothCurve(through: []).isEmpty)
        XCTAssertTrue(SwingOverlayMath.smoothCurve(through: [NormalizedPoint(x: 0.5, y: 0.5)]).isEmpty)
        let dup = [NormalizedPoint(x: 0.4, y: 0.4), NormalizedPoint(x: 0.4, y: 0.4)]
        XCTAssertTrue(SwingOverlayMath.smoothCurve(through: dup).isEmpty)
        let pair = [NormalizedPoint(x: 0.2, y: 0.8), NormalizedPoint(x: 0.6, y: 0.3)]
        let segs = SwingOverlayMath.smoothCurve(through: pair)
        XCTAssertEqual(segs.count, 1)
        XCTAssertEqual(segs[0].start, pair[0])
        XCTAssertEqual(segs[0].end, pair[1])
    }

    func testMarkerLabelLayoutKeepsCloseLabelsInsideFrameAndSeparate() {
        // Real golf swings put Address and Impact almost on top of each other, and Top/Finish can sit near edges.
        let markers = [
            SwingPathMarker(phase: .address, point: NormalizedPoint(x: 0.52, y: 0.68)),
            SwingPathMarker(phase: .top, point: NormalizedPoint(x: 0.10, y: 0.12)),
            SwingPathMarker(phase: .impact, point: NormalizedPoint(x: 0.53, y: 0.67)),
            SwingPathMarker(phase: .finish, point: NormalizedPoint(x: 0.92, y: 0.14)),
        ]
        let sizes: [SwingKeyframePhase: NormalizedPoint] = [
            .address: NormalizedPoint(x: 0.18, y: 0.055),
            .top: NormalizedPoint(x: 0.10, y: 0.055),
            .impact: NormalizedPoint(x: 0.16, y: 0.055),
            .finish: NormalizedPoint(x: 0.14, y: 0.055),
        ]
        let margin = 0.02
        let placed = SwingOverlayMath.layoutMarkerLabels(markers: markers, labelSizes: sizes, margin: margin)
        XCTAssertEqual(placed.count, 4)
        for item in placed {
            XCTAssertGreaterThanOrEqual(item.rect.minX, margin - 1e-6)
            XCTAssertGreaterThanOrEqual(item.rect.minY, margin - 1e-6)
            XCTAssertLessThanOrEqual(item.rect.maxX, 1.0 - margin + 1e-6)
            XCTAssertLessThanOrEqual(item.rect.maxY, 1.0 - margin + 1e-6)
        }
        for i in 0..<placed.count {
            for j in (i + 1)..<placed.count {
                XCTAssertFalse(placed[i].rect.intersects(placed[j].rect),
                               "Labels \(placed[i].text) and \(placed[j].text) overlap")
            }
        }
    }

    func testMarkerLeaderTicksDoNotCrossOtherLabels() throws {
        let closeSizes: [SwingKeyframePhase: NormalizedPoint] = [
            .address: NormalizedPoint(x: 0.18, y: 0.055),
            .top: NormalizedPoint(x: 0.10, y: 0.055),
            .impact: NormalizedPoint(x: 0.16, y: 0.055),
            .finish: NormalizedPoint(x: 0.14, y: 0.055),
        ]
        let close = [
            SwingPathMarker(phase: .address, point: NormalizedPoint(x: 0.52, y: 0.68)),
            SwingPathMarker(phase: .top, point: NormalizedPoint(x: 0.10, y: 0.12)),
            SwingPathMarker(phase: .impact, point: NormalizedPoint(x: 0.53, y: 0.67)),
            SwingPathMarker(phase: .finish, point: NormalizedPoint(x: 0.92, y: 0.14)),
        ]
        var layouts: [(String, [SwingPlacedLabel])] = [
            ("close markers", SwingOverlayMath.layoutMarkerLabels(markers: close, labelSizes: closeSizes, margin: 0.02)),
        ]
        let sampleSizes: [SwingKeyframePhase: NormalizedPoint] = [
            .address: NormalizedPoint(x: 0.20, y: 0.036),
            .top: NormalizedPoint(x: 0.12, y: 0.036),
            .impact: NormalizedPoint(x: 0.18, y: 0.036),
            .finish: NormalizedPoint(x: 0.16, y: 0.036),
        ]
        for style in [SampleSwingSequence.Style.earlyExtension, .clean] {
            let capture = SampleSwingSequence.capture(style)
            let report = try SwingBiomechanicsAnalyzer.analyze(capture, cameraView: .downTheLine)
            let split = SwingOverlayMath.splitHandPath(handPath: report.overlay.handPath, keyframes: report.keyframes)
            let frame = capture.frames[report.keyframes.address]
            let obstacles = SwingOverlayMath.labelObstacles(frame: frame, split: split, plane: report.overlay.swingPlane)
            layouts.append(("sample \(style)", SwingOverlayMath.layoutMarkerLabels(
                markers: split.markers, labelSizes: sampleSizes, margin: 0.02, obstacles: obstacles)))
        }
        for (name, placed) in layouts {
            XCTAssertEqual(placed.count, 4, name)
            for (owner, crossed) in SwingOverlayMath.leaderLabelCrossings(placed) {
                XCTFail("\(name): \(owner) leader tick crosses the \(crossed) label")
            }
            for i in 0..<placed.count {
                for j in (i + 1)..<placed.count {
                    XCTAssertFalse(placed[i].rect.intersects(placed[j].rect), "\(name): labels overlap")
                }
                XCTAssertGreaterThanOrEqual(placed[i].rect.minX, 0.02 - 1e-6, name)
                XCTAssertLessThanOrEqual(placed[i].rect.maxX, 0.98 + 1e-6, name)
                XCTAssertGreaterThanOrEqual(placed[i].rect.minY, 0.02 - 1e-6, name)
                XCTAssertLessThanOrEqual(placed[i].rect.maxY, 0.98 + 1e-6, name)
            }
        }
    }

    func testSwingPlaneAvailableOnlyOnDownTheLineWithDetectedJoints() throws {
        let capture = SampleSwingSequence.capture(.earlyExtension)
        let dtlReport = try SwingBiomechanicsAnalyzer.analyze(capture, cameraView: .downTheLine)
        let plane = try XCTUnwrap(dtlReport.overlay.swingPlane)
        XCTAssertEqual(plane.label, SwingOverlayMath.handsShouldersPlaneLabel)
        let addressFrame = capture.frames[dtlReport.keyframes.address]
        XCTAssertEqual(plane.start, addressFrame.hands)
        XCTAssertEqual(plane.through, addressFrame.shoulderCenter)
        XCTAssertGreaterThanOrEqual(plane.end.x, 0.04 - 1e-6)
        XCTAssertLessThanOrEqual(plane.end.x, 0.96 + 1e-6)
        XCTAssertGreaterThanOrEqual(plane.end.y, 0.04 - 1e-6)
        XCTAssertLessThanOrEqual(plane.end.y, 0.96 + 1e-6)

        // Face-on must NEVER produce a swing plane line.
        let faceOnReport = try SwingBiomechanicsAnalyzer.analyze(capture, cameraView: .faceOn)
        XCTAssertNil(faceOnReport.overlay.swingPlane)

        // Nil camera view must return nil.
        XCTAssertNil(SwingOverlayMath.swingPlane(cameraView: nil, addressFrame: addressFrame))

        // Missing hands or shoulders must return nil (never invent positions).
        let noHands = SwingPoseFrame(timestamp: 0, joints: [
            .leftShoulder: NormalizedPoint(x: 0.4, y: 0.3),
            .rightShoulder: NormalizedPoint(x: 0.5, y: 0.3),
        ])
        XCTAssertNil(SwingOverlayMath.swingPlane(cameraView: .downTheLine, addressFrame: noHands))

        let noShoulders = SwingPoseFrame(timestamp: 0, joints: [
            .leftWrist: NormalizedPoint(x: 0.55, y: 0.65),
            .rightWrist: NormalizedPoint(x: 0.56, y: 0.65),
        ])
        XCTAssertNil(SwingOverlayMath.swingPlane(cameraView: .downTheLine, addressFrame: noShoulders))
    }

    func testPlaybackInterpolationProgressesFromBackswingToDownswing() throws {
        let capture = SampleSwingSequence.capture(.earlyExtension)
        let report = try SwingBiomechanicsAnalyzer.analyze(capture, cameraView: .downTheLine)
        let kf = report.keyframes
        let addressT = capture.frames[kf.address].timestamp
        let topT = capture.frames[kf.top].timestamp
        let finishT = capture.frames[kf.finish].timestamp

        let before = SwingOverlayMath.handPath(handPath: report.overlay.handPath, keyframes: kf, frames: capture.frames, upTo: addressT - 0.1)
        XCTAssertTrue(before.backswing.isEmpty)
        XCTAssertTrue(before.downswing.isEmpty)

        let midBack = SwingOverlayMath.handPath(handPath: report.overlay.handPath, keyframes: kf, frames: capture.frames, upTo: (addressT + topT) / 2.0)
        XCTAssertGreaterThan(midBack.backswing.count, 1)
        XCTAssertTrue(midBack.downswing.isEmpty)
        XCTAssertEqual(midBack.markers.map(\.phase), [.address])

        let midDown = SwingOverlayMath.handPath(handPath: report.overlay.handPath, keyframes: kf, frames: capture.frames, upTo: (topT + finishT) / 2.0)
        XCTAssertEqual(midDown.backswing.count, kf.top - kf.address + 1)
        XCTAssertGreaterThan(midDown.downswing.count, 1)
        XCTAssertTrue(midDown.markers.map(\.phase).contains(.top))

        let after = SwingOverlayMath.handPath(handPath: report.overlay.handPath, keyframes: kf, frames: capture.frames, upTo: finishT + 1.0)
        XCTAssertEqual(after.markers.count, 4)

        let midPose = try XCTUnwrap(SwingOverlayMath.poseFrame(in: capture, at: (addressT + topT) / 2.0))
        XCTAssertNotNil(midPose.hands)
    }

    func testComparisonAlignmentAlignsAtAddressAndPreservesShape() throws {
        let currentCap = SampleSwingSequence.capture(.earlyExtension)
        let currentRep = try SwingBiomechanicsAnalyzer.analyze(currentCap, cameraView: .downTheLine)
        let currentSplit = SwingOverlayMath.splitHandPath(handPath: currentRep.overlay.handPath, keyframes: currentRep.keyframes)

        let refCap = SampleSwingSequence.capture(.clean)
        let refRep = try SwingBiomechanicsAnalyzer.analyze(refCap, cameraView: .downTheLine)
        // Shift reference by a known delta to verify alignment brings Address back to current Address.
        let shiftedPath = refRep.overlay.handPath.map { NormalizedPoint(x: $0.x + 0.07, y: $0.y - 0.04) }
        let refSplit = SwingOverlayMath.splitHandPath(handPath: shiftedPath, keyframes: refRep.keyframes)

        let comparison = try XCTUnwrap(SwingOverlayMath.alignedComparison(
            current: currentSplit,
            reference: refSplit,
            label: "Earlier swing"
        ))
        let alignedAddr = try XCTUnwrap(comparison.backswing.first)
        let currentAddr = try XCTUnwrap(currentSplit.backswing.first)
        XCTAssertEqual(alignedAddr.x, currentAddr.x, accuracy: 1e-9)
        XCTAssertEqual(alignedAddr.y, currentAddr.y, accuracy: 1e-9)

        // Relative vector from Address to Top is preserved exactly.
        let refTop = try XCTUnwrap(refSplit.backswing.last)
        let refAddr = try XCTUnwrap(refSplit.backswing.first)
        let alignedTop = try XCTUnwrap(comparison.backswing.last)
        XCTAssertEqual(alignedTop.x - alignedAddr.x, refTop.x - refAddr.x, accuracy: 1e-9)
        XCTAssertEqual(alignedTop.y - alignedAddr.y, refTop.y - refAddr.y, accuracy: 1e-9)
    }

    func testLegacyOverlayGeometryDecodesWithoutSwingPlaneKey() throws {
        let json = """
        {
          "addressLineX": 0.42,
          "wallLineX": 0.35,
          "hipCenterAtAddress": {"x": 0.42, "y": 0.62},
          "hipCenterAtImpact": {"x": 0.48, "y": 0.60},
          "handPath": [{"x": 0.5, "y": 0.7}, {"x": 0.4, "y": 0.3}],
          "ballDirection": 1.0,
          "shoulderTurnDegrees": 82.0,
          "hipTurnDegrees": 42.0
        }
        """
        let decoded = try JSONDecoder().decode(SwingOverlayGeometry.self, from: Data(json.utf8))
        XCTAssertNil(decoded.swingPlane)
        XCTAssertEqual(decoded.handPath.count, 2)
    }

    func testMarkerLabelsStayClearOfPoseBonesAndHandPathOnTheSampleSwing() throws {
        for style in [SampleSwingSequence.Style.earlyExtension, .clean] {
            let capture = SampleSwingSequence.capture(style)
            let report = try SwingBiomechanicsAnalyzer.analyze(capture, cameraView: .downTheLine)
            let split = SwingOverlayMath.splitHandPath(handPath: report.overlay.handPath, keyframes: report.keyframes)
            let frame = capture.frames[report.keyframes.address]
            // Label sizes for a ~260 x 460 pt canvas.
            let sizes: [SwingKeyframePhase: NormalizedPoint] = [
                .address: NormalizedPoint(x: 0.20, y: 0.036),
                .top: NormalizedPoint(x: 0.12, y: 0.036),
                .impact: NormalizedPoint(x: 0.18, y: 0.036),
                .finish: NormalizedPoint(x: 0.16, y: 0.036),
            ]
            let obstacles = SwingOverlayMath.labelObstacles(frame: frame, split: split, plane: report.overlay.swingPlane)
            XCTAssertFalse(obstacles.isEmpty)
            let placed = SwingOverlayMath.layoutMarkerLabels(markers: split.markers, labelSizes: sizes, margin: 0.02, obstacles: obstacles)
            XCTAssertEqual(placed.count, 4)
            for item in placed {
                XCTAssertEqual(SwingOverlayMath.obstacleHits(item.rect, obstacles: obstacles, padding: 0.004), 0,
                               "\(item.text) label crosses a drawn line")
                XCTAssertGreaterThanOrEqual(item.rect.minX, 0.02 - 1e-6)
                XCTAssertLessThanOrEqual(item.rect.maxX, 0.98 + 1e-6)
                XCTAssertGreaterThanOrEqual(item.rect.minY, 0.02 - 1e-6)
                XCTAssertLessThanOrEqual(item.rect.maxY, 0.98 + 1e-6)
            }
            for i in 0..<placed.count {
                for j in (i + 1)..<placed.count {
                    XCTAssertFalse(placed[i].rect.intersects(placed[j].rect), "\(placed[i].text) and \(placed[j].text) overlap")
                }
            }
        }
    }
}
