import Foundation
import AVFoundation
import Observation
import PhotosUI
import SpokaneGolfCore
import SwiftUI

/// Swing Coach screen state. Owned by AppSessionModel so it survives fold, unfold and pane switches.
/// Each analyzed swing is also saved on this phone only (SwingHistoryStore: readings and pose points, never pixels or
/// the video itself). Stills live in memory only, so a reopened swing is drawn on the plain sheet. Nothing is sent
/// anywhere; sharing a swing is a separate, explicit tap on the system share sheet.
@MainActor
@Observable
final class SwingCoachModel {
    private(set) var capture: SwingCapture
    private(set) var report: SwingAnalysisReport?
    private(set) var session = SwingCoachSessionState()
    private(set) var answer: SwingCoachAnswer?
    private(set) var stills: [SwingKeyframePhase: SwingKeyframeStill] = [:]
    /// The camera view the golfer picked, or nil for Auto (detected from the clip). Reset to Auto for every new clip.
    private(set) var cameraViewChoice: SwingCameraView?
    private(set) var isAnalyzing = false
    private(set) var errorMessage: String?
    /// The clip import in flight, if any, so it can be cancelled when the sample is restored or Competition Mode locks Swing Coach.
    private var importTask: Task<Void, Never>?
    /// Bumped whenever an import starts or is cancelled, so a late result from an older import is dropped.
    private var importGeneration = 0

    // MARK: History state
    private let historyStore: SwingHistoryStore
    private let appVersion: String
    private let appBuild: String
    /// Saved swings, newest first. Filled by refreshHistory() and kept current by save and delete.
    private(set) var history: [SwingHistorySummary] = []
    /// The saved record behind the swing on screen. Nil for the built-in sample.
    private(set) var currentEntry: SwingHistoryEntry?
    /// True when the swing on screen was opened from history rather than just imported.
    private(set) var isReopened = false
    /// A small, non-blocking note, for example when a swing could not be saved.
    private(set) var historyNote: String?
    /// True once the Photos library has confirmed the original clip is still there; nil until checked.
    private(set) var videoAvailable: Bool?
    /// Plain-language reason the clip could not be replayed.
    private(set) var videoMessage: String?
    private(set) var playback: SwingPlayback?
    private(set) var isLoadingVideo = false
    /// An earlier saved swing selected for hand-path comparison, aligned at Address.
    private(set) var comparedEntry: SwingHistoryEntry?

    init(historyStore: SwingHistoryStore = SwingCoachModel.defaultHistoryStore(),
         appVersion: String = SwingCoachModel.bundleValue("CFBundleShortVersionString"),
         appBuild: String = SwingCoachModel.bundleValue("CFBundleVersion")) {
        self.historyStore = historyStore
        self.appVersion = appVersion
        self.appBuild = appBuild
        let sample = SampleSwingSequence.preview
        capture = sample
        report = try? SwingBiomechanicsAnalyzer.analyze(sample)
        SwingExportDocument.removeStaleTemporaryFiles()
    }

    /// Screenshot/UI-test launch argument: seeds two built-in sample swings into a separate on-phone history folder and
    /// opens the later one compared with the earlier one. Never touches the golfer's real swing history, and saves no video.
    static let seedComparisonArgument = "-uiTestSwingSampleComparison"
    /// Screenshot/UI-test launch argument: shows the playback overlay (pose and hand path drawn up to a moment in the
    /// downswing) on the built-in sample swing, drawn on the plain sheet because the sample has no video.
    static let playbackPreviewArgument = "-uiTestSwingPlaybackPreview"

    /// Set by the playback-preview launch argument: seconds into the sample clip the overlay is drawn up to.
    private(set) var playbackPreviewTime: Double?
    /// The screenshot history folder, when the comparison launch argument seeded it.
    private var seededStore: SwingHistoryStore?
    private var activeStore: SwingHistoryStore { seededStore ?? historyStore }

    nonisolated static func screenshotHistoryStore() -> SwingHistoryStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return SwingHistoryStore(directory: base.appendingPathComponent("SwingHistoryScreenshots", isDirectory: true))
    }

