import SpokaneGolfCore
import SwiftUI

/// "Set up by voice": the app asks each setup question out loud, listens, and fills in the same profile the manual form
/// fills. The leading pane holds every control; in two panes the trailing pane is a read-only recap, so nothing
/// interactive sits across the fold. Tapping a captured row, or "Switch to typing", continues in the manual form.
struct VoiceSetupView: View {
    @Environment(GolferSession.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    let mode: LayoutMode
    @State private var controller: VoiceSetupController?
    @FocusState private var typedFieldFocused: Bool
    private static let typedFieldID = "onboarding.voice.textRow"

    var body: some View {
        Group {
            if let controller {
                panes(controller)
            } else {
                YardageBook.paper
            }
        }
        .task {
            guard controller == nil else { return }
            let made = VoiceSetupController(speech: SpokaneSetupSpeech(), listener: EngineVoiceSetupListener(engine: session.voice.engine))
            controller = made
            await made.begin()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { controller?.pause() }
        }
        .onChange(of: controller?.outcome) { _, outcome in
            guard let outcome else { return }
            controller?.shutdown()
            switch outcome {
            case let .finished(values): session.completeVoiceSetup(values)
            case let .manual(values, focus): session.continueSetupByHand(values, focus: focus)
            }
        }
        .onDisappear { controller?.shutdown() }
    }

    @ViewBuilder
    private func panes(_ controller: VoiceSetupController) -> some View {
        switch mode {
        case .singlePane:
            column(controller)
        case let .twoPane(leading, _, trailing):
            HStack(spacing: 0) {
                column(controller).frame(width: CGFloat(leading.width))
                Rectangle()
                    .fill(YardageBook.hairline)
                    .frame(width: 1)
                    .frame(width: CGFloat(trailing.minX - leading.maxX))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                recap(controller).frame(width: CGFloat(trailing.width))
            }
        }
    }

    // MARK: Leading column

    private func column(_ controller: VoiceSetupController) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        YardageHeader(title: "Set up by voice", subtitle: controller.progressText)
                        questionCard(controller)
                        typedAnswer(controller)
                        if controller.isReviewing { saveBlock(controller) }
                        capturedRows(controller)
                        Button("Skip setup for now") { session.skipOnboarding() }
                            .buttonStyle(.yardage(.quiet))
                            .accessibilityIdentifier("onboarding.skip")
                    }
                    .padding(16)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: typedFieldFocused) { _, focused in
                    guard focused else { return }
                    // Wait for the keyboard to finish rising, then bring the field above the footer bar.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(350))
                        withAnimation { proxy.scrollTo(Self.typedFieldID, anchor: .bottom) }
                    }
                }
            }
            footer(controller)
        }
    }

    private func questionCard(_ controller: VoiceSetupController) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(controller.isReviewing ? "Here is what I have. Say save, or say change and a field name." : controller.question)
                .font(YardageBook.heading())
                .foregroundStyle(YardageBook.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("onboarding.voice.question")
            Text(controller.statusText)
                .font(YardageBook.caption)
                .foregroundStyle(controller.problem == nil ? YardageBook.quietInk : YardageBook.now)
                .accessibilityIdentifier("onboarding.voice.status")
            if !controller.liveTranscript.isEmpty {
                Text(controller.liveTranscript)
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.booked)
                    .accessibilityIdentifier("onboarding.voice.transcript")
            } else if !controller.heardLine.isEmpty {
                Text("Heard: \u{201C}\(controller.heardLine)\u{201D}")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.arrived)
                    .accessibilityIdentifier("onboarding.voice.heard")
            }
            HStack(spacing: 8) {
                Button {
                    controller.toggleListening()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: controller.isListening ? "stop.circle" : "mic")
                        Text(controller.isListening ? "Done talking" : "Answer")
                    }
                }
                .buttonStyle(.yardage(.primary))
                .disabled(controller.problem != nil || controller.isSpeaking)
                .accessibilityIdentifier("onboarding.voice.listen")
                IconButton(systemName: "arrow.counterclockwise", label: "Say the question again", identifier: "onboarding.voice.repeat") {
                    controller.repeatPrompt()
                }
                IconButton(
                    systemName: controller.isMuted ? "speaker.slash" : "speaker.wave.2",
                    label: controller.isMuted ? "Turn spoken questions on" : "Mute spoken questions",
                    identifier: "onboarding.voice.mute"
                ) {
                    controller.isMuted.toggle()
                }
                Spacer(minLength: 0)
            }
            if controller.problem != nil {
                Button("Enter by hand") { controller.switchToTyping() }
                    .buttonStyle(.yardage(.secondary))
                    .accessibilityIdentifier("onboarding.voice.manualFallback")
            }
        }
        .sheetCard()
    }

    private func typedAnswer(_ controller: VoiceSetupController) -> some View {
        @Bindable var controller = controller
        return HStack(spacing: 8) {
            TextField("Or type your answer", text: $controller.typedText)
                .focused($typedFieldFocused)
                .font(YardageBook.body)
                .padding(.horizontal, 12)
                .frame(minHeight: DuoLayoutRules.minTouchTargetPt)
                .background(YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                .submitLabel(.send)
                .onSubmit { controller.submitTyped() }
                .accessibilityIdentifier("onboarding.voice.text")
            Button("Send") { controller.submitTyped() }
                .buttonStyle(.yardage(.secondary))
                .disabled(controller.typedText.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("onboarding.voice.send")
        }
        .id(Self.typedFieldID)
    }

    private func saveBlock(_ controller: VoiceSetupController) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Save and finish") { controller.confirm() }
                .buttonStyle(.yardage(.primary, fillsWidth: true))
                .accessibilityIdentifier("onboarding.voice.save")
            Text("Tap any row below to change it by hand. Nothing leaves this phone.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
        }
    }

    private func capturedRows(_ controller: VoiceSetupController) -> some View {
        let values = controller.conversation.values
        return VStack(alignment: .leading, spacing: 8) {
            CardTitle(text: "What I have so far")
            ForEach(VoiceSetupField.allCases) { field in
                Button {
                    controller.editByHand(field)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(field.label)
                            .font(YardageBook.caption)
                            .foregroundStyle(YardageBook.quietInk)
                            .frame(width: 96, alignment: .leading)
                        Text(values.displayValue(field))
                            .font(YardageBook.body)
                            .foregroundStyle(values.isAnswered(field) ? YardageBook.ink : YardageBook.quietInk)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "pencil")
                            .foregroundStyle(YardageBook.booked)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: DuoLayoutRules.minTouchTargetPt, alignment: .leading)
                    .background(YardageBook.sheet, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(field.label), \(values.displayValue(field)). Edit by hand.")
                .accessibilityIdentifier("onboarding.voice.row.\(field.rawValue)")
            }
        }
    }

    private func footer(_ controller: VoiceSetupController) -> some View {
        HStack(spacing: 8) {
            Button("Back") { controller.back() }
                .buttonStyle(.yardage(.secondary))
                .disabled(!controller.conversation.canGoBack)
                .accessibilityIdentifier("onboarding.voice.back")
            Button("Skip") { controller.skip() }
                .buttonStyle(.yardage(.quiet))
                .disabled(!controller.conversation.canSkip)
                .accessibilityIdentifier("onboarding.voice.skip")
            Spacer(minLength: 0)
            Button("Switch to typing") { controller.switchToTyping() }
                .buttonStyle(.yardage(.secondary))
                .accessibilityIdentifier("onboarding.voice.typing")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        // The bar's divider and fill run to the screen edge on every side, while the buttons stay inside the safe area.
        .background {
            VStack(spacing: 0) {
                Rectangle().fill(YardageBook.hairline).frame(height: 1)
                YardageBook.sheet
            }
            .ignoresSafeArea(edges: [.leading, .trailing, .bottom])
        }
    }

    // MARK: Trailing recap (two panes)

    private func recap(_ controller: VoiceSetupController) -> some View {
        let values = controller.conversation.values
        return VStack(alignment: .leading, spacing: 10) {
            YardageHeader(title: "Your setup", subtitle: "Read only")
            ForEach(VoiceSetupField.allCases) { field in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: values.isAnswered(field) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(values.isAnswered(field) ? YardageBook.arrived : YardageBook.quietInk)
                        .accessibilityHidden(true)
                    Text(field.label)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                        .frame(width: 96, alignment: .leading)
                    Text(values.displayValue(field))
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.ink)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.voice.recap")
    }
}
