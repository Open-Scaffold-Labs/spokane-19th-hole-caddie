import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Yardage Book look: flat paper and sheet surfaces, ink text, system sans type.
enum YardageBook {
    static let paper = Color(hex: 0xf6f5f2)
    static let sheet = Color(hex: 0xffffff)
    static let ink = Color(hex: 0x1a1a1a)
    static let quietInk = Color(hex: 0x3a3a3a)
    static let booked = Color(hex: 0x1d4e89)
    static let arrived = Color(hex: 0x146c43)
    static let now = Color(hex: 0xc4312e)

    static let hairline = Color(hex: 0x1a1a1a).opacity(0.14)

    /// Inter when the app bundles it, the system font otherwise. Inter is not bundled yet, so this is the system font today.
    static let isInterBundled: Bool = {
        #if canImport(UIKit)
        return UIFont.familyNames.contains("Inter")
        #else
        return false
        #endif
    }()

    private static func pointSize(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: return 34
        case .title: return 28
        case .title2: return 22
        case .title3: return 20
        case .headline: return 17
        case .body: return 17
        case .callout: return 16
        case .subheadline: return 15
        case .footnote: return 13
        case .caption: return 12
        default: return 11
        }
    }

    static func text(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> Font {
        if isInterBundled { return Font.custom("Inter", size: pointSize(style), relativeTo: style).weight(weight) }
        return .system(style, design: .default, weight: weight)
    }

    /// Semibold sentence-case heading.
    static func heading(_ style: Font.TextStyle = .title3) -> Font {
        text(style, weight: .semibold)
    }

    static let body = text(.body)
    static let caption = text(.footnote)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 8) & 0xff) / 255,
            blue: Double(hex & 0xff) / 255
        )
    }
}

/// Flat white card with a hairline border.
struct SheetCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
    }
}

extension View {
    func sheetCard() -> some View { modifier(SheetCard()) }
}

/// A few concentric wavy contour lines. Decoration for headers only, never placed behind data.
struct ContourHeaderMark: Shape {
    var lineCount = 5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let maxRadius = Double(min(rect.width, rect.height) / 2)
        let steps = 120
        for line in 0..<lineCount {
            let fraction = Double(line + 1) / Double(lineCount)
            let base = maxRadius * 0.25 + maxRadius * 0.75 * fraction
            let phase = Double(line) * 0.9
            for step in 0...steps {
                let theta = Double(step) / Double(steps) * 2 * Double.pi
                let wobble = 1 + 0.07 * sin(3 * theta + phase) + 0.04 * sin(5 * theta - phase)
                let radius = base * wobble
                let point = CGPoint(x: Double(center.x) + radius * cos(theta) * 1.4, y: Double(center.y) + radius * sin(theta))
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
        return path
    }
}

/// Pane header: title and subtitle with the contour mark beside them.
struct YardageHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(YardageBook.heading(.title2))
                    .foregroundStyle(YardageBook.ink)
                Text(subtitle)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
            Spacer(minLength: 0)
            ContourHeaderMark()
                .stroke(YardageBook.booked.opacity(0.55), lineWidth: 1)
                .frame(width: 96, height: 56)
                .accessibilityHidden(true)
        }
    }
}
