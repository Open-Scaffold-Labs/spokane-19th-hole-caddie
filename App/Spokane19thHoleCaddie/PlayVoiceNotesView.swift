import SwiftUI
import SpokaneGolfCore

/// Voice notes for one course and hole, kept on this phone only (no database change, nothing sent to a server).
/// Keyed by course and hole so each hole keeps its own notes.
enum PlayVoiceNoteStore {
    private static func key(course: SpokaneCourse, hole: Int) -> String {
        "play.voiceNotes.\(course.rawValue).\(hole)"
    }

    static func load(course: SpokaneCourse, hole: Int) -> [String] {
        UserDefaults.standard.stringArray(forKey: key(course: course, hole: hole)) ?? []
    }

    static func save(_ notes: [String], course: SpokaneCourse, hole: Int) {
        UserDefaults.standard.set(notes, forKey: key(course: course, hole: hole))
    }
}

/// Tools drawer > Voice Notes: hold to talk, and the words are transcribed on this iPhone by the same on-device
/// Apple speech recognition the Voice Caddie uses. The microphone opens only while the button is held: no wake word,
/// no background recording, no audio kept. Works the same in Competition Mode, like spoken notes in the Voice Caddie.
///
/// The transcription goes through the same VoiceCaddieParser the Voice Caddie uses. When it describes shots or the
/// hole result, the golfer sees what was understood and confirms or discards it before anything is saved. The note
/// text is always kept. When nothing parses as stats, the note is saved as plain text.
struct PlayVoiceNotesView: View {
    let course: SpokaneCourse
    let courseName: String
    let holeNumber: Int
    let par: Int?
    /// Saves confirmed stats (shots, hole result) plus the note text to the round journal.
    let onConfirmStats: (VoiceNoteInterpretation) -> Void

    @State private var engine = SpokaneVoiceEngine()
    @State private var notes: [String] = []
    @State private var holding = false
    @State private var status = "Hold the button and speak your note."
    @State private var pending: VoiceNoteInterpretation?
    @State private var typed = ""
    @FocusState private var typing: Bool

    var body: some View {
        ScrollViewReader { proxy in
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(text: "Voice Notes · Hole \(holeNumber)")
            Text("Transcribed on this iPhone. Audio is not saved and never leaves the phone.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)

            Label(holding ? "Listening… release to finish" : "Hold to record", systemImage: holding ? "waveform" : "mic.fill")
                .font(YardageBook.text(.headline, weight: .semibold))
                .foregroundStyle(holding ? YardageBook.sheet : YardageBook.ink)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(holding ? YardageBook.ink : YardageBook.sheet, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(YardageBook.ink, lineWidth: 1.5))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in if !holding { begin() } }
                        .onEnded { _ in end() }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Hold to record a voice note")
                .accessibilityIdentifier("play.voiceNotes.record")

            if holding, !engine.partialTranscript.isEmpty {
                Text(engine.partialTranscript)
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.ink)
                    .accessibilityIdentifier("play.voiceNotes.partial")
            }

            HStack(spacing: 8) {
                TextField("Or type the note", text: $typed)
                    .focused($typing)
                    .submitLabel(.done)
                    .onSubmit { typing = false }
                    .textFieldStyle(.roundedBorder)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("play.voiceNotes.typed")
                Button("Use") {
                    let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return }
                    typed = ""
                    typing = false
                    receive(text)
                }
                .buttonStyle(.yardage(.secondary))
                .accessibilityIdentifier("play.voiceNotes.useTyped")
            }

            if let pending {
                confirmation(pending)
            }

            Text(status)
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
                .accessibilityIdentifier("play.voiceNotes.status")

            if notes.isEmpty {
                Text("No voice notes for \(courseName) hole \(holeNumber) yet.")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.quietInk)
            } else {
                ForEach(Array(notes.enumerated()), id: \.offset) { index, note in
                    HStack(alignment: .top, spacing: 8) {
                        Text(note)
                            .font(YardageBook.body)
                            .foregroundStyle(YardageBook.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            notes.remove(at: index)
                            PlayVoiceNoteStore.save(notes, course: course, hole: holeNumber)
                        } label: {
                            Image(systemName: "trash")
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Delete voice note")
                    }
                    .accessibilityIdentifier("play.voiceNotes.note")
                }
            }
        }
        .sheetCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("play.voiceNotes")
        .onAppear {
            notes = PlayVoiceNoteStore.load(course: course, hole: holeNumber)
            engine.onFinalTranscript = { text in receive(text) }
        }
        .onChange(of: pending != nil) { _, showing in
            if showing {
                typing = false
                withAnimation { proxy.scrollTo("play.voiceNotes.confirmation", anchor: .bottom) }
            }
        }
        }
        .scrollDismissesKeyboard(.interactively)
        .onDisappear {
            // Leaving the sheet always closes the microphone.
            engine.stopEverything()
            holding = false
        }
    }

    private func confirmation(_ interpretation: VoiceNoteInterpretation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Heard: “\(interpretation.transcript)”")
                .font(YardageBook.body)
                .foregroundStyle(YardageBook.ink)
            Text("Understood")
                .font(YardageBook.text(.subheadline, weight: .semibold))
                .foregroundStyle(YardageBook.quietInk)
            ForEach(Array(interpretation.summaryLines.enumerated()), id: \.offset) { _, line in
                Text("• \(line)")
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.ink)
            }
            Text("The note text is saved too.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)
            HStack(spacing: 10) {
                Button("Confirm and save") { confirm(interpretation) }
                    .buttonStyle(.yardage(.primary))
                    .accessibilityIdentifier("play.voiceNotes.confirm")
                Button("Discard") {
                    pending = nil
                    status = "Discarded. Nothing was saved."
                }
                .buttonStyle(.yardage(.secondary))
                .accessibilityIdentifier("play.voiceNotes.discard")
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(YardageBook.hairline).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(YardageBook.hairline).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("play.voiceNotes.confirmation")
        .id("play.voiceNotes.confirmation")
    }

    private func receive(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let context = VoiceContext(currentHole: holeNumber, par: par)
        let interpretation = VoiceNoteInterpreter.interpret(trimmed, context: context)
        if interpretation.hasStats {
            // Drop the keyboard so Confirm and save and Discard are visible under the card.
            typing = false
            pending = interpretation
            status = "Check what was understood, then confirm or discard."
        } else {
            keepNote(trimmed)
            status = "Saved as a note to \(courseName) hole \(holeNumber)."
        }
    }

    private func confirm(_ interpretation: VoiceNoteInterpretation) {
        onConfirmStats(interpretation)
        keepNote(interpretation.transcript)
        pending = nil
        status = "Saved stats and note to \(courseName) hole \(holeNumber)."
    }

    private func keepNote(_ text: String) {
        notes.append(text)
        PlayVoiceNoteStore.save(notes, course: course, hole: holeNumber)
    }

    private func begin() {
        holding = true
        status = "Listening…"
        Task { @MainActor in
            if !engine.isAuthorized { _ = await engine.requestAuthorization() }
            guard holding else { return }
            engine.startPushToTalk()
            if case let .unavailable(message) = engine.state { status = message }
        }
    }

    private func end() {
        guard holding else { return }
        holding = false
        engine.stopPushToTalk()
    }
}
