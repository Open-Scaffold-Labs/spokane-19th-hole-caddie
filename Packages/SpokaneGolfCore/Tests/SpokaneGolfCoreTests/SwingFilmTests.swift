import Foundation
import XCTest
@testable import SpokaneGolfCore

final class SwingFilmTests: XCTestCase {
    private func example() throws -> SwingFilm {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("App/Spokane19thHoleCaddie/Resources/swing_motion.txt")
        return .illustration(try String(contentsOf: url, encoding: .utf8))
    }

    func testIllustrationAndRecordedSteps() throws {
        let f = try example()
        XCTAssertEqual(f.times.count, 156)
        XCTAssertNotNil(f.subject)
        let window = f.window(2.6, whole: false)
        XCTAssertEqual(f.step(83.0/60, forward: true, in: window), 1.4, accuracy: 0.001)
        XCTAssertEqual(f.step(0, forward: false, in: window), 0)
        XCTAssertEqual(f.phase(1.4), 2)
        XCTAssertNotNil(f.pose(1.4)?.hands)
        XCTAssertNil(f.pose(9))
        XCTAssertEqual(f.window(45, whole: false).upperBound, 2.63, accuracy: 0.001)
        XCTAssertEqual(f.window(45, whole: true).upperBound, 45)
        XCTAssertEqual(try XCTUnwrap(f.referenceTime(1.37, other: f)), 1.37, accuracy: 0.001)
    }

    func testMissingTrackingKeepsMoviePlayableWithoutInventedPoses() throws {
        let f = try example()
        let empty = SwingFilm(SwingCapture(frames: [], aspectRatio: 1, isSampleData: false), report: nil)
        XCTAssertTrue(empty.marks.isEmpty)
        XCTAssertNil(empty.pose(1))
        XCTAssertNil(empty.referenceTime(1, other: f))
        XCTAssertEqual(empty.window(38, whole: false), 0...38)
        let frames = [try XCTUnwrap(f.capture.frames.first), try XCTUnwrap(f.capture.frames.last)]
        let gap = SwingFilm(SwingCapture(frames: frames, aspectRatio: 0.5625, isSampleData: true), report: nil)
        XCTAssertNil(gap.pose(1))
    }
}
