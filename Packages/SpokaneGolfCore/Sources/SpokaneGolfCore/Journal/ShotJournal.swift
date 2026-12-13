import Foundation

public enum JournalEventKind: Codable, Equatable, Sendable {
    case shot(ShotDraft)
    case holeResult(HoleDraft)
    case note(hole: Int, text: String)
    /// Everything the golfer said, kept so an unparsed phrase is never silently lost.
    case utterance(transcript: String, confidence: Double)
    /// Reverses an earlier entry. The original entry stays in the journal.
    case voided(targetID: String)
    /// Restores an entry that was voided.
    case restored(targetID: String)
}

public struct JournalEntry: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let timestamp: Date
    public let roundID: String?
    public let kind: JournalEventKind

    public init(id: String = UUID().uuidString, timestamp: Date, roundID: String? = nil, kind: JournalEventKind) {
        self.id = id
        self.timestamp = timestamp
        self.roundID = roundID
        self.kind = kind
    }

    /// Shots, hole results and notes are the entries undo can reverse.
    public var isUndoable: Bool {
        switch kind {
        case .shot, .holeResult, .note: return true
        case .utterance, .voided, .restored: return false
        }
    }
}

/// Append-only local journal of shots, hole results, notes and utterances. Nothing is ever deleted: undo appends a
/// reversal entry, and state is a fold over the entries that skips anything currently undone.
public struct ShotJournal: Codable, Equatable, Sendable {
    public private(set) var entries: [JournalEntry]

    public init(entries: [JournalEntry] = []) {
        self.entries = entries
    }

    // MARK: Append

    @discardableResult
    public mutating func appendShot(_ shot: ShotDraft, roundID: String? = nil, at date: Date = Date(), id: String = UUID().uuidString) -> JournalEntry {
        append(JournalEntry(id: id, timestamp: date, roundID: roundID, kind: .shot(shot)))
    }

    @discardableResult
    public mutating func appendHoleResult(_ hole: HoleDraft, roundID: String? = nil, at date: Date = Date(), id: String = UUID().uuidString) -> JournalEntry {
        append(JournalEntry(id: id, timestamp: date, roundID: roundID, kind: .holeResult(hole)))
    }

    @discardableResult
    public mutating func appendNote(hole: Int, text: String, roundID: String? = nil, at date: Date = Date(), id: String = UUID().uuidString) -> JournalEntry {
        append(JournalEntry(id: id, timestamp: date, roundID: roundID, kind: .note(hole: hole, text: String(text.prefix(140)))))
    }

    @discardableResult
    public mutating func appendUtterance(_ transcript: String, confidence: Double, roundID: String? = nil, at date: Date = Date(), id: String = UUID().uuidString) -> JournalEntry {
        append(JournalEntry(id: id, timestamp: date, roundID: roundID, kind: .utterance(transcript: transcript, confidence: confidence)))
    }

    /// Writes a parsed command into the journal. Queries, commands and unknown phrases only leave an utterance behind.
    @discardableResult
    public mutating func commit(_ command: ParsedVoiceCommand, roundID: String? = nil, at date: Date = Date()) -> JournalEntry? {
        switch command {
        case let .shot(shot): return appendShot(shot, roundID: roundID, at: date)
        case let .holeResult(hole): return appendHoleResult(hole, roundID: roundID, at: date)
        case let .note(text): return appendNote(hole: lastKnownHole(roundID: roundID), text: text, roundID: roundID, at: date)
        default: return nil
        }
    }

    private mutating func append(_ entry: JournalEntry) -> JournalEntry {
        entries.append(entry)
        return entry
    }

    // MARK: Undo and redo

    /// Appends a reversal for the most recent entry that is still active (optionally only in one round).
    /// Returns the entry that was undone, or nil when there is nothing to undo.
    @discardableResult
    public mutating func undoLast(roundID: String? = nil, at date: Date = Date()) -> JournalEntry? {
        guard let target = activeEntries(roundID: roundID).last else { return nil }
        entries.append(JournalEntry(timestamp: date, roundID: target.roundID, kind: .voided(targetID: target.id)))
        return target
    }

