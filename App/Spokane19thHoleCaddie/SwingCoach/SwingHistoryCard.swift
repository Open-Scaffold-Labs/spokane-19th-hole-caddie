import AVKit
import SpokaneGolfCore
import SwiftUI

/// The list of saved swings. Everything here is on this phone; the only way data leaves is the Share button.
struct SwingHistoryCard: View {
    let coach: SwingCoachModel
    @State private var confirmingDelete: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "Swing history")
            if coach.history.isEmpty {
                Text("No saved swings yet. Import a swing video and its readings are kept here.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("swing-history-empty")
            } else {
                ForEach(coach.history) { row in
                    Divider().overlay(YardageBook.hairline)
                    historyRow(row)
                }
            }
            Text("Saved on this phone only. History stores readings without video.")
                .font(.system(.caption, weight: .semibold))
                .foregroundStyle(YardageBook.arrived)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("swing-history-footer")
            Text("Your readings stay on this phone unless you tap Share swing data. The latest \(coach.maxHistoryEntries) swings are kept; older ones are removed.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("swing-history-card")
    }

    private func viewText(_ row: SwingHistorySummary) -> String {
        guard let view = row.cameraView else { return "Camera view not recorded" }
        return "\(view.title) (\(row.cameraViewSource == .manual ? "chosen" : "auto"))"
    }

    private func historyRow(_ row: SwingHistorySummary) -> some View {
        let isCurrent = coach.currentEntry?.id == row.id
        let isComparing = coach.comparedEntry?.id == row.id
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { coach.openEntry(row.id) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.savedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(YardageBook.body)
                                .foregroundStyle(YardageBook.ink)
                            Text(viewText(row))
                                .font(YardageBook.caption)
                                .foregroundStyle(YardageBook.quietInk)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(YardageBook.booked)
                    }
                    .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Swing from \(row.savedAt.formatted(date: .abbreviated, time: .shortened)), \(viewText(row))")
                .accessibilityHint("Opens this swing")
                .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("swing-history-row-\(row.id.uuidString)")

                if coach.reviewing && !isCurrent {
                    Button { coach.compareEntry(row.id) } label: {
                        Text(isComparing ? "Comparing" : "Compare")
                            .font(.system(.caption, weight: .semibold))
                            .foregroundStyle(isComparing ? YardageBook.sheet : YardageBook.booked)
                            .padding(.horizontal, 10)
                            .frame(minWidth: DuoLayoutRules.minTouchTargetPt, minHeight: DuoLayoutRules.minTouchTargetPt)
                            .background(isComparing ? YardageBook.booked : YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(isComparing ? YardageBook.booked : YardageBook.hairline, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isComparing ? "Stop comparing this swing" : "Compare hand path with this swing")
                    .accessibilityAddTraits(isComparing ? .isSelected : [])
                    .accessibilityIdentifier("swing-history-compare-\(row.id.uuidString)")
                }

                Button { confirmingDelete = row.id } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(YardageBook.now)
                        .frame(minWidth: DuoLayoutRules.minTouchTargetPt, minHeight: DuoLayoutRules.minTouchTargetPt)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete swing")
                .accessibilityIdentifier("swing-history-delete-\(row.id.uuidString)")
            }
            if confirmingDelete == row.id {
                Text("Delete this swing from this phone?")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.now)
                HStack(spacing: 8) {
                    Button("Delete") {
                        confirmingDelete = nil
                        coach.deleteEntry(row.id)
                    }
                    .buttonStyle(.yardage(.destructive))
                    .accessibilityIdentifier("swing-history-delete-confirm-\(row.id.uuidString)")
                    Button("Cancel") { confirmingDelete = nil }
                        .buttonStyle(.yardage(.secondary))
                        .accessibilityIdentifier("swing-history-delete-cancel-\(row.id.uuidString)")
                }
            }
        }
        .background(isCurrent ? YardageBook.hairline.opacity(0.25) : Color.clear)
        .contextMenu {
            ShareLink(item: SwingExportDocument(id: row.id, store: coach.historyStoreForExport, fallback: nil),
                      preview: SharePreview("Swing data")) {
                Label("Share swing data", systemImage: "square.and.arrow.up")
            }
            Button(role: .destructive) { confirmingDelete = row.id } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}

/// Full-screen player for the original clip with synchronized pose, hand-path and swing-plane overlays.
/// Uses the temporary working video or a saved Photos reference. History never stores video bytes.
struct SwingVideoSheet: View {
    let playback: SwingPlayback
    let coach: SwingCoachModel
    let onClose: () -> Void

    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var isPlaying: Bool = true
    @State private var rate: Float = 1.0
    @State private var timeObserver: Any?

    @State private var start = 0.0
    @State private var end: Double?
    private let rates: [Float] = [1.0, 0.5, 0.25]

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Swing playback")
                    .font(YardageBook.heading())
                    .foregroundStyle(YardageBook.ink)
                Spacer()
                Button("Done", action: onClose)
                    .buttonStyle(.yardage(.secondary))
                    .accessibilityIdentifier("swing-video-done")
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)

            ZStack {
                SwingPlayerLayerView(player: playback.player)
                if let report = coach.report,
                   let first = coach.capture.frames.first, let last = coach.capture.frames.last,
                   currentTime >= first.timestamp && currentTime <= last.timestamp {
                    let liveFrame = SwingOverlayMath.poseFrame(in: coach.capture, at: currentTime)
                    let livePath = SwingOverlayMath.handPath(
                        handPath: report.overlay.handPath,
                        keyframes: report.keyframes,
                        frames: coach.capture.frames,
                        upTo: currentTime
                    )
                    SwingOverlayCanvas(
                        frame: liveFrame,
                        still: nil,
                        aspectRatio: coach.capture.aspectRatio,
                        overlay: report.overlay,
                        keyframes: report.keyframes,
                        phase: activePhase(for: currentTime, report: report),
                        visible: coach.visibleMarks,
                        hipShiftLabel: nil,
                        splitHandPathOverride: livePath,
                        swingPlaneOverride: coach.resolvedSwingPlane,
                        comparison: coach.permittedPath,
                        isOverVideo: true
                    )
                    .allowsHitTesting(false)
                }
            }
            .aspectRatio(coach.reviewOnly ? nil : CGFloat(coach.capture.aspectRatio), contentMode: .fit)
            .modifier(StudioLevel(angle: coach.rotation, aspect: coach.capture.aspectRatio))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
            .padding(.horizontal, 16)
            .frame(maxHeight: .infinity)

            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Button { togglePlayPause() } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .foregroundStyle(YardageBook.sheet)
                            .frame(minWidth: DuoLayoutRules.minTouchTargetPt, minHeight: DuoLayoutRules.minTouchTargetPt)
                            .background(YardageBook.booked, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isPlaying ? "Pause video" : "Play video")
                    .accessibilityIdentifier("swing-video-play-pause")

                    Slider(
                        value: Binding(
                            get: { min(currentTime, max(duration, 0.01)) },
                            set: { seek(to: $0) }
                        ),
                        in: 0...max(duration, 0.01)
                    )
                    .tint(YardageBook.booked)
                    .accessibilityLabel("Playback position")

                    Button { cycleRate() } label: {
                        Text(rateLabel)
                            .font(.system(.caption, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(YardageBook.ink)
                            .padding(.horizontal, 10)
                            .frame(minWidth: DuoLayoutRules.minTouchTargetPt, minHeight: DuoLayoutRules.minTouchTargetPt)
                            .background(YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Playback speed \(rateLabel)")
                    .accessibilityIdentifier("swing-video-rate")
                }

                if let report = coach.report {
                    HStack(spacing: 4) {
                        poseStep(forward: false)
                        ForEach(SwingKeyframePhase.allCases, id: \.self) { phase in
                            let idx = report.keyframes.index(for: phase)
                            let targetTime = coach.capture.frames.indices.contains(idx) ? coach.capture.frames[idx].timestamp : 0
                            Button {
                                pauseAndSeek(to: targetTime)
                            } label: {
                                Text(phase == .impact ? "Return" : phase.title)
                                    .font(.system(.caption, weight: .semibold))
                                    .foregroundStyle(YardageBook.ink)
                                    .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt)
                                    .background(YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("swing-video-jump-\(phase.rawValue)")
                        }
                        poseStep(forward: true)
                    }
                }

                if coach.workingURL != nil {
                    let limit = end ?? duration
                    HStack {
                        Button("Set start") { start = currentTime }
                        Spacer()
                        Text(String(format: "%.2f – %.2f s", start, limit)).font(.footnote.monospacedDigit())
                        Spacer()
                        Button("Set end") { end = currentTime }
                    }.frame(minHeight: 44)
                    HStack {
                        Button("Reset") { start = 0; end = nil }
                        Spacer()
                        Button("Analyze selection") { coach.analyzeSelection(from: start, to: limit) }
                            .disabled(limit - start < 0.4)
                            .accessibilityIdentifier("studio.analyzeRange")
                    }.frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .background(YardageBook.sheet)
        .onAppear { startObserving() }
        .onDisappear { stopObserving() }
    }

    private var rateLabel: String {
        if rate == 1.0 { return "1x" }
        if rate == 0.5 { return "0.5x" }
        return "0.25x"
    }

    private func activePhase(for time: Double, report: SwingAnalysisReport) -> SwingKeyframePhase {
        let frames = coach.capture.frames
        var current: SwingKeyframePhase = .address
        for phase in SwingKeyframePhase.allCases {
            let idx = report.keyframes.index(for: phase)
            if frames.indices.contains(idx), time >= frames[idx].timestamp {
                current = phase
            }
        }
        return current
    }

    private func startObserving() {
        if let item = playback.player.currentItem {
            let secs = item.asset.duration.seconds
            if secs.isFinite, secs > 0 { duration = secs }
        }
        let interval = CMTime(value: 1, timescale: 60)
        timeObserver = playback.player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            let secs = time.seconds
            if secs.isFinite { currentTime = max(0, secs) }
            if let itemDuration = playback.player.currentItem?.duration.seconds, itemDuration.isFinite, itemDuration > 0 {
                duration = itemDuration
                if currentTime >= itemDuration - 0.02, playback.player.timeControlStatus != .playing {
                    isPlaying = false
                }
            }
        }
        playback.player.isMuted = true
        if let time = coach.frame(for: coach.session.selectedPhase)?.timestamp, time > 0 {
            seek(to: time)
        }
        playback.player.playImmediately(atRate: rate)
        isPlaying = true
    }

    private func stopObserving() {
        if let observer = timeObserver {
            playback.player.removeTimeObserver(observer)
            timeObserver = nil
        }
        playback.player.pause()
    }

    private func togglePlayPause() {
        if isPlaying {
            playback.player.pause()
            isPlaying = false
        } else {
            if duration > 0, currentTime >= duration - 0.05 {
                playback.player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
                currentTime = 0
            }
            playback.player.playImmediately(atRate: rate)
            isPlaying = true
        }
    }

    // Step through observations, including clips with non-uniform frame spacing.
    private func poseStep(forward: Bool) -> some View {
        let frames = coach.capture.frames
        let target = forward
            ? frames.first(where: { $0.timestamp > currentTime + 0.002 })
            : frames.last(where: { $0.timestamp < currentTime - 0.002 })
        return Button {
            if let target { pauseAndSeek(to: target.timestamp) }
        } label: {
            Image(systemName: forward ? "forward.frame" : "backward.frame")
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(forward ? "Next tracked pose" : "Previous tracked pose")
        .disabled(target == nil)
    }

    private func cycleRate() {
        let idx = rates.firstIndex(of: rate) ?? 0
        rate = rates[(idx + 1) % rates.count]
        if isPlaying {
            playback.player.playImmediately(atRate: rate)
        }
    }

    private func seek(to seconds: Double) {
        currentTime = seconds
        let cm = CMTime(seconds: seconds, preferredTimescale: 600)
        playback.player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func pauseAndSeek(to seconds: Double) {
        playback.player.pause()
        isPlaying = false
        seek(to: seconds)
    }
}

/// Bare AVPlayerLayer view with resizeAspect so the video fills the exact aspect-ratio rect beneath SwingOverlayCanvas.
private struct SwingPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerContainer {
        let view = PlayerLayerContainer()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PlayerLayerContainer, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerLayerContainer: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
