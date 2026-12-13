import Foundation
import SpokaneGolfCore

/// Hand-off between Siri and Shortcuts intents and the app. Intents run in the app process, so UserDefaults and the
/// journal file are shared directly.
enum IntentBridge {
    enum PendingAction: String, Codable {
        case startRound, askDistance
    }

    static let pendingActionKey = "spokane.pendingIntentAction"
    static let currentHoleKey = "spokane.currentHole"
    /// Same key `GolferSession` stores the live round under.
    static let liveRoundKey = "spokane.liveRound.v1"

    /// Remembers an action for the app to run when it comes forward.
    static func enqueue(_ action: PendingAction) {
        UserDefaults.standard.set(action.rawValue, forKey: pendingActionKey)
    }

    /// Returns the waiting action, if any, and clears it so it runs once.
    static func takePending() -> PendingAction? {
        let defaults = UserDefaults.standard
        guard let raw = defaults.string(forKey: pendingActionKey) else { return nil }
        defaults.removeObject(forKey: pendingActionKey)
        return PendingAction(rawValue: raw)
    }

    /// Hole the app last showed, 1 to 18. The app writes `currentHoleKey`.
    static var currentHole: Int {
        let stored = UserDefaults.standard.integer(forKey: currentHoleKey)
        return min(max(stored == 0 ? 1 : stored, 1), 18)
    }

    /// ID of the round in progress, so entries logged through Siri land in the same round as the app's own.
    static var currentRoundID: String? {
        guard let data = UserDefaults.standard.data(forKey: liveRoundKey) else { return nil }
        return (try? JSONDecoder().decode(LiveRound.self, from: data))?.id
    }

    static var journalURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Spokane", isDirectory: true).appendingPathComponent("journal.json")
    }

    static var journalStore: JSONFileJournalStore {
        JSONFileJournalStore(url: journalURL)
    }

    /// True only for a confident shot, hole result or note that needs no follow-up question or tap.
    static func isLoggable(_ outcome: ParseOutcome) -> Bool {
        guard !outcome.isLowConfidence, outcome.needsQuestion == nil else { return false }
        switch outcome.command {
        case let .shot(shot): return !shot.requiresTapToCommit
        case .holeResult, .note: return true
        default: return false
        }
    }

    /// Loads the journal, commits the command and the utterance, and saves. Returns false if nothing was written.
    @discardableResult
    static func appendToJournal(
        _ command: ParsedVoiceCommand, utterance: String, confidence: Double, roundID: String? = currentRoundID,
        store: JSONFileJournalStore = journalStore
    ) -> Bool {
        do {
            var journal = try store.load()
            journal.commit(command, roundID: roundID)
            journal.appendUtterance(utterance, confidence: confidence, roundID: roundID)
            try store.save(journal)
            return true
        } catch {
            return false
        }
    }
}