    /// Restores the most recently undone entry, as long as nothing new was logged after the undo.
    @discardableResult
    public mutating func redoLast(roundID: String? = nil, at date: Date = Date()) -> JournalEntry? {
        let undone = undoneIDs
        let voidIndex = entries.lastIndex { entry in
            guard case let .voided(id) = entry.kind, undone.contains(id) else { return false }
            return roundID == nil || entry.roundID == roundID
        }
        guard let voidIndex, case let .voided(targetID) = entries[voidIndex].kind,
              let target = entries.first(where: { $0.id == targetID }) else { return nil }
        // Redo is only offered while nothing new was logged after the undo.
        if entries[(voidIndex + 1)...].contains(where: { $0.isUndoable }) { return nil }
        entries.append(JournalEntry(timestamp: date, roundID: target.roundID, kind: .restored(targetID: targetID)))
        return target
    }

    // MARK: Derived state

    /// IDs whose latest reversal event is "voided".
    var undoneIDs: Set<String> {
        var undone = Set<String>()
        for entry in entries {
            switch entry.kind {
            case let .voided(id): undone.insert(id)
            case let .restored(id): undone.remove(id)
            default: break
            }
        }
        return undone
    }

    public func isUndone(_ id: String) -> Bool { undoneIDs.contains(id) }

    /// Shots, hole results and notes that are not undone, oldest first.
    public func activeEntries(roundID: String? = nil) -> [JournalEntry] {
        let undone = undoneIDs
        return entries.filter { $0.isUndoable && !undone.contains($0.id) && (roundID == nil || $0.roundID == roundID) }
    }

    public func activeShots(roundID: String? = nil) -> [(entry: JournalEntry, shot: ShotDraft)] {
        activeEntries(roundID: roundID).compactMap { entry in
            if case let .shot(shot) = entry.kind { return (entry, shot) }
            return nil
        }
    }

    public func activeShots(hole: Int, roundID: String? = nil) -> [ShotDraft] {
        activeShots(roundID: roundID).map(\.shot).filter { $0.hole == hole }
    }

    /// Latest active hole result per hole that has a stroke count. A hole result never overrides itself silently: the
    /// newest active one wins, and undoing it brings back the one before.
    public func holeScores(roundID: String? = nil) -> [Int: Int] {
        var scores: [Int: Int] = [:]
        for entry in activeEntries(roundID: roundID) {
            if case let .holeResult(draft) = entry.kind, let strokes = draft.strokes { scores[draft.hole] = strokes }
        }
        return scores
    }

    public func holeResults(roundID: String? = nil) -> [HoleDraft] {
        activeEntries(roundID: roundID).compactMap { entry in
            if case let .holeResult(draft) = entry.kind { return draft }
            return nil
        }
    }

    public func utterances() -> [(transcript: String, confidence: Double, date: Date)] {
        entries.compactMap { entry in
            if case let .utterance(transcript, confidence) = entry.kind { return (transcript, confidence, entry.timestamp) }
            return nil
        }
    }

    /// Strokes derived from shot rows on a hole: active shots plus penalty strokes. A cross-check against what was said.
    public func derivedStrokes(hole: Int, roundID: String? = nil) -> Int {
        activeShots(hole: hole, roundID: roundID).reduce(0) { $0 + 1 + $1.penaltyStrokes }
    }

    private func lastKnownHole(roundID: String?) -> Int {
        for entry in activeEntries(roundID: roundID).reversed() {
            switch entry.kind {
            case let .shot(shot): return shot.hole
            case let .holeResult(hole): return hole.hole
            case let .note(hole, _): return hole
            default: continue
            }
        }
        return 1
    }

    public var isEmpty: Bool { entries.isEmpty }

    // MARK: Coding

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> ShotJournal {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ShotJournal.self, from: data)
    }
}

/// One JSON file for the journal, written atomically.
public struct JSONFileJournalStore {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load() throws -> ShotJournal {
        guard FileManager.default.fileExists(atPath: url.path) else { return ShotJournal() }
        return try ShotJournal.decode(Data(contentsOf: url))
    }

    public func save(_ journal: ShotJournal) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try journal.encoded().write(to: url, options: .atomic)
    }

    public func clear() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
