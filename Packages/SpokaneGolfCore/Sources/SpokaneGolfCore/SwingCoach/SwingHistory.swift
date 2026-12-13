import Foundation

/// Where the original clip lives. Only a Photos reference is ever stored: never a file path, URL or the video itself.
public enum SwingVideoLink: Codable, Equatable, Sendable {
    /// The clip was imported from Photos; the identifier is the PHAsset localIdentifier.
    case photos(localIdentifier: String)
    /// No link to a video (sample swing, or the picker gave no identifier).
    case none

    public var localIdentifier: String? {
        if case let .photos(id) = self { return id }
        return nil
    }

    private enum CodingKeys: String, CodingKey { case kind, localIdentifier, note }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decodeIfPresent(String.self, forKey: .kind)
        if kind == "photos", let id = try c.decodeIfPresent(String.self, forKey: .localIdentifier), !id.isEmpty {
            self = .photos(localIdentifier: id)
        } else {
            self = .none
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .photos(id):
            try c.encode("photos", forKey: .kind)
            try c.encode(id, forKey: .localIdentifier)
        case .none:
            try c.encode("none", forKey: .kind)
            try c.encode("No video link", forKey: .note)
        }
    }
}

/// Keyframe positions in the saved pose sequence, as frame indices and as seconds into the clip.
public struct SwingKeyframeTimes: Codable, Equatable, Sendable {
    public let indices: SwingKeyframes
    public let seconds: [String: Double]

    public func time(for phase: SwingKeyframePhase) -> Double? { seconds[phase.rawValue] }
}

/// One saved swing: the analysis, the pose capture (poses only, no pixels) and where the clip came from.
/// The encoded form also carries flat summary keys (`score`, `cameraView`, `keyframes`, ...) so a list can be read
/// and one swing can be sent for debugging without decoding the whole capture. They are ignored on decode.
public struct SwingHistoryEntry: Codable, Identifiable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let id: UUID
    public var savedAt: Date
    public var report: SwingAnalysisReport
    public var capture: SwingCapture
    public var appVersion: String
    public var appBuild: String
    public var video: SwingVideoLink
    public var schemaVersion: Int

    public init(id: UUID = UUID(), savedAt: Date = Date(), report: SwingAnalysisReport, capture: SwingCapture,
                appVersion: String, appBuild: String, video: SwingVideoLink = .none,
                schemaVersion: Int = SwingHistoryEntry.currentSchemaVersion) {
        self.id = id
        self.savedAt = savedAt
        self.report = report
        self.capture = capture
        self.appVersion = appVersion
        self.appBuild = appBuild
        self.video = video
        self.schemaVersion = schemaVersion
    }

    // MARK: Summary

    public var score: Int { report.swingScore }
    public var cameraView: SwingCameraView? { report.cameraView }
    public var cameraViewSource: SwingCameraViewSource? { report.cameraViewSource }
    public var scoredMetrics: [SwingMetric] { report.metrics.filter { $0.reliability == .measured } }
    public var informationalMetrics: [SwingMetric] { report.metrics.filter { $0.reliability == .informational } }

    public var keyframeTimes: SwingKeyframeTimes {
        var seconds: [String: Double] = [:]
        for phase in SwingKeyframePhase.allCases {
            let index = report.keyframes.index(for: phase)
            if capture.frames.indices.contains(index) { seconds[phase.rawValue] = capture.frames[index].timestamp }
        }
        return SwingKeyframeTimes(indices: report.keyframes, seconds: seconds)
    }

    public var summary: SwingHistorySummary {
        SwingHistorySummary(id: id, savedAt: savedAt, score: score, cameraView: cameraView,
                            cameraViewSource: cameraViewSource, video: video, appBuild: appBuild)
    }

    /// The same swing (same id, date and video link) analyzed again as the given view (nil = Auto).
    public func reanalyzed(cameraView: SwingCameraView?) throws -> SwingHistoryEntry {
        var copy = self
        copy.report = try SwingBiomechanicsAnalyzer.analyze(capture, cameraView: cameraView)
        return copy
    }

    /// "swing-2026-12-13-1405-down-the-line-score72.json". Uses the given time zone (default: the phone's).
    public func suggestedFileName(timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        let view: String
        switch cameraView {
        case .downTheLine?: view = "down-the-line"
        case .faceOn?: view = "face-on"
        case nil: view = "unknown-view"
        }
        return "swing-\(formatter.string(from: savedAt))-\(view)-score\(score).json"
    }

    // MARK: Codable (tolerant)

    private enum CodingKeys: String, CodingKey {
        case id, savedAt, report, capture, appVersion, appBuild, video, schemaVersion
        case score, cameraView, cameraViewSource, keyframes, scoredMetrics, informationalMetrics
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        savedAt = try c.decodeIfPresent(Date.self, forKey: .savedAt) ?? Date(timeIntervalSince1970: 0)
        report = try c.decode(SwingAnalysisReport.self, forKey: .report)
        capture = try c.decode(SwingCapture.self, forKey: .capture)
        appVersion = try c.decodeIfPresent(String.self, forKey: .appVersion) ?? "unknown"
        appBuild = try c.decodeIfPresent(String.self, forKey: .appBuild) ?? "unknown"
        video = try c.decodeIfPresent(SwingVideoLink.self, forKey: .video) ?? .none
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(id, forKey: .id)
        try c.encode(savedAt, forKey: .savedAt)
        try c.encode(appVersion, forKey: .appVersion)
        try c.encode(appBuild, forKey: .appBuild)
        try c.encode(video, forKey: .video)
        try c.encode(score, forKey: .score)
        try c.encodeIfPresent(cameraView, forKey: .cameraView)
        try c.encodeIfPresent(cameraViewSource, forKey: .cameraViewSource)
        try c.encode(keyframeTimes, forKey: .keyframes)
        try c.encode(scoredMetrics, forKey: .scoredMetrics)
        try c.encode(informationalMetrics, forKey: .informationalMetrics)
        try c.encode(report, forKey: .report)
        try c.encode(capture, forKey: .capture)
    }
}

