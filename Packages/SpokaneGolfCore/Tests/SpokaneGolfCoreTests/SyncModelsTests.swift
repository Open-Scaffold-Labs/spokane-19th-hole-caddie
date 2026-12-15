import XCTest
@testable import SpokaneGolfCore

/// Decodes the JSON fixtures in server/tests/fixtures, the same files the server tests compare their output against, and
/// checks each value encodes back to identical JSON. If the server's wire format changes, one side of this contract fails.
final class SyncModelsTests: XCTestCase {
    private func fixtureData(_ name: String) throws -> Data {
        // Packages/SpokaneGolfCore/Tests/SpokaneGolfCoreTests/<this file> -> repository root
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        url.appendPathComponent("server/tests/fixtures/\(name)")
        return try XCTUnwrap(FileManager.default.contents(atPath: url.path), "missing fixture \(url.path)")
    }

    /// Decode, re-encode, and require the same JSON value back.
    private func roundTrip<T: Codable & Equatable>(_ type: T.Type, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let original = try fixtureData(name)
        let value = try SpokaneSync.decoder().decode(T.self, from: original)
        let again = try SpokaneSync.encoder().encode(value)
        let a = try JSONSerialization.jsonObject(with: original) as? NSDictionary
        let b = try JSONSerialization.jsonObject(with: again) as? NSDictionary
        XCTAssertEqual(a, b, "\(name) did not survive decode then encode", file: file, line: line)
        return value
    }

    func testOutingViewFixtureDecodesAndRoundTrips() throws {
        let envelope = try roundTrip(SpokaneSyncEnvelope<SyncOutingView>.self, "outing-view.json")
        XCTAssertEqual(envelope.schemaVersion, SpokaneSync.schemaVersion)
        XCTAssertEqual(envelope.outingCode, "K7M2PQ")
        let view = envelope.data
        XCTAssertEqual(view.outing.courseSlug, .downriver)
        XCTAssertEqual(view.outing.status, .open)
        XCTAssertEqual(view.outing.scoringBasis, .grossStrokeIndexPending)
        XCTAssertEqual(view.outing.scoringBasisLabel, ScoringBasis.grossStrokeIndexPending.label)
        XCTAssertNil(view.outing.finalizedAt)
        XCTAssertEqual(view.outing.gamesLocked, true, "the fixture outing has scores, so its games are locked")
        XCTAssertEqual(view.outing.gamesLockedAt, ISO8601DateFormatter().date(from: "2026-12-13T18:11:00Z"))
        XCTAssertTrue(view.scoreEvents?.isEmpty == true, "the fixture's record is empty but present")
        XCTAssertNotNil(view.gamesVersion)
        XCTAssertEqual(view.players.map(\.name), ["Ana", "Ben", "Cal", "Dee"])
        XCTAssertEqual(view.games.map(\.gameKind), [.skins, .nassau, .wolf, .matchPlay])
        XCTAssertEqual(view.leaderboard.first?.rank, 1)
    }

