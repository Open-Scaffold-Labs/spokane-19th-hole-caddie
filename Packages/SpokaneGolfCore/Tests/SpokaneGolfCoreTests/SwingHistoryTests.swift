import XCTest
@testable import SpokaneGolfCore

final class SwingHistoryTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("SwingHistoryTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func entry(_ clip: String, savedAt: TimeInterval = 1_800_000_000, video: SwingVideoLink = .photos(localIdentifier: "ABC-123/L0/001"),
                       view: SwingCameraView? = nil) throws -> SwingHistoryEntry {
        let capture = try SwingFixtures.capture(clip)
        let report = try SwingBiomechanicsAnalyzer.analyze(capture, cameraView: view)
        return SwingHistoryEntry(savedAt: Date(timeIntervalSince1970: savedAt), report: report, capture: capture,
                                 appVersion: "0.2.0", appBuild: "3", video: video)
    }

    func testRoundTripKeepsCaptureReportAndReliability() throws {
        let store = SwingHistoryStore(directory: directory)
        let dtl = try entry("swing_two_dtl")
        let face = try entry("swing_one_faceon", savedAt: 1_800_000_100, video: .none)
        try store.save(dtl)
        try store.save(face)
        XCTAssertEqual(store.load(dtl.id), dtl)
        XCTAssertEqual(store.load(face.id), face)
        let loaded = try XCTUnwrap(store.load(face.id))
        XCTAssertEqual(loaded.report.metrics.map(\.reliability), face.report.metrics.map(\.reliability))
        XCTAssertEqual(loaded.report.metrics.map(\.reliabilityNote), face.report.metrics.map(\.reliabilityNote))
        XCTAssertEqual(loaded.capture.frames.count, face.capture.frames.count)
        XCTAssertEqual(loaded.video, .none)
        XCTAssertEqual(store.load(dtl.id)?.video.localIdentifier, "ABC-123/L0/001")
    }

    func testListIsNewestFirstAndCarriesSummary() throws {
        let store = SwingHistoryStore(directory: directory)
        let older = try entry("swing_two_dtl", savedAt: 1_800_000_000)
        let newer = try entry("swing_one_faceon", savedAt: 1_800_000_500)
        try store.save(older)
        try store.save(newer)
        let rows = store.list()
        XCTAssertEqual(rows.map(\.id), [newer.id, older.id])
        XCTAssertEqual(rows[0].score, newer.score)
        XCTAssertEqual(rows[0].cameraView, newer.cameraView)
        XCTAssertEqual(rows[0].cameraViewSource, .auto)
        XCTAssertEqual(rows[1].video, older.video)
    }

    func testDeleteOneAndDeleteAll() throws {
        let store = SwingHistoryStore(directory: directory)
        let a = try entry("swing_two_dtl", savedAt: 1_800_000_000)
        let b = try entry("swing_one_faceon", savedAt: 1_800_000_100)
        try store.save(a)
        try store.save(b)
        store.delete(a.id)
        XCTAssertEqual(store.list().map(\.id), [b.id])
        XCTAssertNil(store.load(a.id))
        store.deleteAll()
        XCTAssertTrue(store.list().isEmpty)
    }

    func testCorruptedFilesAreSkipped() throws {
        let store = SwingHistoryStore(directory: directory)
        let good = try entry("swing_two_dtl")
        try store.save(good)
        let bad = UUID()
        try Data("{ not json".utf8).write(to: directory.appendingPathComponent("\(bad.uuidString).json"))
        try Data("hello".utf8).write(to: directory.appendingPathComponent("notes.txt"))
        XCTAssertEqual(store.list().map(\.id), [good.id])
        XCTAssertNil(store.load(bad))
    }

    func testCapDropsTheOldest() throws {
        let store = SwingHistoryStore(directory: directory, maxEntries: 3)
        let base = try entry("swing_two_dtl")
        var ids: [UUID] = []
        for i in 0..<5 {
            var e = base
            e = SwingHistoryEntry(savedAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(i)), report: base.report,
                                  capture: base.capture, appVersion: "0.2.0", appBuild: "3")
            ids.append(e.id)
            try store.save(e)
        }
        XCTAssertEqual(store.list().map(\.id), [ids[4], ids[3], ids[2]])
        XCTAssertEqual(SwingHistoryStore.defaultMaxEntries, 200)
    }

    func testSavingAgainReplacesTheSameRow() throws {
        let store = SwingHistoryStore(directory: directory)
        let first = try entry("swing_two_dtl")
        try store.save(first)
        let again = try first.reanalyzed(cameraView: .faceOn)
        try store.save(again)
        XCTAssertEqual(store.list().count, 1)
        XCTAssertEqual(store.load(first.id)?.cameraView, .faceOn)
        XCTAssertEqual(store.load(first.id)?.cameraViewSource, .manual)
    }

    func testReanalysisKeepsIdentityAndSchema() throws {
        let original = try entry("swing_one_faceon")
        let other: SwingCameraView = original.cameraView == .faceOn ? .downTheLine : .faceOn
        let redone = try original.reanalyzed(cameraView: other)
        XCTAssertEqual(redone.id, original.id)
        XCTAssertEqual(redone.savedAt, original.savedAt)
        XCTAssertEqual(redone.video, original.video)
        XCTAssertEqual(redone.schemaVersion, SwingHistoryEntry.currentSchemaVersion)
        XCTAssertEqual(redone.cameraView, other)
        XCTAssertEqual(redone.cameraViewSource, .manual)
        XCTAssertEqual(redone.capture, original.capture)
        XCTAssertEqual(try original.reanalyzed(cameraView: nil).cameraViewSource, .auto)
    }

    func testExportJSONHasTheDebugKeysAndNoVideoPath() throws {
        let e = try entry("swing_two_dtl")
        let data = try SwingHistoryStore.exportJSON(for: e)
        let text = String(decoding: data, as: UTF8.self)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["savedAt", "cameraView", "cameraViewSource", "score", "keyframes", "appBuild", "appVersion", "video",
                    "schemaVersion", "scoredMetrics", "informationalMetrics", "report", "capture", "id"] {
            XCTAssertNotNil(json[key], "missing \(key)")
        }
        XCTAssertTrue(text.contains("\"savedAt\" : \"20"), "dates are ISO-8601")
        let report = try XCTUnwrap(json["report"] as? [String: Any])
        let metrics = try XCTUnwrap(report["metrics"] as? [[String: Any]])
        XCTAssertFalse(metrics.isEmpty)
        for m in metrics {
            for key in ["kind", "value", "unit", "phase", "reference", "reliability"] { XCTAssertNotNil(m[key], "metric missing \(key)") }
        }
        let keyframes = try XCTUnwrap(json["keyframes"] as? [String: Any])
        let indices = try XCTUnwrap(keyframes["indices"] as? [String: Any])
        let seconds = try XCTUnwrap(keyframes["seconds"] as? [String: Double])
        for phase in ["address", "top", "impact", "finish"] {
            XCTAssertNotNil(indices[phase])
            XCTAssertNotNil(seconds[phase])
        }
        XCTAssertLessThan(try XCTUnwrap(seconds["address"]), try XCTUnwrap(seconds["finish"]))
        XCTAssertEqual(json["appBuild"] as? String, "3")
        XCTAssertEqual((json["video"] as? [String: Any])?["localIdentifier"] as? String, "ABC-123/L0/001")
        XCTAssertFalse(text.contains("file://"))
        XCTAssertFalse(text.contains("/var/"))
        XCTAssertFalse(text.contains(".mov"))
        XCTAssertFalse(text.contains(".mp4"))
        // No video link: an explicit note, never a path.
        let none = try SwingHistoryStore.exportJSON(for: try entry("swing_one_faceon", video: .none))
        let noneVideo = try XCTUnwrap((try JSONSerialization.jsonObject(with: none) as? [String: Any])?["video"] as? [String: String])
        XCTAssertEqual(noneVideo["kind"], "none")
        XCTAssertEqual(noneVideo["note"], "No video link")
    }

    func testExportDecodesBackIntoTheSameEntry() throws {
        let e = try entry("swing_two_dtl")
        let data = try SwingHistoryStore.exportJSON(for: e)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(SwingHistoryEntry.self, from: data), e)
    }

    func testDecodeToleratesMissingOptionalKeys() throws {
        let e = try entry("swing_two_dtl")
        let data = try SwingHistoryStore.exportJSON(for: e)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["savedAt", "appVersion", "appBuild", "video", "schemaVersion", "score", "keyframes", "scoredMetrics", "informationalMetrics"] {
            json.removeValue(forKey: key)
        }
        let trimmed = try JSONSerialization.data(withJSONObject: json)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let old = try decoder.decode(SwingHistoryEntry.self, from: trimmed)
        XCTAssertEqual(old.id, e.id)
        XCTAssertEqual(old.video, .none)
        XCTAssertEqual(old.appBuild, "unknown")
        XCTAssertEqual(old.schemaVersion, 1)
        XCTAssertEqual(old.report, e.report)
    }

    func testKeyframeTimesMatchTheCapture() throws {
        let e = try entry("swing_one_faceon")
        let times = e.keyframeTimes
        for phase in SwingKeyframePhase.allCases {
            XCTAssertEqual(times.time(for: phase), e.capture.frames[e.report.keyframes.index(for: phase)].timestamp)
        }
        XCTAssertEqual(times.indices, e.report.keyframes)
    }

    func testScoredAndInformationalListsPartitionTheMetrics() throws {
        for clip in ["swing_two_dtl", "swing_one_faceon", "swing_four_faceon"] {
            let e = try entry(clip)
            XCTAssertEqual(e.scoredMetrics.count + e.informationalMetrics.count, e.report.metrics.count)
        }
    }

    func testSuggestedFileName() throws {
        let e = try entry("swing_two_dtl", savedAt: 1_800_000_000, view: .downTheLine)
        let name = e.suggestedFileName(timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(name, "swing-2027-01-15-0800-down-the-line-score\(e.score).json")
    }
}