/// What a history row needs, read without decoding the pose capture.
public struct SwingHistorySummary: Decodable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let savedAt: Date
    public let score: Int
    public let cameraView: SwingCameraView?
    public let cameraViewSource: SwingCameraViewSource?
    public let video: SwingVideoLink
    public let appBuild: String

    public init(id: UUID, savedAt: Date, score: Int, cameraView: SwingCameraView?,
                cameraViewSource: SwingCameraViewSource?, video: SwingVideoLink, appBuild: String) {
        self.id = id
        self.savedAt = savedAt
        self.score = score
        self.cameraView = cameraView
        self.cameraViewSource = cameraViewSource
        self.video = video
        self.appBuild = appBuild
    }

    private enum CodingKeys: String, CodingKey { case id, savedAt, score, cameraView, cameraViewSource, video, appBuild }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        savedAt = try c.decode(Date.self, forKey: .savedAt)
        score = try c.decode(Int.self, forKey: .score)
        cameraView = try c.decodeIfPresent(SwingCameraView.self, forKey: .cameraView)
        cameraViewSource = try c.decodeIfPresent(SwingCameraViewSource.self, forKey: .cameraViewSource)
        video = try c.decodeIfPresent(SwingVideoLink.self, forKey: .video) ?? .none
        appBuild = try c.decodeIfPresent(String.self, forKey: .appBuild) ?? "unknown"
    }
}

/// File-based swing history: one JSON file per swing (`<uuid>.json`) in a directory the app supplies. On-device only;
/// there is no network code here. A corrupted file is skipped, never fatal. Keeps at most `maxEntries` swings and
/// drops the oldest beyond that.
public struct SwingHistoryStore: Sendable {
    public static let defaultMaxEntries = 200

    public let directory: URL
    public let maxEntries: Int

    public init(directory: URL, maxEntries: Int = SwingHistoryStore.defaultMaxEntries) {
        self.directory = directory
        self.maxEntries = max(1, maxEntries)
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func fileURL(_ id: UUID) -> URL { directory.appendingPathComponent("\(id.uuidString).json") }

    private func entryFiles() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
    }

    /// Newest first. Files that cannot be read are skipped.
    public func list() -> [SwingHistorySummary] {
        let decoder = Self.makeDecoder()
        return entryFiles()
            .compactMap { url in (try? Data(contentsOf: url)).flatMap { try? decoder.decode(SwingHistorySummary.self, from: $0) } }
            .sorted { $0.savedAt != $1.savedAt ? $0.savedAt > $1.savedAt : $0.id.uuidString < $1.id.uuidString }
    }

    public func load(_ id: UUID) -> SwingHistoryEntry? {
        guard let data = try? Data(contentsOf: fileURL(id)) else { return nil }
        return try? Self.makeDecoder().decode(SwingHistoryEntry.self, from: data)
    }

    /// Writes (or replaces) the entry's file atomically, then trims to `maxEntries`.
    public func save(_ entry: SwingHistoryEntry) throws {
        try prepareDirectory()
        let data = try Self.makeEncoder().encode(entry)
        #if canImport(Darwin)
        try data.write(to: fileURL(entry.id), options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: fileURL(entry.id), options: .atomic)
        #endif
        let all = list()
        if all.count > maxEntries {
            for old in all.suffix(all.count - maxEntries) { delete(old.id) }
        }
    }

    public func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: fileURL(id))
    }

    public func deleteAll() {
        for url in entryFiles() { try? FileManager.default.removeItem(at: url) }
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #if canImport(Darwin)
        // Keep swings out of iCloud and device backups so "nothing leaves the phone" stays true.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = directory
        try? url.setResourceValues(values)
        #endif
    }

    // MARK: Export (only ever on an explicit user action)

    /// Pretty-printed, sorted-keys JSON for one swing with ISO-8601 dates. Holds poses and readings, never the video.
    public static func exportJSON(for entry: SwingHistoryEntry) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(entry)
    }
}
