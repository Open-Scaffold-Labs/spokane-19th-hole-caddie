import SwiftUI

/// Tools drawer for the Play HUD: Map Layers, Green Maps, Distance Arcs, Track Shot and Voice Notes, each with a pin
/// toggle that adds or removes the feature from the map. Track Shot stays unavailable because location stays off.
struct PlayToolsDrawer: View {
    @Binding var useSketchMap: Bool
    @Binding var showDistanceArcs: Bool
    @Binding var showGreenMapsButton: Bool
    let competitionMode: Bool
    let onOpenGreenMaps: () -> Void
    let onVoiceNotes: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "Tools")
            Text("Use the pin to add or remove a feature from the map.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)

            row(title: "Map Layers",
                detail: "Switch between satellite and illustrated maps. Illustrated works offline.",
                symbol: "square.2.layers.3d",
                pinned: !useSketchMap,
                pinEnabled: true,
                id: "mapLayers",
                onPin: { useSketchMap.toggle() },
                action: { useSketchMap.toggle() })

            row(title: "Green Maps",
                detail: competitionMode ? "Hidden in Competition Mode." : "3D Green and Heatmaps for approach shots and putt breaks.",
                symbol: "flag.circle",
                pinned: showGreenMapsButton,
                pinEnabled: !competitionMode,
                id: "greenMaps",
                onPin: { showGreenMapsButton.toggle() },
                action: onOpenGreenMaps)

            row(title: "Distance Arcs",
                detail: "Yardage arcs to the middle of the green.",
                symbol: "plus.circle",
                pinned: showDistanceArcs,
                pinEnabled: true,
                id: "distanceArcs",
                onPin: { showDistanceArcs.toggle() },
                action: { showDistanceArcs.toggle() })

            row(title: "Track Shot",
                detail: "Unavailable: shot tracking would need device location, which stays off.",
                symbol: "point.topleft.down.to.point.bottomright.curvepath",
                pinned: false,
                pinEnabled: false,
                id: "trackShot",
                onPin: {},
                action: {})

            row(title: "Voice Notes",
                detail: "Hold to speak a note for this hole. Transcribed on this iPhone.",
                symbol: "mic.fill",
                pinned: false,
                pinEnabled: false,
                id: "voiceNotes",
                onPin: {},
                action: onVoiceNotes)
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("play.tools.drawer")
    }

    private func row(title: String, detail: String, symbol: String, pinned: Bool, pinEnabled: Bool, id: String,
                     onPin: @escaping () -> Void, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 10) {
            Button(action: onPin) {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(pinned ? YardageBook.sheet : YardageBook.booked)
                    .frame(width: 44, height: 52)
                    .background(pinned ? YardageBook.booked : YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(!pinEnabled)
            .opacity(pinEnabled ? 1 : 0.4)
            .accessibilityLabel(pinned ? "Unpin \(title)" : "Pin \(title)")
            .accessibilityIdentifier("play.tools.pin.\(id)")

            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(YardageBook.text(.headline, weight: .semibold))
                            .foregroundStyle(YardageBook.ink)
                        Text(detail)
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(YardageBook.quietInk)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(id == "trackShot")
            .accessibilityIdentifier("play.tools.row.\(id)")
        }
        Divider().overlay(YardageBook.hairline)
        }
    }
}
