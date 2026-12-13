import SpokaneGolfCore
import SwiftUI

private struct HapticEvent: Equatable {
    var tick: Int
    var kind: ReplyHaptic
}

/// Hold to talk, "Hey Spokane" for an active round, a text box for the simulator, and the confirmation chip.
/// Replies are spoken only on Bluetooth or wired audio. On the phone speaker they stay silent: text plus a haptic tap.
struct VoiceCaddieBar: View {
    @Environment(GolferSession.self) private var session
    @State private var isHolding = false

    private var voice: VoiceCaddieController { session.voice }

    var body: some View {
        @Bindable var voice: VoiceCaddieController = session.voice
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                CardTitle(text: "Voice Caddie")
                Spacer(minLength: 0)
                Text(session.competitionMode ? "Flat distances only" : "On your iPhone")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
            talkButton
            SwitchRow(
                title: "Hey Spokane",
                subtitle: session.isRoundActive ? "Say \"Hey Spokane\" then your shot or score." : "Available once a round has started.",
                isOn: session.profile.voice.heySpokaneEnabled && session.isRoundActive,
                identifier: "voice.hey",
                isEnabled: session.isRoundActive
            ) {
                session.updateProfile { $0.voice.heySpokaneEnabled.toggle() }
                session.voice.refreshWake()
            }
            textEntry(text: $voice.typedText)
            if let draft = voice.draft { chip(draft) }
            replyLine
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice.bar")
        .onChange(of: voice.phase) { _, _ in
            // A press cut off by leaving the app never delivers its release, so clear it.
            isHolding = false
        }
        .sensoryFeedback(trigger: HapticEvent(tick: voice.hapticTick, kind: voice.hapticKind)) { _, new in
            switch new.kind {
            case .none: return nil
            case .shortTap: return .impact(weight: .light)
            case .longTap: return .impact(weight: .heavy)
            }
        }
    }

    // MARK: Hold to talk

    private var talkButton: some View {
        let listening = voice.engine.state == .listening
        return HStack(spacing: 8) {
            Image(systemName: listening ? "waveform" : "mic.fill")
            Text(listening ? "Listening…" : "Hold to talk")
        }
        .font(YardageBook.text(.body, weight: .semibold))
        .foregroundStyle(YardageBook.sheet)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(listening ? YardageBook.now : YardageBook.booked, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !isHolding else { return }
                    isHolding = true
                    voice.beginHoldToTalk()
                }
                .onEnded { _ in
                    isHolding = false
                    voice.endHoldToTalk()
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hold to talk")
        .accessibilityHint("Press and hold, say your shot or score, then let go. Double tap to start or stop.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            if listening { voice.endHoldToTalk() } else { voice.beginHoldToTalk() }
        }
        .accessibilityIdentifier("voice.talk")
    }

    // MARK: Text fallback

    private func textEntry(text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            TextField("Or type: 7 iron, 150 out, short right", text: text)
                .font(YardageBook.body)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.send)
                .onSubmit { voice.submitTyped() }
                .padding(.horizontal, 12)
                .frame(minHeight: DuoLayoutRules.minTouchTargetPt)
                .background(YardageBook.paper, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(YardageBook.hairline, lineWidth: 1))
                .accessibilityLabel("Type what you hit or scored")
                .accessibilityIdentifier("voice.textInput")
            Button("Send") { voice.submitTyped() }
                .buttonStyle(.yardage(.secondary))
                .disabled(voice.typedText.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("voice.submit")
        }
    }

    // MARK: Chip

    private func chip(_ draft: VoiceDraft) -> some View {
        let waitingOnQuestion = draft.outcome.needsQuestion != nil
        return VStack(alignment: .leading, spacing: 8) {
            Text(draft.summary)
                .font(YardageBook.text(.body, weight: .semibold))
                .foregroundStyle(YardageBook.ink)
                .accessibilityIdentifier("voice.chipSummary")
            Text("Heard: \"\(draft.transcript)\"")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            if let question = draft.outcome.needsQuestion {
                Text(question.text)
                    .font(YardageBook.text(.subheadline, weight: .semibold))
                    .foregroundStyle(YardageBook.now)
                    .accessibilityIdentifier("voice.chipQuestion")
            }
            ForEach(draft.outcome.warnings, id: \.self) { warning in
                Text(warning)
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.now)
            }
            if case let .shot(shot) = draft.command, shot.distanceIsGuess {
                Text("Assumed the number is your distance to the pin. Tap Edit if it is not.")
                    .font(YardageBook.caption)
                    .foregroundStyle(YardageBook.quietInk)
            }
            Text(voice.statusLine)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
                .accessibilityIdentifier("voice.chipStatus")
            HStack(spacing: 8) {
                Button("Log") { voice.commitDraft() }
                    .buttonStyle(.yardage(.primary))
                    .disabled(waitingOnQuestion)
                    .accessibilityIdentifier("voice.commit")
                Button("Edit") { voice.editDraft() }
                    .buttonStyle(.yardage(.secondary))
                    .accessibilityIdentifier("voice.edit")
                Button("Undo") { voice.undo() }
                    .buttonStyle(.yardage(.secondary))
                    .accessibilityIdentifier("voice.undo")
            }
        }
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Rectangle().fill(YardageBook.booked).frame(width: 3) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice.chip")
    }

    // MARK: Reply

    @ViewBuilder
    private var replyLine: some View {
        if voice.draft == nil {
            VStack(alignment: .leading, spacing: 6) {
                if case let .unavailable(message) = voice.engine.state {
                    Text(message)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.now)
                        .accessibilityIdentifier("voice.unavailable")
                }
                if let reply = voice.lastReply, !reply.text.isEmpty {
                    Text(reply.text)
                        .font(YardageBook.body)
                        .foregroundStyle(YardageBook.ink)
                        .accessibilityIdentifier("voice.reply")
                } else {
                    Text(voice.statusLine)
                        .font(YardageBook.caption)
                        .foregroundStyle(YardageBook.quietInk)
                        .accessibilityIdentifier("voice.status")
                }
                if !session.journal.activeEntries().isEmpty {
                    Button("Undo last") { voice.undo() }
                        .buttonStyle(.yardage(.quiet))
                        .accessibilityIdentifier("voice.undoLast")
                }
            }
        }
    }
}
