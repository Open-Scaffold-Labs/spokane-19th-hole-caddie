import XCTest
import SpokaneGolfCore
@testable import Spokane19thHoleCaddie

final class IntentBridgeTests: XCTestCase {
    private let parser = VoiceCaddieParser()

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: IntentBridge.pendingActionKey)
        UserDefaults.standard.removeObject(forKey: IntentBridge.currentHoleKey)
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: IntentBridge.pendingActionKey)
        UserDefaults.standard.removeObject(forKey: IntentBridge.currentHoleKey)
        super.tearDown()
    }

    func testPendingActionRunsOnce() {
        XCTAssertNil(IntentBridge.takePending())
        IntentBridge.enqueue(.startRound)
        XCTAssertEqual(IntentBridge.takePending(), .startRound)
        XCTAssertNil(IntentBridge.takePending(), "an action is taken exactly once")
        IntentBridge.enqueue(.askDistance)
        XCTAssertEqual(IntentBridge.takePending(), .askDistance)
    }

    func testCurrentHoleDefaultsToOneAndStaysInRange() {
        XCTAssertEqual(IntentBridge.currentHole, 1)
        UserDefaults.standard.set(7, forKey: IntentBridge.currentHoleKey)
        XCTAssertEqual(IntentBridge.currentHole, 7)
        UserDefaults.standard.set(99, forKey: IntentBridge.currentHoleKey)
        XCTAssertEqual(IntentBridge.currentHole, 18)
        UserDefaults.standard.set(-4, forKey: IntentBridge.currentHoleKey)
        XCTAssertEqual(IntentBridge.currentHole, 1)
    }

    func testOnlyConfidentCompleteCommandsAreLoggedWithoutOpeningTheApp() {
        let context = VoiceContext(currentHole: 3, par: 4)
        XCTAssertTrue(IntentBridge.isLoggable(parser.parse("driver, fairway, 265", context: context)))
        XCTAssertTrue(IntentBridge.isLoggable(parser.parse("made a five", context: context)))
        XCTAssertTrue(IntentBridge.isLoggable(parser.parse("7 iron, 150, short right", context: context)), "an assumed distance is still a confident shot")
        XCTAssertFalse(IntentBridge.isLoggable(parser.parse("the quick brown fox", context: context)))
        XCTAssertFalse(IntentBridge.isLoggable(parser.parse("out of bounds", context: context)), "out of bounds needs a tap")
        XCTAssertFalse(IntentBridge.isLoggable(parser.parse("double bogey", context: VoiceContext(currentHole: 3, par: nil))), "a missing par needs a question")
        XCTAssertFalse(IntentBridge.isLoggable(parser.parse("undo", context: context)))
        XCTAssertFalse(IntentBridge.isLoggable(parser.parse("how far", context: context)))
    }

    func testAppendToJournalWritesTheShotAndTheUtterance() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("intent-\(UUID().uuidString)/journal.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = JSONFileJournalStore(url: url)
        let outcome = parser.parse("6 iron, 165 out, short right", context: VoiceContext(currentHole: 2))
        XCTAssertTrue(IntentBridge.appendToJournal(outcome.command, utterance: "6 iron, 165 out, short right", confidence: outcome.confidence, roundID: "r1", store: store))
        let journal = try store.load()
        XCTAssertEqual(journal.activeShots(roundID: "r1").first?.shot.club, .iron6)
        XCTAssertEqual(journal.utterances().count, 1)
        XCTAssertTrue(IntentBridge.appendToJournal(.note("windy"), utterance: "note windy", confidence: 0.95, roundID: "r1", store: store))
        XCTAssertEqual(try store.load().activeEntries(roundID: "r1").count, 2)
    }

    func testCorruptJournalIsNeverOverwritten() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("intent-bad-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("not json".utf8).write(to: url)
        let wrote = IntentBridge.appendToJournal(.note("x"), utterance: "x", confidence: 1, roundID: nil, store: JSONFileJournalStore(url: url))
        XCTAssertFalse(wrote)
        XCTAssertEqual(try Data(contentsOf: url), Data("not json".utf8))
    }
}
