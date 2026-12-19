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

    func testWideVideoUsesTheSpareHeightOnAPhoneAndKeepsTheGolferCentered() {
        let box = FilmCrop(x: 0.65, y: 0.45, width: 0.22, height: 0.66)
        let tall = FilmFraming(viewport: 0.5, movie: 16.0/9, rotation: 0, subject: box)
        let wide = FilmFraming(viewport: 2, movie: 16.0/9, rotation: 0, subject: box)
        XCTAssertGreaterThan(tall.zoom, 3.9)
        XCTAssertLessThan(wide.zoom, 1.3)
        XCTAssertEqual(tall.shiftX, -0.15*tall.zoom, accuracy: 0.001)
        XCTAssertEqual(tall.shiftY, 0.05*tall.zoom*0.5*9/16, accuracy: 0.001)
        let angle = FilmFraming(viewport: 0.5, movie: 16.0/9, rotation: 8, subject: box)
        XCTAssertLessThan(angle.fit, 1)
        XCTAssertGreaterThan(angle.fit, 0.9)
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
