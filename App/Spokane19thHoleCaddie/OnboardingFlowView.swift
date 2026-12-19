import SpokaneGolfCore
import SwiftUI

enum OnboardingStage: Equatable {
    case welcome, step, summary
}

/// "Tell me about your game": welcome, five short steps and a summary. Skippable with defaults, and re-runnable from
/// Profile. Everything entered here is stored on this phone only. In two panes the questions stay in the leading pane
/// and the trailing pane is a read-only recap, so nothing interactive sits across the fold.
struct OnboardingFlowView: View {
    @Environment(GolferSession.self) private var session
    let mode: LayoutMode
    @State private var heardLine: String?
    @State private var voiceText = ""
    /// The full club list on the bag step stays collapsed until the golfer asks for it.
    @State private var showsClubList = false
    @FocusState private var voiceFieldFocused: Bool
    private static let voiceFieldID = "onboarding.voiceField"

    var body: some View {
        Group {
            switch mode {
            case .singlePane:
                column
            case let .twoPane(leading, _, trailing):
                HStack(spacing: 0) {
                    column.frame(width: CGFloat(leading.width))
                    Rectangle()
                        .fill(YardageBook.hairline)
                        .frame(width: 1)
                        .frame(width: CGFloat(trailing.minX - leading.maxX))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    recap.frame(width: CGFloat(trailing.width))
                }
            }
        }
        .background(YardageBook.paper)
        .screenRoot("onboarding.root")
        .onAppear { session.voice.intent = .onboarding }
        .onDisappear { session.voice.intent = .round }
        .onChange(of: session.voice.lastIntake) { _, intake in
            guard intake != nil, let heard = session.voice.consumeIntake() else { return }
            apply(heard)
        }
    }

    // MARK: Column