    func testScoreEventsCarryTheRecordAndAClearCarriesNoStrokes() throws {
        let json = Data(#"""
        {"golferId":"g1","hole":3,"kind":"cleared","actorGolferId":"g2","createdAt":"2026-12-13T19:00:00Z"}
        """#.utf8)
        let event = try SpokaneSync.decoder().decode(SyncScoreEvent.self, from: json)
        XCTAssertEqual(event.kind, .cleared)
        XCTAssertNil(event.strokes, "a clear is a tombstone: it has no score of its own")
        XCTAssertEqual(event.actorGolferId, "g2", "the actor can be the creator clearing another player's score")
        // A cleared event re-encodes without a strokes key, exactly as the server sent it.
        let again = try JSONSerialization.jsonObject(with: SpokaneSync.encoder().encode(event)) as? NSDictionary
        XCTAssertEqual(again, try JSONSerialization.jsonObject(with: json) as? NSDictionary)
        let entered = try SpokaneSync.decoder().decode(
            SyncScoreEvent.self,
            from: Data(#"{"golferId":"g1","hole":3,"kind":"restored","strokes":5,"actorGolferId":"g1","createdAt":"2026-12-13T19:05:00Z"}"#.utf8),
        )
        let expectedDate = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-13T19:05:00Z"))
        XCTAssertEqual(entered, SyncScoreEvent(golferId: "g1", hole: 3, kind: .restored, strokes: 5, actorGolferId: "g1",
                                               createdAt: expectedDate))
    }

    func testSettlementFixtureIsWholeCentsThatSumToZero() throws {
        let view = try roundTrip(SpokaneSyncEnvelope<SyncOutingView>.self, "outing-view.json").data
        XCTAssertEqual(view.settlement.netCents.map(\.netCents).reduce(0, +), 0)
        for game in view.settlement.games {
            XCTAssertEqual(game.netCents.map(\.netCents).reduce(0, +), 0, "\(game.gameKind) must settle to zero")
        }
        let byKind = Dictionary(uniqueKeysWithValues: view.settlement.games.map { ($0.gameKind, $0) })
        XCTAssertEqual(byKind[.wolf]?.status, .needsSetup)
        XCTAssertNotNil(byKind[.wolf]?.message)
        XCTAssertEqual(view.settlement.scoringBasisLabel, "Gross (stroke index pending)")
    }

    func testSettleTheTabTransfersMatchTheOnPhoneNetting() throws {
        let view = try roundTrip(SpokaneSyncEnvelope<SyncOutingView>.self, "outing-view.json").data
        var net: [String: Cents] = [:]
        for line in view.settlement.netCents { net[line.golferId] = line.netCents }
        let local = SettleTheTab.transfers(for: net)
        XCTAssertEqual(local.map { SyncTransfer(from: $0.from, to: $0.to, cents: $0.cents) }, view.settlement.transfers)
    }

    func testAuthSessionMeAndSignOutFixtures() throws {
        let session = try roundTrip(SpokaneSyncEnvelope<SyncAuthSession>.self, "auth-session.json").data
        XCTAssertEqual(session.token.count, 43)
        XCTAssertEqual(session.expiresAt, ISO8601DateFormatter().date(from: "2027-01-12T18:00:00Z"))
        let me = try roundTrip(SpokaneSyncEnvelope<SyncMe>.self, "me.json").data
        XCTAssertEqual(me.coursePassID, "SPK-1234")
    }

    func testProfileFixtureUsesTheCoreTypesAndAppliesToAGolferProfile() throws {
        let shared = try roundTrip(SpokaneSyncEnvelope<SyncProfile>.self, "profile.json").data
        XCTAssertEqual(shared.homeCourse, .indianCanyon)
        XCTAssertEqual(shared.handicapRange, .sixToTen)
        XCTAssertEqual(shared.bag.map(\.club), [.driver, .iron7, .putter])
        XCTAssertNil(shared.bag.last?.carryYards)

        var profile = GolferProfile.defaultProfile(name: "Phone")
        profile.voice.heySpokaneEnabled = true
        profile.apply(shared)
        XCTAssertEqual(profile.name, "Dale")
        XCTAssertEqual(profile.coursePassID, "SPK-1234")
        XCTAssertEqual(profile.homeCourse, .indianCanyon)
        XCTAssertEqual(profile.handicapRange, .sixToTen)
        XCTAssertEqual(profile.bag.map(\.club), [.driver, .iron7, .putter])
        XCTAssertTrue(profile.voice.heySpokaneEnabled, "device-only settings are never overwritten")
        XCTAssertTrue(profile.onboarding.isComplete)
        XCTAssertEqual(SyncProfile(profile).bag, shared.bag)
    }

    func testApplyKeepsDeviceValuesTheServerDoesNotHave() {
        var profile = GolferProfile(name: "Dale", handicapRange: .twentyOnePlus)
        let before = profile.bag
        profile.apply(SyncProfile(name: "  ", handicapRange: nil, homeCourse: nil, bag: []))
        XCTAssertEqual(profile.name, "Dale")
        XCTAssertEqual(profile.handicapRange, .twentyOnePlus)
        XCTAssertEqual(profile.bag, before)
        XCTAssertNil(profile.homeCourse)
    }

    func testCoursesFixtureOnlyDecodesTheFourSpokaneCourses() throws {
        let list = try roundTrip(SpokaneSyncEnvelope<SyncCourseList>.self, "courses.json").data
        XCTAssertEqual(list.courses.first?.slug, .downriver)
        let bad = Data(#"{"courses":[{"slug":"manito","name":"x","displayName":"x","par":70,"yards":6000,"address":"x","proShopPhone":"x","cityPageUrl":"x"}]}"#.utf8)
        XCTAssertThrowsError(try SpokaneSync.decoder().decode(SyncCourseList.self, from: bad), "a fifth course must not decode")
    }

    func testErrorFixtureCarriesAPlainMessage() throws {
        let error = try roundTrip(SpokaneSyncErrorEnvelope.self, "error.json")
        XCTAssertEqual(error.error.code, "not_found")
        XCTAssertFalse(error.error.message.isEmpty)
    }

    func testRequestsEncodeTheFieldsTheServerAccepts() throws {
        func json<T: Encodable>(_ value: T) throws -> NSDictionary {
            try XCTUnwrap(JSONSerialization.jsonObject(with: SpokaneSync.encoder().encode(value)) as? NSDictionary)
        }
        XCTAssertEqual(try json(SyncRegisterRequest(email: "a@example.org", password: "long enough password", name: "Dale")),
                       ["email": "a@example.org", "password": "long enough password", "name": "Dale"])
        XCTAssertEqual(try json(SyncCreateOutingRequest(courseSlug: .creekAtQualchan)), ["courseSlug": "creek-at-qualchan"])
        XCTAssertEqual(try json(SyncScoreRequest(hole: 7, strokes: 5)), ["hole": 7, "strokes": 5])
        XCTAssertEqual(try json(SyncScoreRequest(hole: 7, strokes: 5, golferId: "g1")), ["hole": 7, "strokes": 5, "golferId": "g1"])
        XCTAssertEqual(try json(SyncScoreClearRequest(hole: 7)), ["hole": 7])
        XCTAssertEqual(try json(SyncScoreClearRequest(hole: 7, golferId: "g1")), ["hole": 7, "golferId": "g1"])
        XCTAssertEqual(try json(SyncGamesRequest(games: [SyncGameInput(gameKind: .matchPlay, stakeCents: 500), SyncGameInput(gameKind: .skins, stakeCents: 200, skinsCarryover: false)], baseVersion: "v0")),
                       ["games": [["gameKind": "matchPlay", "stakeCents": 500], ["gameKind": "skins", "stakeCents": 200, "skinsCarryover": false]], "baseVersion": "v0"])
        XCTAssertEqual(try json(SyncGamesRequest(games: [SyncGameInput(gameKind: .matchPlay, stakeCents: 500)], baseVersion: "v1")),
                       ["games": [["gameKind": "matchPlay", "stakeCents": 500]], "baseVersion": "v1"])
    }

    func testFinalizeRequestAndVoidedStatus() throws {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: SpokaneSync.encoder().encode(SyncFinalizeRequest(voidGames: [.wolf, .matchPlay]))) as? NSDictionary)
        XCTAssertEqual(json, ["voidGames": ["wolf", "matchPlay"]])
        XCTAssertEqual(try SpokaneSync.decoder().decode(SyncGameStatus.self, from: Data(#""voided""#.utf8)), .voided)
        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: SpokaneSync.encoder().encode(SyncFinalizeRequest())) as? NSDictionary)
        XCTAssertEqual(plain.count, 0)
    }

    func testSessionAndMeCarryTheTenant() throws {
        XCTAssertEqual(try roundTrip(SpokaneSyncEnvelope<SyncAuthSession>.self, "auth-session.json").data.tenantId, "829bfee1-c64a-53c9-89b4-8a7d8513adef")
        XCTAssertEqual(try roundTrip(SpokaneSyncEnvelope<SyncMe>.self, "me.json").data.tenantId, "829bfee1-c64a-53c9-89b4-8a7d8513adef")
    }

    func testEveryGameKindRawValueIsAKindTheDatabaseAccepts() {
        XCTAssertEqual(GameKind.allCases.map(\.rawValue), ["nassau", "skins", "matchPlay", "stableford", "bestBall", "wolf"])
    }

    func testStakeAndStrokeLimitsMatchTheServer() {
        XCTAssertEqual(StakeRules.maxCents, 100_000)
        XCTAssertEqual(SpokaneSync.strokeRange, 1...20)
        XCTAssertEqual(SpokaneSync.holeRange, 1...18)
        XCTAssertEqual(SpokaneCourse.allCases.map(\.rawValue), ["downriver", "esmeralda", "indian-canyon", "creek-at-qualchan"])
        XCTAssertEqual(OutingCode.alphabet.count, 31)
        XCTAssertEqual(OutingCode.length, 6)
    }
}
