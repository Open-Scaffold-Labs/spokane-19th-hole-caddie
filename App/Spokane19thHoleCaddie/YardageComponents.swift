import SpokaneGolfCore
import SwiftUI

/// Flat button look used across the app. Every button is at least 44 x 44 pt.
struct YardageButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet, destructive }

    var kind: Kind = .secondary
    var fillsWidth = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let foreground: Color
        let background: Color
        let border: Color
        switch kind {
        case .primary:
            foreground = YardageBook.sheet
            background = YardageBook.booked
            border = YardageBook.booked
        case .secondary:
            foreground = YardageBook.booked
            background = YardageBook.sheet
            border = YardageBook.hairline
        case .quiet:
            foreground = YardageBook.ink
            background = Color.clear
            border = Color.clear
        case .destructive:
            foreground = YardageBook.now
            background = YardageBook.sheet
            border = YardageBook.now.opacity(0.5)
        }
        return configuration.label
            .font(YardageBook.text(.subheadline, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 14)
            .frame(minWidth: DuoLayoutRules.minTouchTargetPt, minHeight: DuoLayoutRules.minTouchTargetPt)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .background(background.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(border, lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == YardageButtonStyle {
    static func yardage(_ kind: YardageButtonStyle.Kind = .secondary, fillsWidth: Bool = false) -> YardageButtonStyle {
        YardageButtonStyle(kind: kind, fillsWidth: fillsWidth)
    }
}

extension View {
    /// Keeps the last row of a scrolling screen clear of the floating tab bar (iOS 27 draws it over scroll content).
    func floatingTabBarClearance() -> some View {
        contentMargins(.bottom, 96, for: .scrollContent)
    }

    /// Paints the status bar area paper, so a header that scrolls up never shows through behind the clock.
    func statusBarBacking() -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            Color.clear
                .frame(height: 0)
                .background(YardageBook.paper.ignoresSafeArea(edges: .top))
                .accessibilityHidden(true)
        }
    }

    /// Marks a screen root so UI tests can find it. The container is a real accessibility element holding its children.
    func screenRoot(_ identifier: String) -> some View {
        accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
    }
}

/// A switch drawn as a button, so the whole 44 pt row is the touch target.
struct SwitchRow: View {
    let title: String
    var subtitle: String?
    let isOn: Bool
    let identifier: String
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(YardageBook.text(.subheadline, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                    if let subtitle {
                        Text(subtitle)
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)
                Capsule()
                    .fill(isOn ? YardageBook.ink : YardageBook.sheet)
                    .overlay(Capsule().stroke(YardageBook.hairline, lineWidth: 1))
                    .frame(width: 44, height: 26)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle()
                            .fill(isOn ? YardageBook.sheet : YardageBook.quietInk)
                            .frame(width: 20, height: 20)
                            .padding(3)
                    }
            }
            .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

/// One selectable row: a label, an optional detail line, and a check mark when chosen.
struct ChoiceRow: View {
    let title: String
    var detail: String?
    let isSelected: Bool
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(YardageBook.text(.body, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? YardageBook.booked : YardageBook.ink)
                    if let detail {
                        Text(detail)
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? YardageBook.booked : YardageBook.quietInk.opacity(0.5))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
            .background(YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(isSelected ? YardageBook.booked : YardageBook.hairline, lineWidth: isSelected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

/// Square icon button with a 44 pt frame.
struct IconButton: View {
    let systemName: String
    let label: String
    var enabled = true
    var identifier: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(enabled ? YardageBook.booked : YardageBook.quietInk.opacity(0.35))
                .frame(width: DuoLayoutRules.minTouchTargetPt, height: DuoLayoutRules.minTouchTargetPt)
                .background(enabled ? YardageBook.sheet : YardageBook.paper, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline.opacity(enabled ? 1 : 0.5), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier ?? "")
    }
}

/// Label above a text field, with the field at least 44 pt tall.
struct LabeledField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    let identifier: String
    var keyboard: KeyboardKind = .text

    enum KeyboardKind { case text, number, email }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            TextField(placeholder, text: $text)
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.ink)
                .keyboardType(keyboard == .number ? .numberPad : keyboard == .email ? .emailAddress : .default)
                .textContentType(keyboard == .email ? .emailAddress : nil)
                .textInputAutocapitalization(keyboard == .text ? .words : .never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .frame(minHeight: DuoLayoutRules.minTouchTargetPt)
                .background(YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier)
        }
    }
}

/// Section title used inside cards.
struct CardTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(YardageBook.heading())
            .foregroundStyle(YardageBook.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The Competition Mode switch, shared by Play and Profile. Turning it off during a round asks for a confirming tap in
/// the same pane (an inline row, never a sheet), so nothing can straddle the fold.
struct CompetitionModeRow: View {
    @Environment(GolferSession.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SwitchRow(
                title: "Competition Mode",
                subtitle: "Flat GPS distances only. No elevation, no club advice, no tendencies. Shots and scores are still logged.",
                isOn: session.competitionMode,
                identifier: "competition.toggle"
            ) {
                session.requestCompetitionMode(!session.competitionMode)
            }
            if session.isConfirmingCompetitionOff {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Turn Competition Mode off in the middle of a round?")
                        .font(YardageBook.text(.subheadline, weight: .semibold))
                        .foregroundStyle(YardageBook.ink)
                    Text("Elevation, plays-like yardage and club suggestions come back.")
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                    HStack(spacing: 8) {
                        Button("Turn off") { session.confirmCompetitionOff() }
                            .buttonStyle(.yardage(.destructive))
                            .accessibilityIdentifier("competition.confirmOff")
                        Button("Keep it on") { session.cancelCompetitionOff() }
                            .buttonStyle(.yardage(.secondary))
                            .accessibilityIdentifier("competition.keepOn")
                    }
                }
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(YardageBook.now).frame(width: 3) }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("competition.confirmPanel")
            }
        }
    }
}
