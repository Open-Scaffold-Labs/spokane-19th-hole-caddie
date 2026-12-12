import SwiftUI
import SpokaneGolfCore

/// Fixed list of the four Spokane municipal courses. No search and no custom course entry.
struct SpokaneCoursePicker: View {
    @Environment(AppSessionModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            Text("Course")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.quietInk)
            Menu {
                ForEach(SpokaneCourse.allCases, id: \.self) { course in
                    Button(course.displayName) { model.selectCourse(course) }
                }
            } label: {
                Text(model.selectedCourse.displayName)
                    .font(.system(.body, weight: .semibold))
                    .foregroundStyle(YardageBook.booked)
                    .padding(.horizontal, 12)
                    .frame(minHeight: DuoLayoutRules.minTouchTargetPt)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Course, \(model.selectedCourse.displayName)")
            Spacer(minLength: 0)
        }
    }
}