#if DEBUG
    /// Applies the screenshot launch arguments above. Does nothing unless one of them is present.
    func applyScreenshotLaunchArguments(_ arguments: [String] = ProcessInfo.processInfo.arguments) {
        let wantsComparison = arguments.contains(Self.seedComparisonArgument)
        let wantsPlayback = arguments.contains(Self.playbackPreviewArgument)
        guard wantsComparison || wantsPlayback else { return }
        if wantsComparison {
            let store = Self.screenshotHistoryStore()
            store.deleteAll()
            let earlierCapture = SampleSwingSequence.capture(.clean)
            let laterCapture = SampleSwingSequence.capture(.earlyExtension)
            if let earlierReport = try? SwingBiomechanicsAnalyzer.analyze(earlierCapture),
               let laterReport = try? SwingBiomechanicsAnalyzer.analyze(laterCapture) {
                let earlier = SwingHistoryEntry(savedAt: Date(timeIntervalSinceNow: -86_400 * 7), report: earlierReport,
                                                capture: earlierCapture, appVersion: appVersion, appBuild: appBuild)
                let later = SwingHistoryEntry(report: laterReport, capture: laterCapture, appVersion: appVersion, appBuild: appBuild)
                try? store.save(earlier)
                try? store.save(later)
                seededStore = store
                history = store.list()
                apply(later.capture, report: later.report, stills: [:])
                currentEntry = later
                isReopened = true
                comparedEntry = store.load(earlier.id)
            }
        }
        if wantsPlayback, let report {
            let kf = report.keyframes
            let top = capture.frames[kf.top].timestamp
            let impact = capture.frames[kf.impact].timestamp
            playbackPreviewTime = top + (impact - top) * 0.55
        }
    }
