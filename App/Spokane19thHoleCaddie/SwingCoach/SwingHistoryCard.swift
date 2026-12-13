import AVKit
import SpokaneGolfCore
import SwiftUI

/// "This swing" actions (replay the clip, share the data) for the swing on screen.
struct SwingCurrentSwingCard: View {
    let coach: SwingCoachModel

    var body: some View {
        if let entry = coach.currentEntry {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(text: "This swing")
                Text(coach.savedSwingLabel ?? "Saved on this phone")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("swing-saved-label")
                if let note = coach.historyNote {
                    Text(note)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.now)
                        .accessibilityIdentifier("swing-history-note")
                }
                if coach.videoIdentifier != nil {
                    Button {
                        Task { await coach.playVideo() }
                    } label: {
                        Label("Play video", systemImage: "play.rectangle")
                            .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt)
                    }
                    .buttonStyle(.yardage(.secondary, fillsWidth: true))
                    .disabled(coach.isLoadingVideo || coach.videoAvailable == false)
                    .accessibilityIdentifier("swing-play-video")
                } else {
                    Text("No video link for this swing.")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                        .accessibilityIdentifier("swing-no-video-link")
                }
                if let message = coach.videoMessage {
                    Text(message)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.now)
                        .accessibilityIdentifier("swing-video-message")
                } else if coach.videoAvailable == false {
                    Text("The original video is no longer in Photos.")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.now)
                }
                ShareLink(
                    item: SwingExportDocument(id: entry.id, store: coach.historyStoreForExport, fallback: entry),
                    preview: SharePreview(entry.suggestedFileName())
                ) {
                    Label("Share swing data", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt)
                }
                .buttonStyle(.yardage(.secondary, fillsWidth: true))
                .accessibilityIdentifier("swing-share-data")
                Text("Shares the readings and pose points as a JSON file. It never includes the video.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .sheetCard()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("swing-current-card")
        }
    }
}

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
            Text("Saved on this phone only. The video stays in your Photos.")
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
                        Text("\(row.score)")
                            .font(.system(.title3, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(YardageBook.ink)
                    }
                    .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Swing from \(row.savedAt.formatted(date: .abbreviated, time: .shortened)), \(viewText(row)), score \(row.score)")
                .accessibilityHint("Opens this swing")
                .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("swing-history-row-\(row.id.uuidString)")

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

/// Full-screen player for the original clip, with a 44 pt Done button.
struct SwingVideoSheet: View {
    let playback: SwingPlayback
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Done", action: onClose)
                    .buttonStyle(.yardage(.secondary))
                    .accessibilityIdentifier("swing-video-done")
            }
            .padding(12)
            VideoPlayer(player: playback.player)
                .onAppear { playback.player.play() }
        }
        .background(YardageBook.sheet)
    }
}
