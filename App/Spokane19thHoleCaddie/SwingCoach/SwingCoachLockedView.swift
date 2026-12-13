import SpokaneGolfCore
import SwiftUI

/// What the Swing Coach slot shows while Competition Mode is on: a plain-language reason and a way back to the hole card.
/// It renders no video, no import control and no analysis.
struct SwingCoachLockedView: View {
    @Environment(GolferSession.self) private var session

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                YardageHeader(title: "Swing Coach", subtitle: "Locked in Competition Mode")
                CaddieModeSwitcher()
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "lock")
                            .foregroundStyle(YardageBook.now)
                            .accessibilityHidden(true)
                        CardTitle(text: SwingCoachAccess.lockedTitle)
                    }
                    Text(SwingCoachAccess.lockedMessage)
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.ink)
                        .accessibilityIdentifier("swing.locked.message")
                    Text(SwingCoachAccess.unlockHint)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                    Button("Back to the hole card") { session.showHoleCard() }
                        .buttonStyle(.yardage(.secondary, fillsWidth: true))
                        .accessibilityIdentifier("swing.locked.back")
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(YardageBook.now).frame(width: 3) }
                .sheetCard()
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("swing.locked")
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .floatingTabBarClearance()
        .screenRoot("play.root")
    }
}
