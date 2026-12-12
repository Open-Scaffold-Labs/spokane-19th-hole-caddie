import SwiftUI
import SpokaneGolfCore

/// Fixed list of the four Spokane municipal courses. No search and no custom course entry.
/// The list opens inline inside the pane (no menu, popover or sheet), so it can never straddle the fold.
struct SpokaneCoursePicker: View {
    @Environment(AppSessionModel.self) private var model
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                isOpen.toggle()
            } label: {
                HStack(spacing: 8) {
                    Text("Course")
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.quietInk)
                    Text(model.selectedCourse.displayName)
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(YardageBook.booked)
                    Spacer(minLength: 0)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .font(.system(.footnote, weight: .semibold))
                        .foregroundStyle(YardageBook.booked)
                }
                .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Course, \(model.selectedCourse.displayName)")
            .accessibilityHint(isOpen ? "Hides the course list" : "Shows the four Spokane courses")
            .accessibilityIdentifier("course-selector")

            if isOpen {
                VStack(spacing: 0) {
                    ForEach(SpokaneCourse.allCases, id: \.self) { course in
                        let isSelected = course == model.selectedCourse
                        Button {
                            model.selectCourse(course)
                            isOpen = false
                        } label: {
                            HStack {
                                Text(course.displayName)
                                    .font(.system(.body, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? YardageBook.booked : YardageBook.ink)
                                Spacer(minLength: 0)
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(.footnote, weight: .semibold))
                                        .foregroundStyle(YardageBook.booked)
                                }
                            }
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(course.displayName)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityIdentifier("course-option-\(course.rawValue)")
                        if course != SpokaneCourse.allCases.last { Divider() }
                    }
                }
                .background(YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
            }
        }
    }
}
