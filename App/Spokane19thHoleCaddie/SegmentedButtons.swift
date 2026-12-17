import SwiftUI
import SpokaneGolfCore

/// Segmented control built from Buttons so every segment has an explicit hit region of at least 44 x 44 pt.
struct SegmentedButtons<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let isSelected = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    Text(option.title)
                        .font(.system(.subheadline, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(isSelected ? YardageBook.sheet : YardageBook.ink)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt)
                        .background(isSelected ? YardageBook.booked : Color.clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(minWidth: DuoLayoutRules.minTouchTargetPt, minHeight: DuoLayoutRules.minTouchTargetPt)
                .accessibilityLabel(option.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .background(YardageBook.sheet)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// Secondary tab switch: ink text with an underline on the selected tab, no fill. Used inside a pane so it reads as a
/// lighter level than the filled `SegmentedButtons` workspace switch above it. Every tab is at least 44 x 44 pt.
struct UnderlineTabs<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        // Side by side when every title fits at its full width; otherwise stacked, one tab per line. The titles keep
        // their full width (fixedSize), so a squeezed row would draw "Shared" on top of "Sample rounds" at large
        // text sizes instead of shrinking.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) {
                tabs
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 0) {
                tabs
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(YardageBook.hairline).frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private var tabs: some View {
        ForEach(options.indices, id: \.self) { index in
            let option = options[index]
            let isSelected = option.value == selection
            Button {
                selection = option.value
            } label: {
                VStack(spacing: 4) {
                    Text(option.title)
                        .font(.system(.subheadline, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? YardageBook.ink : YardageBook.quietInk)
                    Rectangle()
                        .fill(isSelected ? YardageBook.ink : Color.clear)
                        .frame(height: 2)
                }
                .fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: DuoLayoutRules.minTouchTargetPt, minHeight: DuoLayoutRules.minTouchTargetPt)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(option.title)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }
}
