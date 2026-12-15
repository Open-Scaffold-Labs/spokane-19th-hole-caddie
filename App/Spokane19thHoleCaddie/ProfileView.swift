import SpokaneGolfCore
import SwiftUI

/// Profile: who you are, your pass, home course, Competition Mode default, Voice Caddie settings, shortcuts and a re-run
/// of onboarding. Everything is stored on this phone.
struct ProfileView: View {
    @Environment(GolferSession.self) private var session
    @State private var isConfirmingErase = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button {
                        session.closeProfile()
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                    }
                    .buttonStyle(.yardage(.secondary))
                    .accessibilityIdentifier("profile.back")
                    Spacer(minLength: 0)
                }
                YardageHeader(title: "Profile", subtitle: session.profile.name.isEmpty ? "Golfer" : session.profile.name)
                identityCard
                handicapAndCourse
                competitionCard
                voiceCard
                intentsCard
                feedbackCard
                setupCard
                creditsCard
                Text("Version \(Self.versionLabel). Your profile, shot log and rounds stay on this phone.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .accessibilityIdentifier("profile.version")
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .floatingTabBarClearance()
        .screenRoot("profile.root")
    }

    /// "0.2.0 (4)" from the bundle, so the label always matches the build installed from TestFlight.
    static var versionLabel: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    // MARK: Credits

    /// Where the course data comes from. OpenStreetMap's ODbL licence requires this credit to be visible in the app.
    private var creditsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Course data")
            Text("Map data © OpenStreetMap contributors, available under the Open Database License (openstreetmap.org/copyright).")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
                .accessibilityIdentifier("profile.osmCredit")
            Text("Course par, yardage totals and ratings: City of Spokane Parks & Recreation. Elevation: U.S. Geological Survey, 3D Elevation Program.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            Text("Privacy policy: openscaffoldlabs.com/apps/spokane-19th-hole-caddie/privacy")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
                .textSelection(.enabled)
        }
        .sheetCard()
    }

    // MARK: Identity

    private var identityCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "You")
            LabeledField(
                label: "Name", placeholder: "Golfer name",
                text: Binding(get: { session.profile.name }, set: { value in session.updateProfile { $0.name = value } }),
                identifier: "profile.name"
            )
            LabeledField(
                label: "Spokane Course Pass ID", placeholder: "Optional",
                text: Binding(get: { session.profile.coursePassID ?? "" }, set: { value in
                    session.updateProfile { $0.coursePassID = value.trimmingCharacters(in: .whitespaces).isEmpty ? nil : String(value.prefix(GolferProfile.passIDLimit)) }
                }),
                identifier: "profile.passID", keyboard: .number
            )
            Text(session.profile.coursePassID == nil ? "No pass saved. Not checked online." : "Saved on this phone. Not checked online.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
                .accessibilityIdentifier("profile.passNote")
        }
        .sheetCard()
    }

    private var handicapAndCourse: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(text: "Your game")
            Text("Handicap")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            ForEach(HandicapRange.allCases) { range in
                ChoiceRow(title: range.displayName, detail: nil, isSelected: session.profile.handicapRange == range, identifier: "profile.handicap.\(range.rawValue)") {
                    session.updateProfile { $0.handicapRange = range }
                }
            }
            Text("Home course")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            ForEach(SpokaneCourse.allCases, id: \.self) { course in
                ChoiceRow(title: course.displayName, detail: nil, isSelected: session.profile.homeCourse == course, identifier: "profile.course.\(course.rawValue)") {
                    session.updateProfile { $0.homeCourse = course }
                }
            }
        }
        .sheetCard()
    }

    // MARK: Competition and voice

    private var competitionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Competition Mode")
            SwitchRow(
                title: "Start every round in Competition Mode",
                subtitle: "Rounds open with flat distances only. You can still switch it on or off during a round from Play.",
                isOn: session.profile.competitionModeDefault,
                identifier: "profile.competitionDefault"
            ) {
                session.updateProfile { $0.competitionModeDefault.toggle() }
            }
        }
        .sheetCard()
    }

    private var voiceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Voice Caddie")
            Text("Speech is turned into text on your iPhone. Audio is not recorded or uploaded; recognized text is saved in the shot log on this phone.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            SwitchRow(
                title: "Speak on the phone speaker",
                subtitle: "Off: replies are spoken only through Bluetooth or wired earbuds, and otherwise shown as text with a tap.",
                isOn: session.profile.voice.speakOnPhoneSpeaker,
                identifier: "profile.speakerToggle"
            ) {
                session.updateProfile { $0.voice.speakOnPhoneSpeaker.toggle() }
            }
            SwitchRow(
                title: "Hey Spokane during a round",
                subtitle: "Listens only while a round is in progress and the app is open on screen.",
                isOn: session.profile.voice.heySpokaneEnabled,
                identifier: "profile.heySpokane"
            ) {
                session.updateProfile { $0.voice.heySpokaneEnabled.toggle() }
                session.voice.refreshWake()
            }
            HStack(spacing: 8) {
                Text("Log automatically after")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.ink)
                Spacer(minLength: 0)
                IconButton(systemName: "minus", label: "Wait less before logging", enabled: session.profile.voice.autoCommitSeconds > VoiceCaddieSettings.autoCommitRange.lowerBound, identifier: "profile.autoCommit.less") {
                    session.updateProfile { $0.voice.autoCommitSeconds -= 1 }
                }
                Text("\(session.profile.voice.autoCommitSeconds) s")
                    .font(YardageBook.text(.body, weight: .semibold))
                    .monospacedDigit()
                    .frame(minWidth: 40)
                    .accessibilityIdentifier("profile.autoCommit.value")
                IconButton(systemName: "plus", label: "Wait longer before logging", enabled: session.profile.voice.autoCommitSeconds < VoiceCaddieSettings.autoCommitRange.upperBound, identifier: "profile.autoCommit.more") {
                    session.updateProfile { $0.voice.autoCommitSeconds += 1 }
                }
            }
        }
        .sheetCard()
    }

    private var intentsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardTitle(text: "Siri and Shortcuts")
            Text("Ask Siri for any of these, or run them from the Shortcuts app. To use one from the Action Button, assign it in Settings. Start a round and Ask distance to pin open the app.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            intentLine("Start a round", "Start a round on your home course")
            intentLine("Log a shot", "Say what you hit and it is logged")
            intentLine("Ask distance to pin", "Hear your yards to the green")
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.intents")
    }

    private func intentLine(_ name: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name)
                .font(YardageBook.text(.subheadline, weight: .semibold))
                .foregroundStyle(YardageBook.ink)
            Text(detail)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
    }

    // MARK: Tee times and feedback

    private var feedbackCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Tee times and feedback")
            Text("Your saved tee times and what you tell us about booking, check-in and pace stay on this phone. Nothing is sent anywhere.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            Button("Tell us how booking went") {
                session.inlineFlow = .bookingAttempt
                session.selectedTab = .home
            }
            .buttonStyle(.yardage(.secondary, fillsWidth: true))
            .accessibilityIdentifier("profile.bookingFeedback")
            Button("Save your tee time") {
                session.inlineFlow = .teeTimeEditor(id: nil)
                session.selectedTab = .home
            }
            .buttonStyle(.yardage(.secondary, fillsWidth: true))
            .accessibilityIdentifier("profile.saveTeeTime")
        }
        .sheetCard()
    }

    // MARK: Setup

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "Setup")
            Button("Re-run Onboarding") { session.rerunOnboarding() }
                .buttonStyle(.yardage(.secondary, fillsWidth: true))
                .accessibilityIdentifier("profile.rerunOnboarding")
            if isConfirmingErase {
                Text("This clears your profile, shot log, rounds and saved swings from this phone. It cannot be undone.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.now)
                HStack(spacing: 8) {
                    Button("Erase") {
                        isConfirmingErase = false
                        session.eraseEverything()
                    }
                    .buttonStyle(.yardage(.destructive))
                    .accessibilityIdentifier("profile.eraseConfirm")
                    Button("Cancel") { isConfirmingErase = false }
                        .buttonStyle(.yardage(.secondary))
                        .accessibilityIdentifier("profile.eraseCancel")
                }
            } else {
                Button("Erase everything on this phone") { isConfirmingErase = true }
                    .buttonStyle(.yardage(.destructive, fillsWidth: true))
                    .accessibilityIdentifier("profile.erase")
            }
        }
        .sheetCard()
    }
}
