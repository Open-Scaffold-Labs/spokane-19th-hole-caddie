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
struct PlayVoiceNotesView: View {
    let course: SpokaneCourse
    let courseName: String
    let holeNumber: Int

    @State private var engine = SpokaneVoiceEngine()
    @State private var notes: [String] = []
    @State private var holding = false
    @State private var status = "Hold the button and speak your note."

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(text: "Voice Notes · Hole \(holeNumber)")
            Text("Transcribed on this iPhone. Audio is not saved and never leaves the phone.")
                .font(YardageBook.caption)
                .foregroundStyle(YardageBook.quietInk)

            HStack(spacing: 12) {
                Label(holding ? "Listening… release to save" : "Hold to record", systemImage: holding ? "waveform" : "mic.fill")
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
            }

            if holding, !engine.partialTranscript.isEmpty {
                Text(engine.partialTranscript)
                    .font(YardageBook.body)
                    .foregroundStyle(YardageBook.ink)
                    .accessibilityIdentifier("play.voiceNotes.partial")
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
            engine.onFinalTranscript = { text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                notes.append(trimmed)
                PlayVoiceNoteStore.save(notes, course: course, hole: holeNumber)
                status = "Saved to \(courseName) hole \(holeNumber)."
            }
        }
        .onDisappear {
            // Leaving the sheet always closes the microphone.
            engine.stopEverything()
            holding = false
        }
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
        status = "Hold the button and speak your note."
    }
}
