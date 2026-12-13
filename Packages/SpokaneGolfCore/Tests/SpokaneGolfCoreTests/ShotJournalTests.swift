import XCTest
@testable import SpokaneGolfCore

final class ShotJournalTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    func testAppendKeepsEveryEntryInOrder() {
        var journal = ShotJournal()
        journal.appendShot(ShotDraft(hole: 1, club: .driver, shotLengthYards: 250), at: at(0))
        journal.appendUtterance("driver fairway 250", confidence: 0.9, at: at(1))
        journal.appendHoleResult(HoleDraft(hole: 1, strokes: 4), at: at(2))
        XCTAssertEqual(journal.entries.count, 3)
        XCTAssertEqual(journal.activeEntries().count, 2, "utterances are not undoable data")
        XCTAssertEqual(journal.utterances().first?.transcript, "driver fairway 250")
    }

    func testUndoAppendsReversalAndKeepsTheOriginal() throws {
        var journal = ShotJournal()
        let shot = journal.appendShot(ShotDraft(hole: 1, club: .driver), at: at(0))
        let undone = journal.undoLast(at: at(1))
        XCTAssertEqual(undone?.id, shot.id)
        XCTAssertEqual(journal.entries.count, 2, "undo appends; nothing is deleted")
        XCTAssertTrue(journal.activeShots().isEmpty)
        XCTAssertTrue(journal.isUndone(shot.id))
        guard case let .voided(target) = try XCTUnwrap(journal.entries.last).kind else { return XCTFail("expected a void entry") }
        XCTAssertEqual(target, shot.id)
    }

    func testUndoWalksBackwardThroughTheHole() {
        var journal = ShotJournal()
        journal.appendShot(ShotDraft(hole: 2, club: .driver), at: at(0))
        journal.appendShot(ShotDraft(hole: 2, club: .iron7), at: at(1))
        journal.appendShot(ShotDraft(hole: 2, club: .putter), at: at(2))
        XCTAssertEqual(journal.undoLast(at: at(3))?.id.isEmpty, false)
        XCTAssertEqual(journal.activeShots().map(\.shot.club), [.driver, .iron7])
        journal.undoLast(at: at(4))
        XCTAssertEqual(journal.activeShots().map(\.shot.club), [.driver])
        journal.undoLast(at: at(5))
        XCTAssertNil(journal.undoLast(at: at(6)), "nothing left to undo")
        XCTAssertEqual(journal.entries.count, 3 + 3)
    }

    func testRedoRestoresLastUndone() {
        var journal = ShotJournal()
        journal.appendShot(ShotDraft(hole: 1, club: .driver), at: at(0))
        journal.appendShot(ShotDraft(hole: 1, club: .iron7), at: at(1))
        journal.undoLast(at: at(2))
        XCTAssertEqual(journal.activeShots().count, 1)
        let restored = journal.redoLast(at: at(3))
        XCTAssertNotNil(restored)
        XCTAssertEqual(journal.activeShots().map(\.shot.club), [.driver, .iron7])
        XCTAssertNil(journal.redoLast(at: at(4)), "nothing left to redo")
    }

    func testRedoIsOnlyOfferedUntilSomethingNewIsLogged() {
        var journal = ShotJournal()
        journal.appendShot(ShotDraft(hole: 1, club: .driver), at: at(0))
        journal.undoLast(at: at(1))
        journal.appendShot(ShotDraft(hole: 1, club: .iron5), at: at(2))
        XCTAssertNil(journal.redoLast(at: at(3)))
        XCTAssertEqual(journal.activeShots().map(\.shot.club), [.iron5])
    }

    func testUndoneHoleResultBringsBackThePreviousScore() {
        var journal = ShotJournal()
        journal.appendHoleResult(HoleDraft(hole: 4, strokes: 5), at: at(0))
        journal.appendHoleResult(HoleDraft(hole: 4, strokes: 6), at: at(1))
        XCTAssertEqual(journal.holeScores()[4], 6)
        journal.undoLast(at: at(2))
        XCTAssertEqual(journal.holeScores()[4], 5)
        journal.undoLast(at: at(3))
        XCTAssertNil(journal.holeScores()[4])
    }

    func testDerivedStateExcludesUndoneEntriesAndCountsPenalties() {
        var journal = ShotJournal()
        journal.appendShot(ShotDraft(hole: 3, club: .driver), at: at(0))
        journal.appendShot(ShotDraft(hole: 3, club: .iron8, resultLie: .hazard, penaltyStrokes: 1), at: at(1))
        journal.appendShot(ShotDraft(hole: 4, club: .driver), at: at(2))
        XCTAssertEqual(journal.derivedStrokes(hole: 3), 3)
        journal.undoLast(at: at(3))
        journal.undoLast(at: at(4))
        XCTAssertEqual(journal.derivedStrokes(hole: 3), 1)
        XCTAssertEqual(journal.activeShots(hole: 4).count, 0)
    }

    func testCommitRoutesCommandsAndIgnoresQueries() {
        var journal = ShotJournal()
        XCTAssertNotNil(journal.commit(.shot(ShotDraft(hole: 1, club: .driver)), at: at(0)))
        XCTAssertNotNil(journal.commit(.holeResult(HoleDraft(hole: 1, strokes: 4)), at: at(1)))
        XCTAssertNotNil(journal.commit(.note("windy"), at: at(2)))
        XCTAssertNil(journal.commit(.query(.distanceToPin), at: at(3)))
        XCTAssertNil(journal.commit(.undo, at: at(4)))
        XCTAssertEqual(journal.entries.count, 3)
    }

    func testRoundsAreIsolated() {
        var journal = ShotJournal()
        journal.appendShot(ShotDraft(hole: 1, club: .driver), roundID: "a", at: at(0))
        journal.appendShot(ShotDraft(hole: 1, club: .iron5), roundID: "b", at: at(1))
        XCTAssertEqual(journal.activeShots(roundID: "a").count, 1)
        journal.undoLast(roundID: "a", at: at(2))
        XCTAssertEqual(journal.activeShots(roundID: "a").count, 0)
        XCTAssertEqual(journal.activeShots(roundID: "b").count, 1)
    }

    func testCodableRoundTripKeepsUndoState() throws {
        var journal = ShotJournal()
        journal.appendShot(ShotDraft(hole: 1, club: .driver, shotLengthYards: 250, resultLie: .fairway), at: at(0))
        journal.appendUtterance("driver fairway", confidence: 0.91, at: at(1))
        journal.appendHoleResult(HoleDraft(hole: 1, strokes: 4, putts: 2, greenInRegulation: .inferredYes), at: at(2))
        journal.undoLast(at: at(3))
        let decoded = try ShotJournal.decode(journal.encoded())
        XCTAssertEqual(decoded, journal)
        XCTAssertEqual(decoded.holeScores(), [:])
        XCTAssertEqual(decoded.activeShots().count, 1)
    }

    func testFileStoreSurvivesRestart() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("journal-\(UUID().uuidString)/journal.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = JSONFileJournalStore(url: url)
        XCTAssertTrue(try store.load().isEmpty)
        var journal = ShotJournal()
        journal.appendShot(ShotDraft(hole: 2, club: .iron6, yardsToPinBefore: 165, miss: .shortRight), at: at(0))
        try store.save(journal)
        let reloaded = try JSONFileJournalStore(url: url).load()
        XCTAssertEqual(reloaded, journal)
        try store.clear()
        XCTAssertTrue(try store.load().isEmpty)
    }

    func testNoteIsCappedAtOneHundredFortyCharacters() throws {
        var journal = ShotJournal()
        journal.appendNote(hole: 1, text: String(repeating: "a", count: 300), at: at(0))
        guard case let .note(_, text) = try XCTUnwrap(journal.entries.first).kind else { return XCTFail() }
        XCTAssertEqual(text.count, 140)
    }
}
