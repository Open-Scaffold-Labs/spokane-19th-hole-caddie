import XCTest
@testable import SpokaneGolfCore

final class SwingStudioTests: XCTestCase {
    func testTiltedSceneRequiresTwoIndependentEdgesAndTemporalAgreement() throws {
        let width = 120, height = 160
        for degrees in [-10, -7, 0, 7, 10] {
            let slope = tan(Double(degrees) * .pi / 180)
            var pixels = [UInt8](repeating: 0, count: width * height)
            for y in 0..<height {
                for x in 0..<width {
                    let col = x + Int((Double(y-80) * slope).rounded())
                    pixels[y*width+x] = (20..<100).contains(col) ? 220 : 10
                }
            }
            let reading = try XCTUnwrap(StudioScene.vote(luma: pixels, width: width, height: height))
            XCTAssertEqual(reading, Double(degrees), accuracy: 2)
            XCTAssertEqual(try XCTUnwrap(StudioScene(votes: [reading, reading, reading]).roll), reading)
            for y in 0..<height { for x in 60..<width { pixels[y*width+x] = 220 } }
            XCTAssertNil(StudioScene.vote(luma: pixels, width: width, height: height))
        }
        XCTAssertNil(StudioScene(votes: [7, 7]).roll)
        XCTAssertNil(StudioScene(votes: [7, 7, -5, 7]).roll)
    }

    func testLevelRespectsPixelAspectAndPreservesDisplacement() {
        for aspect in [9.0/16, 16.0/9] {
            let a = 7.0 * Double.pi / 180
            let point = NormalizedPoint(x: 0.5 - sin(a) * 0.2 / aspect, y: 0.5 + cos(a) * 0.2)
            let flat = SwingStudy.level(point, aspect: aspect, roll: 7)
            XCTAssertEqual(flat.x, 0, accuracy: 1e-8)
            XCTAssertEqual(flat.y, 0.2, accuracy: 1e-8)
        }
    }

    func testChangingCameraDoesNotEraseTimingOrGenerateComparison() throws {
        var capture = SampleSwingSequence.capture(.clean)
        let report = try SwingBiomechanicsAnalyzer.analyze(capture)
        let initial = SwingStudy(capture, report: report)
        XCTAssertTrue(initial.complete)
        XCTAssertNotNil(initial.backswing)
        capture.studioScene = StudioScene(votes: [-6, 0, 8])
        let moving = SwingStudy(capture, report: report)
        XCTAssertFalse(moving.stable)
        XCTAssertEqual(initial.downswing, moving.downswing)
        XCTAssertNil(moving.trunkDegrees)
        XCTAssertNil(moving.projectedReference)
        XCTAssertFalse(initial.allowsOverlay(with: moving))
        let roundTrip = try JSONDecoder().decode(SwingCapture.self, from: JSONEncoder().encode(capture))
        XCTAssertEqual(roundTrip.studioScene, capture.studioScene)
    }

    func testSavedRealClipsReopenAndManualChoiceCannotCreateObservations() throws {
        for clip in SwingRealClipTests.clips {
            let capture = try SwingFixtures.capture(clip.name)
            XCTAssertNil(capture.studioScene)
            let report = try SwingBiomechanicsAnalyzer.analyze(capture)
            let auto = SwingStudy(capture, report: report)
            let contrary: SwingCameraView = auto.view == .downTheLine ? .faceOn : .downTheLine
            let forced = SwingStudy(capture, report: report, manual: contrary)
            XCTAssertEqual(auto.frames, capture.frames.count)
            XCTAssertEqual(auto.backswing, forced.backswing)
            XCTAssertFalse(auto.allowsOverlay(with: forced))
            XCTAssertNil(forced.elbowDegrees)
            XCTAssertNil(forced.trunkDegrees)
        }
    }
}
