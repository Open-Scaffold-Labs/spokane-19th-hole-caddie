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
                        .foregroundStyle(isSelected ? YardageBook.sheet : YardageBook.ink)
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
