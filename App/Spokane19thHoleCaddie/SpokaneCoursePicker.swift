import SwiftUI
import SpokaneGolfCore

/// Fixed list of the four Spokane municipal courses. No search and no custom course entry.
struct SpokaneCoursePicker: View {
    @Environment(AppSessionModel.self) private var model

    var body: some View {
        let selection = Binding<SpokaneCourse>(
            get: { model.selectedCourse },
            set: { model.selectCourse($0) }
        )
        HStack(spacing: 8) {
            Text("Course")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.quietInk)
            Picker("Course", selection: selection) {
                ForEach(SpokaneCourse.allCases, id: \.self) { course in
                    Text(course.displayName).tag(course)
                }
            }
            .pickerStyle(.menu)
            .tint(YardageBook.booked)
            .frame(minHeight: DuoLayoutRules.minTouchTargetPt)
            Spacer(minLength: 0)
        }
    }
}
