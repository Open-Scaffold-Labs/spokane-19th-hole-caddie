import Foundation
import Observation
import PhotosUI
import SpokaneGolfCore
import SwiftUI

/// Swing Coach screen state. Owned by AppSessionModel so it survives fold, unfold and pane switches.
/// Imported poses and stills live in memory only; nothing about a golfer's video is saved or sent.
@MainActor
@Observable
final class SwingCoachModel {
    private(set) var capture: SwingCapture
    private(set) var report: SwingAnalysisReport?
    private(set) var session = SwingCoachSessionState()
    private(set) var answer: SwingCoachAnswer?
    private(set) var stills: [SwingKeyframePhase: SwingKeyframeStill] = [:]
    private(set) var isAnalyzing = false
    private(set) var errorMessage: String?

    init() {
        let sample = SampleSwingSequence.preview
        capture = sample
        report = try? SwingBiomechanicsAnalyzer.analyze(sample)
    }

    var isSample: Bool { capture.isSampleData }

    func frame(for phase: SwingKeyframePhase) -> SwingPoseFrame? {
        guard let report else { return nil }
        let index = report.keyframes.index(for: phase)
        return capture.frames.indices.contains(index) ? capture.frames[index] : nil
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
        apply(SampleSwingSequence.preview, stills: [:])
    }

    /// Copies the picked clip into the temporary folder, reads poses on-device, analyzes, then deletes the copy.
    func importVideo(_ item: PhotosPickerItem) async {
        isAnalyzing = true
        errorMessage = nil
        defer { isAnalyzing = false }
        do {
            guard let movie = try await item.loadTransferable(type: SwingMovieFile.self) else {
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
            apply(imported, report: newReport, stills: newStills)
        } catch let error as SwingAnalysisError {
            errorMessage = error.message
        } catch is CancellationError {
            errorMessage = nil
        } catch {
            errorMessage = "This clip could not be read. Try another video."
        }
    }

    private func apply(_ capture: SwingCapture, report: SwingAnalysisReport? = nil, stills: [SwingKeyframePhase: SwingKeyframeStill]) {
        self.capture = capture
        self.report = report ?? (try? SwingBiomechanicsAnalyzer.analyze(capture))
        self.stills = stills
        session.reset()
        answer = nil
        errorMessage = nil
    }
}
