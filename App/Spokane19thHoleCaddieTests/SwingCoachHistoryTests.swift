import XCTest
import SpokaneGolfCore
@testable import Spokane19thHoleCaddie

@MainActor
final class SwingCoachHistoryTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("SwingCoachHistoryTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeModel() -> (SwingCoachModel, SwingHistoryStore) {
        let store = SwingHistoryStore(directory: directory)
        return (SwingCoachModel(historyStore: store, appVersion: "0.2.0", appBuild: "9"), store)
    }

    /// The import path needs a real clip, so tests save the sample swing the way an import would.
    private func seed(_ store: SwingHistoryStore, video: SwingVideoLink = .photos(localIdentifier: "ABC/L0/001")) throws -> SwingHistoryEntry {
        let capture = SampleSwingSequence.preview
        let report = try SwingBiomechanicsAnalyzer.analyze(capture)
        let entry = SwingHistoryEntry(report: report, capture: capture, appVersion: "0.2.0", appBuild: "9", video: video)
        try store.save(entry)
        return entry
    }

    func testOpenEntryLoadsReadingsWithoutStills() async throws {
        let (model, store) = makeModel()
        let entry = try seed(store)
        await model.refreshHistory()
        XCTAssertEqual(model.history.map(\.id), [entry.id])
        model.openEntry(entry.id)
        XCTAssertEqual(model.currentEntry?.id, entry.id)
        XCTAssertTrue(model.isReopened)
        XCTAssertEqual(model.report, entry.report)
        XCTAssertTrue(model.stills.isEmpty)
        XCTAssertEqual(model.videoIdentifier, "ABC/L0/001")
        XCTAssertNotNil(model.savedSwingLabel)
    }

    func testOpeningAMissingEntryShowsAMessageAndDropsTheRow() async throws {
        let (model, store) = makeModel()
        let entry = try seed(store)
        await model.refreshHistory()
        store.delete(entry.id)
        model.openEntry(entry.id)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertTrue(model.history.isEmpty)
    }

    func testDeleteEntryRemovesItAndReturnsToTheSample() async throws {
        let (model, store) = makeModel()
        let entry = try seed(store)
        await model.refreshHistory()
        model.openEntry(entry.id)
        model.deleteEntry(entry.id)
        XCTAssertTrue(model.history.isEmpty)
        XCTAssertTrue(store.list().isEmpty)
        XCTAssertNil(model.currentEntry)
        XCTAssertTrue(model.isSample)
    }

    func testChangingTheCameraViewUpdatesTheSameHistoryRow() async throws {
        let (model, store) = makeModel()
        let entry = try seed(store)
        await model.refreshHistory()
        model.openEntry(entry.id)
        let other: SwingCameraView = entry.cameraView == .faceOn ? .downTheLine : .faceOn
        model.setCameraView(other)
        XCTAssertEqual(store.list().count, 1)
        let saved = try XCTUnwrap(store.load(entry.id))
        XCTAssertEqual(saved.cameraView, other)
        XCTAssertEqual(saved.cameraViewSource, .manual)
        XCTAssertEqual(saved.score, model.report?.swingScore)
        XCTAssertEqual(model.history.first?.cameraViewSource, .manual)
        model.setCameraView(nil)
        XCTAssertEqual(store.load(entry.id)?.cameraViewSource, .auto)
    }

    func testEraseHistoryDeletesEverything() async throws {
        let (model, store) = makeModel()
        _ = try seed(store)
        _ = try seed(store, video: .none)
        await model.refreshHistory()
        XCTAssertEqual(model.history.count, 2)
        model.eraseHistory()
        XCTAssertTrue(model.history.isEmpty)
        XCTAssertTrue(store.list().isEmpty)
    }

    func testSampleSwingIsNeverSaved() async {
        let (model, store) = makeModel()
        model.showSample()
        XCTAssertNil(model.currentEntry)
        XCTAssertTrue(store.list().isEmpty)
    }

    func testCompareEntryAlignsEarlierSwingAndTogglesCleanly() async throws {
        let (model, store) = makeModel()
        let earlier = try seed(store, video: .none)
        let currentCap = SampleSwingSequence.capture(.clean)
        let currentRep = try SwingBiomechanicsAnalyzer.analyze(currentCap, cameraView: .downTheLine)
        let current = SwingHistoryEntry(report: currentRep, capture: currentCap, appVersion: "0.2.0", appBuild: "9", video: .none)
        try store.save(current)
        await model.refreshHistory()

        model.openEntry(current.id)
        XCTAssertEqual(model.comparableHistory.map(\.id), [earlier.id])

        model.compareEntry(earlier.id)
        XCTAssertEqual(model.comparedEntry?.id, earlier.id)
        let path = try XCTUnwrap(model.comparisonPath)
        XCTAssertEqual(path.backswing.first?.x ?? -1, currentRep.overlay.handPath.first?.x ?? -2, accuracy: 1e-9)
        XCTAssertEqual(path.backswing.first?.y ?? -1, currentRep.overlay.handPath.first?.y ?? -2, accuracy: 1e-9)

        // Calling compareEntry again with the same id clears comparison.
        model.compareEntry(earlier.id)
        XCTAssertNil(model.comparedEntry)
        XCTAssertNil(model.comparisonPath)

        // Deleting the compared entry clears comparison.
        model.compareEntry(earlier.id)
        XCTAssertNotNil(model.comparedEntry)
        model.deleteEntry(earlier.id)
        XCTAssertNil(model.comparedEntry)
        XCTAssertNil(model.comparisonPath)
    }

    func testResolvedSwingPlaneRespectsCameraViewChoice() {
        let (model, _) = makeModel()
        // Built-in sample is Down-the-line.
        XCTAssertNotNil(model.resolvedSwingPlane)
        model.setCameraView(.faceOn)
        XCTAssertNil(model.resolvedSwingPlane)
        model.setCameraView(.downTheLine)
        XCTAssertNotNil(model.resolvedSwingPlane)
    }
}