    private var column: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        YardageHeader(title: headerTitle, subtitle: headerSubtitle)
                        stageContent
                    }
                    .padding(16)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: voiceFieldFocused) { _, focused in
                    guard focused else { return }
                    // Wait for the keyboard to finish rising, then bring the field above the Back / Next bar.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(350))
                        withAnimation { proxy.scrollTo(Self.voiceFieldID, anchor: .bottom) }
                    }
                }
            }
            footer
        }
    }

    private var headerTitle: String {
        switch session.onboardingStage {
        case .welcome: return "Spokane 19th Hole & Caddie"
        case .step: return session.profile.onboarding.currentStep.title
        case .summary: return "You're set"
        }
    }

    private var headerSubtitle: String {
        switch session.onboardingStage {
        case .welcome: return "Municipal golf, your way"
        case .step: return "Step \(session.profile.onboarding.stepNumber) of \(OnboardingState.stepCount)"
        case .summary: return "Check it over. You can change any of it later in Profile."
        }
    }

    @ViewBuilder
    private var stageContent: some View {
        switch session.onboardingStage {
        case .welcome: welcome
        case .step:
            switch session.profile.onboarding.currentStep {
            case .nameAndPass: nameAndPass
            case .handicap: handicap
            case .homeCourse: homeCourse
            case .bagAndMiss: bagAndMiss
            case .favoriteGames: favoriteGames
            }
        case .summary: summary
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            if session.onboardingStage != .welcome {
                Button("Back") { goBack() }
                    .buttonStyle(.yardage(.secondary))
                    .accessibilityIdentifier("onboarding.back")
            }
            Button("Skip for now") { session.skipOnboarding() }
                .buttonStyle(.yardage(.quiet))
                .accessibilityIdentifier("onboarding.skip")
            Spacer(minLength: 0)
            Button(nextTitle) { goNext() }
                .buttonStyle(.yardage(.primary))
                .accessibilityIdentifier("onboarding.next")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        // The bar's divider and fill run to the screen edge on every side, including the trailing safe area on the
        // iPhone Duo closed, while the buttons stay inside the safe area.
        .background {
            VStack(spacing: 0) {
                Rectangle().fill(YardageBook.hairline).frame(height: 1)
                YardageBook.sheet
            }
            .ignoresSafeArea(edges: [.leading, .trailing, .bottom])
        }
    }

    private var nextTitle: String {
        switch session.onboardingStage {
        case .welcome: return "Get started"
        case .step: return session.profile.onboarding.currentStep == .favoriteGames ? "Review" : "Next"
        case .summary: return "Finish"
        }
    }

    private func goNext() {
        switch session.onboardingStage {
        case .welcome:
            session.updateProfile { $0.onboarding.restart() }
            session.onboardingStage = .step
        case .step:
            if session.profile.onboarding.currentStep == .favoriteGames {
                session.onboardingStage = .summary
            } else {
                session.updateProfile { $0.onboarding.advance() }
            }
        case .summary:
            session.finishOnboarding()
        }
    }

    private func goBack() {
        switch session.onboardingStage {
        case .welcome: break
        case .step:
            if session.profile.onboarding.currentStep == .nameAndPass {
                session.onboardingStage = .welcome
            } else {
                session.updateProfile { $0.onboarding.goBack() }
            }
        case .summary:
            session.onboardingStage = .step
        }
    }

    // MARK: Welcome

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("A caddie in your pocket for Downriver, Esmeralda, Indian Canyon and The Creek at Qualchan.")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.ink)
            VStack(alignment: .leading, spacing: 8) {
                benefit("flag", "Yardages and hole cards for the four City of Spokane courses")
                benefit("mic", "Talk to your caddie: log a shot or a score by voice, on your iPhone")
                benefit("person.2", "Nassau, Skins, Match Play, Stableford, Best Ball and Wolf, with the tab settled for you")
            }
            .sheetCard()
            Text("Five quick questions, about a minute. Your name and Pass ID stay on this phone and are never sent anywhere.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
    }

    private func benefit(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(YardageBook.booked)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(text)
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.ink)
        }
    }

    // MARK: Steps

    private var nameAndPass: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledField(
                label: "Your name", placeholder: "Golfer name",
                text: Binding(get: { session.profile.name }, set: { value in session.updateProfile { $0.name = value } }),
                identifier: "onboarding.name"
            )
            LabeledField(
                label: "Spokane Course Pass ID (optional)", placeholder: "Leave blank if you don't have one",
                text: Binding(get: { session.profile.coursePassID ?? "" }, set: { value in
                    session.updateProfile { $0.coursePassID = value.trimmingCharacters(in: .whitespaces).isEmpty ? nil : String(value.prefix(GolferProfile.passIDLimit)) }
                }),
                identifier: "onboarding.passID", keyboard: .number
            )
            Text("Stored on this phone only. The app does not check the ID online.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            voiceBlock
        }
    }

    private var handicap: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Roughly where is your handicap?")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.ink)
            ForEach(HandicapRange.allCases) { range in
                ChoiceRow(
                    title: range.displayName, detail: nil, isSelected: session.profile.handicapRange == range,
                    identifier: "onboarding.handicap.\(range.rawValue)"
                ) {
                    session.updateProfile { profile in
                        profile.handicapRange = range
                        profile.rebuildBag(driverYards: profile.driverYards ?? range.typicalDriverYards, driverEntered: profile.driverCarryIsEntered)
                    }
                }
            }
        }
    }

    private var homeCourse: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Which City course do you play most?")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.ink)
            ForEach(SpokaneCourse.allCases, id: \.self) { course in
                ChoiceRow(
                    title: course.displayName, detail: nil, isSelected: session.profile.homeCourse == course,
                    identifier: "onboarding.course.\(course.rawValue)"
                ) {
                    session.updateProfile { $0.homeCourse = course }
                }
            }
        }
    }

    private var bagAndMiss: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(text: "How far do you hit these two clubs?")
                anchorCard(
                    title: "Driver carry", yards: driverYards, valueIdentifier: "onboarding.driverYards",
                    lessIdentifier: "onboarding.driver.less", moreIdentifier: "onboarding.driver.more",
                    step: 10, clubName: "Driver",
                    canDecrease: driverYards > DefaultBagBuilder.driverRange.lowerBound,
                    canIncrease: driverYards < DefaultBagBuilder.driverRange.upperBound,
                    change: { changeDriver(by: $0) }
                )
                anchorCard(
                    title: "7-iron carry", yards: sevenIronYards, valueIdentifier: "onboarding.sevenIronYards",
                    lessIdentifier: "onboarding.sevenIron.less", moreIdentifier: "onboarding.sevenIron.more",
                    step: 5, clubName: "7-iron",
                    canDecrease: sevenIronYards > DefaultBagBuilder.sevenIronRange.lowerBound,
                    canIncrease: sevenIronYards < DefaultBagBuilder.sevenIronRange.upperBound,
                    change: { changeSevenIron(by: $0) }
                )
                Text("We estimate the rest of your bag from these two clubs, then replace each club with your real average once you log 5 shots.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("onboarding.bag.anchorsHelp")
            }
            .sheetCard()
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showsClubList.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Text(showsClubList ? "Hide club list" : "Customize all \(session.profile.bag.count) clubs")
                        Spacer(minLength: 0)
                        Image(systemName: showsClubList ? "chevron.up" : "chevron.down")
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.yardage(.secondary, fillsWidth: true))
                .accessibilityIdentifier("onboarding.bag.toggle")
                .accessibilityValue(showsClubList ? "Expanded" : "Collapsed")
                if showsClubList {
                    CardTitle(text: "Your bag")
                    BagEditorView(idPrefix: "onboarding.bag")
                }
            }
            .sheetCard()
            VStack(alignment: .leading, spacing: 8) {
                CardTitle(text: "Your typical miss")
                ForEach(TypicalMiss.allCases) { miss in
                    ChoiceRow(
                        title: miss.displayName, detail: nil, isSelected: session.profile.typicalMiss == miss,
                        identifier: "onboarding.miss.\(miss.rawValue)"
                    ) {
                        session.updateProfile { $0.typicalMiss = miss }
                    }
                }
            }
            .sheetCard()
        }
    }

    /// One anchor club: its name and a minus / value / plus row. Stacked, so each card stays clear of the fold.
    private func anchorCard(
        title: String, yards: Int, valueIdentifier: String, lessIdentifier: String, moreIdentifier: String,
        step: Int, clubName: String, canDecrease: Bool, canIncrease: Bool, change: @escaping (Int) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(YardageBook.text(.subheadline, weight: .semibold))
                .foregroundStyle(YardageBook.ink)
            HStack(spacing: 8) {
                IconButton(systemName: "minus", label: "\(clubName) \(step) yards shorter", enabled: canDecrease, identifier: lessIdentifier) { change(-step) }
                Text("\(yards) yd")
                    .font(YardageBook.text(.title3, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(YardageBook.ink)
                    .frame(minWidth: 90)
                    .accessibilityLabel("\(clubName) carry \(yards) yards")
                    .accessibilityIdentifier(valueIdentifier)
                IconButton(systemName: "plus", label: "\(clubName) \(step) yards longer", enabled: canIncrease, identifier: moreIdentifier) { change(step) }
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(YardageBook.paper, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    private var driverYards: Int {
        session.profile.driverYards ?? session.profile.handicapRange.typicalDriverYards
    }

    private var sevenIronYards: Int {
        session.profile.sevenIronYards ?? DefaultBagBuilder.suggestedSevenIron(driverYards: driverYards)
    }

    private func changeDriver(by delta: Int) {
        let current = driverYards
        let next = min(max(current + delta, DefaultBagBuilder.driverRange.lowerBound), DefaultBagBuilder.driverRange.upperBound)
        guard next != current else { return }
        session.updateProfile { $0.rebuildBag(driverYards: next) }
    }

    private func changeSevenIron(by delta: Int) {
        let current = sevenIronYards
        let next = min(max(current + delta, DefaultBagBuilder.sevenIronRange.lowerBound), DefaultBagBuilder.sevenIronRange.upperBound)
        guard next != current else { return }
        let driver = driverYards
        session.updateProfile {
            $0.rebuildBag(driverYards: driver, sevenIronYards: next, driverEntered: $0.driverCarryIsEntered, sevenIronEntered: true)
        }
    }

    private var favoriteGames: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Pick the games you like to play. You can change your mind any time.")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.ink)
            ForEach(GameKind.allCases) { kind in
                ChoiceRow(
                    title: kind.displayName, detail: kind.summary,
                    isSelected: session.profile.favoriteGames.contains { $0.kind == kind },
                    identifier: "onboarding.game.\(kind.rawValue)"
                ) {
                    session.updateProfile { $0.toggleGame(kind) }
                }
            }
        }
    }

    // MARK: Summary

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                recapLine("Name", session.profile.name.isEmpty ? "Golfer" : session.profile.name)
                recapLine("Pass ID", session.profile.coursePassID ?? "None")
                recapLine("Handicap", session.profile.handicapRange.displayName)
                recapLine("Home course", session.profile.homeCourse?.displayName ?? "Not set")
                recapLine("Driver", session.profile.driverYards.map { "\($0) yd" } ?? "Not set")
                recapLine("7-iron", session.profile.sevenIronYards.map { "\($0) yd" } ?? "Not set")
                recapLine("Typical miss", session.profile.typicalMiss.displayName)
                recapLine("Bag", "\(session.profile.bag.count) clubs")
                recapLine("Games", session.profile.favoriteGames.isEmpty ? "None picked" : session.profile.favoriteGames.map(\.kind.displayName).joined(separator: ", "))
            }
            .sheetCard()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("onboarding.summary")
            voiceBlock
        }
    }

    private func recapLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
                .frame(width: 92, alignment: .leading)
            Text(value)
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.ink)
            Spacer(minLength: 0)
        }
    }

    // MARK: Voice intake

    /// "Or just tell me about your game": on-device speech, with a text box for the simulator.
    private var voiceBlock: some View {
        let engine = session.voice.engine
        let listening = engine.state == .listening
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if listening { session.voice.endHoldToTalk() } else { session.voice.beginHoldToTalk() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: listening ? "stop.circle" : "mic")
                    Text(listening ? "Listening. Tap when you're done" : "Or just tell me about your game")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.yardage(.secondary, fillsWidth: true))
            .accessibilityIdentifier("onboarding.voice")
            if listening, !engine.partialTranscript.isEmpty {
                Text(engine.partialTranscript)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
            Text("Try: \"I'm a 14 handicap, I play Downriver, I hit my driver 240, I miss right.\" It runs on your iPhone.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            HStack(spacing: 8) {
                TextField("Or type it here", text: $voiceText)
                    .focused($voiceFieldFocused)
                    .font(YardageBook.body)
                    .padding(.horizontal, 12)
                    .frame(minHeight: DuoLayoutRules.minTouchTargetPt)
                    .background(YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                    .accessibilityIdentifier("onboarding.voiceText")
                Button("Send") {
                    let text = voiceText
                    voiceText = ""
                    session.voice.submit(text)
                }
                .buttonStyle(.yardage(.secondary))
                .disabled(voiceText.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("onboarding.voiceSend")
            }
            .id(Self.voiceFieldID)
            if let heardLine {
                Text(heardLine)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.arrived)
                    .accessibilityIdentifier("onboarding.heard")
            } else if case let .unavailable(message) = engine.state {
                Text(message)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.now)
                    .accessibilityIdentifier("onboarding.voiceUnavailable")
            }
        }
    }

    private func apply(_ intake: OnboardingIntake) {
        session.updateProfile { $0.apply(intake) }
        var parts: [String] = []
        if let range = intake.handicapRange { parts.append("handicap \(range.displayName)") }
        if let course = intake.course { parts.append(course.displayName) }
        if let yards = intake.driverYards { parts.append("driver \(yards) yd") }
        if let miss = intake.typicalMiss { parts.append("miss \(miss.displayName.lowercased())") }
        heardLine = parts.isEmpty ? nil : "Heard: " + parts.joined(separator: ", ") + ". Filled in for you."
    }

    // MARK: Trailing recap (two panes)

    private var recap: some View {
        VStack(alignment: .leading, spacing: 10) {
            YardageHeader(title: "Your setup", subtitle: "Read only")
            ForEach(OnboardingStep.allCases, id: \.self) { step in
                let done = step.rawValue < session.profile.onboarding.currentStep.rawValue || session.onboardingStage == .summary
                HStack(spacing: 8) {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(done ? YardageBook.arrived : YardageBook.quietInk)
                        .accessibilityHidden(true)
                    Text(step.title)
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.ink)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
    }
}