#endif

    nonisolated static func defaultHistoryStore() -> SwingHistoryStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return SwingHistoryStore(directory: base.appendingPathComponent("SwingHistory", isDirectory: true))
    }

    nonisolated static func bundleValue(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "unknown"
    }

    var maxHistoryEntries: Int { historyStore.maxEntries }
    var historyStoreForExport: SwingHistoryStore { historyStore }

    /// "Saved swing from Dec 13, 2026 at 2:05 PM", only for a swing reopened from history.
    var savedSwingLabel: String? {
        guard isReopened, let savedAt = currentEntry?.savedAt else { return nil }
        return "Saved swing from \(savedAt.formatted(date: .abbreviated, time: .shortened))"
    }

    /// The Photos reference of the swing on screen, if it was imported from Photos.
    var videoIdentifier: String? { currentEntry?.video.localIdentifier }

    var isSample: Bool { capture.isSampleData }

    func frame(for phase: SwingKeyframePhase) -> SwingPoseFrame? {
        guard let report else { return nil }
        let index = report.keyframes.index(for: phase)
        return capture.frames.indices.contains(index) ? capture.frames[index] : nil
    }

    /// Swing plane line for the current swing, falling back to address joints for older saved history entries.
    var resolvedSwingPlane: SwingPlaneLine? {
        guard let report else { return nil }
        if let plane = report.overlay.swingPlane { return plane }
        return SwingOverlayMath.swingPlane(cameraView: report.cameraView, addressFrame: frame(for: .address))
    }

    /// Saved swings eligible for comparison against the swing currently on screen.
    var comparableHistory: [SwingHistorySummary] {
        history.filter { $0.id != currentEntry?.id }
    }

    /// Earlier swing's hand path aligned to the current swing at Address, if comparison is active.
    var comparisonPath: SwingComparisonPath? {
        guard let report, let compared = comparedEntry else { return nil }
        let currentSplit = SwingOverlayMath.splitHandPath(handPath: report.overlay.handPath, keyframes: report.keyframes)
        let refSplit = SwingOverlayMath.splitHandPath(handPath: compared.report.overlay.handPath, keyframes: compared.report.keyframes)
        let label = "\(compared.savedAt.formatted(date: .abbreviated, time: .shortened)) · \(compared.score)"
        return SwingOverlayMath.alignedComparison(current: currentSplit, reference: refSplit, label: label)
    }

    /// Short date of the earlier swing being compared, for the compact legend caption ("Earlier swing · Dec 10").
    var comparisonShortLabel: String? {
        guard comparisonPath != nil, let compared = comparedEntry else { return nil }
        return compared.savedAt.formatted(.dateTime.month(.abbreviated).day())
    }

    /// Overlays an earlier saved swing on the current hand path, or clears it if already selected.
    func compareEntry(_ id: UUID) {
        if comparedEntry?.id == id {
            comparedEntry = nil
            return
        }
        guard id != currentEntry?.id, let entry = activeStore.load(id) else {
            comparedEntry = nil
            return
        }
        comparedEntry = entry
        if !session.visibleOverlays.contains(.handPath) {
            session.toggle(.handPath)
        }
    }

    func clearComparison() {
        comparedEntry = nil
    }

    /// "Camera: Face on (auto)" or "Camera: Face on (set by you)", shown beside the frame.
    var cameraBadge: String? {
        guard let report, let view = report.cameraView else { return nil }
        return "Camera: \(view.title) (\(report.cameraViewSource == .manual ? "set by you" : "auto"))"
    }

    /// Re-analyzes the clip already in memory as the chosen view (nil = Auto). No re-import: the poses are kept, so
    /// this is instant. Keyframes do not depend on the camera view, so the stills normally stay valid; any phase whose
    /// frame did move loses its still and is drawn on the plain sheet. The coach answer and marks are reset because
    /// the numbers behind them changed.
    func setCameraView(_ view: SwingCameraView?) {
        guard view != cameraViewChoice, !isAnalyzing,
              let newReport = try? SwingBiomechanicsAnalyzer.analyze(capture, cameraView: view) else { return }
        if let old = report?.keyframes, old != newReport.keyframes {
            stills = stills.filter { old.index(for: $0.key) == newReport.keyframes.index(for: $0.key) }
        }
        cameraViewChoice = view
        report = newReport
        session.reset()
        answer = nil
        // One history row per swing: replace the saved record with the new view, source and score.
        if var entry = currentEntry {
            entry.report = newReport
            currentEntry = entry
            persist(entry)
        }
    }

    // MARK: History

    /// Reads the saved list off the main thread. Cheap to call again.
    func refreshHistory() async {
        if seededStore != nil { return }
        let store = historyStore
        let rows = await Task.detached(priority: .utility) { store.list() }.value
        history = rows
    }

    /// Reopens a saved swing exactly like a fresh import, except there are no stills (they are never saved).
    func openEntry(_ id: UUID) {
        cancelImport()
        guard let entry = historyStore.load(id) else {
            errorMessage = "That saved swing could not be opened."
            history.removeAll { $0.id == id }
            return
        }
        apply(entry.capture, report: entry.report, stills: [:])
        cameraViewChoice = entry.report.cameraViewSource == .manual ? entry.report.cameraView : nil
        currentEntry = entry
        isReopened = true
        refreshVideoAvailability()
    }

    /// Deletes one saved swing. If it is the one on screen, the screen goes back to the sample.
    func deleteEntry(_ id: UUID) {
        historyStore.delete(id)
        history.removeAll { $0.id == id }
        if comparedEntry?.id == id { comparedEntry = nil }
        if currentEntry?.id == id { showSample() }
    }

    /// Removes every saved swing. Used by "Erase everything on this phone".
    func eraseHistory() {
        historyStore.deleteAll()
        history = []
        showSample()
    }

    private func persist(_ entry: SwingHistoryEntry) {
        do {
            try historyStore.save(entry)
            let summary = entry.summary
            history = ([summary] + history.filter { $0.id != summary.id })
                .sorted { $0.savedAt != $1.savedAt ? $0.savedAt > $1.savedAt : $0.id.uuidString < $1.id.uuidString }
            if history.count > historyStore.maxEntries { history = Array(history.prefix(historyStore.maxEntries)) }
            historyNote = nil
        } catch {
            historyNote = "This swing could not be saved to your history. The analysis above is still good."
        }
    }

    // MARK: Original video (Photos)

    /// Checks, without any prompt, whether the original clip is still in Photos.
    func refreshVideoAvailability() {
        videoMessage = nil
        videoAvailable = videoIdentifier.flatMap { SwingVideoLibrary.isAvailableWithoutPrompt($0) }
    }

    /// Asks Photos access only now, then opens the clip from this phone. Never downloads from iCloud.
    func playVideo() async {
        guard let id = videoIdentifier, !isLoadingVideo else { return }
        isLoadingVideo = true
        videoMessage = nil
        defer { isLoadingVideo = false }
        switch await SwingVideoLibrary.player(for: id) {
        case let .ready(player):
            videoAvailable = true
            playback = SwingPlayback(player: player)
        case .needsAccess:
            videoMessage = "Allow Photos access to replay the video."
        case .missing:
            videoAvailable = false
            videoMessage = "The original video is no longer in Photos."
        case .notOnPhone:
            videoMessage = "That video is not on this phone right now."
        case .failed:
            videoMessage = "That video could not be opened."
        }
    }

    func closePlayback() {
        playback?.player.pause()
        playback = nil
    }

    func select(_ phase: SwingKeyframePhase) {
        session.select(phase)
    }

    func ask(_ prompt: SwingCoachPrompt) {
        guard let report else { return }
        answer = session.ask(prompt, report: report)
    }

    func toggle(_ overlay: SwingOverlayKind) {
        session.toggle(overlay)
    }

    func showSample() {
        cancelImport()
        closePlayback()
        apply(SampleSwingSequence.preview, stills: [:])
    }

    /// Starts importing a picked clip and keeps the task so showSample() (including the Competition Mode lock) can cancel it.
    func startImport(_ item: PhotosPickerItem) {
        cancelImport()
        importGeneration += 1
        let generation = importGeneration
        importTask = Task { [weak self] in
            await self?.importVideo(item, generation: generation)
        }
    }

    /// Stops any import in flight and makes sure its late result can never be applied.
    func cancelImport() {
        importTask?.cancel()
        importTask = nil
        importGeneration += 1
        isAnalyzing = false
    }

    /// Copies the picked clip into the temporary folder, reads poses on-device, analyzes, saves the readings to history,
    /// then deletes the copy. The Photos identifier (when the picker gives one) is the only link kept to the clip.
    func importVideo(_ item: PhotosPickerItem, generation: Int? = nil) async {
        let generation = generation ?? importGeneration
        let identifier = item.itemIdentifier
        isAnalyzing = true
        errorMessage = nil
        defer { if generation == importGeneration { isAnalyzing = false } }
        do {
            guard let movie = try await item.loadTransferable(type: SwingMovieFile.self) else {
                guard !Task.isCancelled, generation == importGeneration else { return }
                errorMessage = "That item is not a video. Pick a swing clip from your library."
                return
            }
            defer { try? FileManager.default.removeItem(at: movie.url) }
            let extractor = OnDeviceSwingPoseExtractor()
            let imported = try await extractor.extractPoses(from: movie.url)
            let newReport = try SwingBiomechanicsAnalyzer.analyze(imported)
            var times: [SwingKeyframePhase: Double] = [:]
            for phase in SwingKeyframePhase.allCases {
                times[phase] = imported.frames[newReport.keyframes.index(for: phase)].timestamp
            }
            let newStills = await extractor.stills(from: movie.url, at: times)
            // Drop the result if this import was cancelled (sample restored or Competition Mode turned on) or replaced.
            guard !Task.isCancelled, generation == importGeneration else { return }
            apply(imported, report: newReport, stills: newStills)
            let video = identifier.map { SwingVideoLink.photos(localIdentifier: $0) } ?? .none
            let entry = SwingHistoryEntry(report: newReport, capture: imported, appVersion: appVersion, appBuild: appBuild, video: video)
            currentEntry = entry
            persist(entry)
            refreshVideoAvailability()
        } catch let error as SwingAnalysisError {
            guard !Task.isCancelled, generation == importGeneration else { return }
            errorMessage = error.message
        } catch is CancellationError {
            guard generation == importGeneration else { return }
            errorMessage = nil
        } catch {
            guard !Task.isCancelled, generation == importGeneration else { return }
            errorMessage = "This clip could not be read. Try another video."
        }
    }

    private func apply(_ capture: SwingCapture, report: SwingAnalysisReport? = nil, stills: [SwingKeyframePhase: SwingKeyframeStill]) {
        self.capture = capture
        self.report = report ?? (try? SwingBiomechanicsAnalyzer.analyze(capture))
        self.stills = stills
        cameraViewChoice = nil
        session.reset()
        answer = nil
        errorMessage = nil
        currentEntry = nil
        isReopened = false
        historyNote = nil
        videoAvailable = nil
        videoMessage = nil
        comparedEntry = nil
    }
}

/// A clip open in the replay sheet.
struct SwingPlayback: Identifiable {
    let id = UUID()
    let player: AVPlayer
}
