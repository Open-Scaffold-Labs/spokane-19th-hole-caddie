import XCTest
@testable import SpokaneGolfCore

final class ProfileStoreTests: XCTestCase {
    private func sampleProfile() -> GolferProfile {
        var profile = GolferProfile(name: "Dale Raaen", coursePassID: "SP-2026-001", handicapRange: .elevenToFifteen, homeCourse: .creekAtQualchan, typicalMiss: .short)
        profile.rebuildBag(driverYards: 241)
        profile.toggleGame(.wolf)
        profile.onboarding.advance()
        profile.onboarding.triedVoiceCaddie = true
        profile.voice.speakOnPhoneSpeaker = true
        return profile
    }

    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "spokane-test-\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    func testUserDefaultsStoreRoundTripAndRestart() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsProfileStore(defaults: defaults)
        XCTAssertNil(try store.load())
        let profile = sampleProfile()
        try store.save(profile)
        // A second store over the same defaults is a "restart".
        let reloaded = try UserDefaultsProfileStore(defaults: UserDefaults(suiteName: suite)!).load()
        XCTAssertEqual(reloaded, profile)
        try store.clear()
        XCTAssertNil(try store.load())
    }

    func testJSONFileStoreRoundTripAndRestart() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("profile-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("nested/profile.json")
        let store = JSONFileProfileStore(url: url)
        XCTAssertNil(try store.load())
        let profile = sampleProfile()
        try store.save(profile)
        XCTAssertEqual(try JSONFileProfileStore(url: url).load(), profile)
        var changed = profile
        changed.name = "Changed"
        try store.save(changed)
        XCTAssertEqual(try store.load()?.name, "Changed")
        try store.clear()
        XCTAssertNil(try store.load())
        try store.clear()
    }

    func testCorruptDataIsReportedNotSilentlyReplaced() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("not json".utf8), forKey: UserDefaultsProfileStore.defaultKey)
        XCTAssertThrowsError(try UserDefaultsProfileStore(defaults: defaults).load()) { error in
            XCTAssertEqual(error as? ProfileStoreError, .unreadable)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bad-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("{".utf8).write(to: url)
        XCTAssertThrowsError(try JSONFileProfileStore(url: url).load())
    }

    func testBothStoresConformToTheProtocol() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("proto-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let stores: [any ProfileStore] = [UserDefaultsProfileStore(defaults: defaults), JSONFileProfileStore(url: url)]
        for store in stores {
            try store.save(sampleProfile())
            XCTAssertEqual(try store.load()?.homeCourse, .creekAtQualchan)
        }
    }

    func testProfileJSONHoldsNoNetworkOrPaymentFields() throws {
        let json = String(decoding: try JSONEncoder().encode(sampleProfile()), as: UTF8.self).lowercased()
        for key in ["token", "password", "card", "email", "url"] { XCTAssertFalse(json.contains("\"\(key)"), key) }
    }
}
