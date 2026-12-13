import XCTest
@testable import SpokaneGolfCore

final class VoiceReplyBuilderTests: XCTestCase {
    private let distances = GreenDistances(front: 158, center: 166, back: 174, source: .gps)

    private func richReading() -> DistanceReading {
        DistanceReading(distances: distances, elevationDeltaFeet: 24, suggestedClub: .iron6)
    }

    func testCompetitionOnGivesFlatDistancesOnly() {
        let reply = VoiceCaddieReplyBuilder.distanceReply(richReading(), competitionMode: true)
        XCTAssertEqual(reply.text, "Front 158, center 166, back 174.")
        XCTAssertEqual(reply.haptic, .longTap)
    }

    func testCompetitionOnNeverMentionsElevationPlaysLikeClubOrTendency() {
        let readings = [
            richReading(),
            DistanceReading(distances: distances, elevationDeltaFeet: -40, suggestedClub: .driver),
            DistanceReading(distances: distances, elevationDeltaFeet: 90, suggestedClub: .sandWedge),
            DistanceReading(distances: distances, suggestedClub: .wood3),
        ]
        for reading in readings {
            let reply = VoiceCaddieReplyBuilder.distanceReply(reading, competitionMode: true)
            let lower = (reply.text + " " + reply.spoken).lowercased()
            for word in VoiceCaddieReplyBuilder.competitionForbiddenWords {
                XCTAssertFalse(lower.contains(word), "competition reply must not contain '\(word)': \(reply.text)")
            }
            XCTAssertFalse(lower.contains("yards"), "no unit chatter")
        }
    }

    func testCompetitionOffAddsPlaysLikeAndClub() {
        let reply = VoiceCaddieReplyBuilder.distanceReply(richReading(), competitionMode: false)
        XCTAssertTrue(reply.text.contains("plays 174 uphill"), reply.text)
        XCTAssertTrue(reply.text.contains("Smooth 6 iron."), reply.text)
        XCTAssertTrue(reply.text.contains("Front 158, center 166, back 174."))
    }

    func testCompetitionOffSkipsPlaysLikeWhenFlatEnough() {
        let reading = DistanceReading(distances: distances, elevationDeltaFeet: 1, suggestedClub: nil)
        let reply = VoiceCaddieReplyBuilder.distanceReply(reading, competitionMode: false)
        XCTAssertFalse(reply.text.contains("plays"))
        XCTAssertFalse(reply.text.contains("Smooth"))
    }

    func testClubQueryIsRefusedInCompetitionMode() {
        let reply = VoiceCaddieReplyBuilder.clubReply(club: .iron7, competitionMode: true)
        XCTAssertEqual(reply.text, "Competition mode is on. I can't suggest a club.")
        XCTAssertFalse(reply.text.contains("7"))
        XCTAssertEqual(VoiceCaddieReplyBuilder.clubReply(club: .iron7, competitionMode: false).text, "Smooth 7 iron.")
        XCTAssertTrue(VoiceCaddieReplyBuilder.clubReply(club: nil, competitionMode: false).text.contains("more logged shots"))
    }

    func testWeakGPSGivesNoNumber() {
        for competition in [true, false] {
            let reply = VoiceCaddieReplyBuilder.distanceReply(DistanceReading(distances: distances, isWeakGPS: true), competitionMode: competition)
            XCTAssertEqual(reply.text, "GPS is weak. Try again in the open.")
            XCTAssertFalse(reply.text.contains("158"))
        }
    }

    func testNoMappedGreenSaysSo() {
        let reply = VoiceCaddieReplyBuilder.distanceReply(DistanceReading(distances: nil), competitionMode: false)
        XCTAssertEqual(reply.text, VoiceCaddieReplyBuilder.noMappedGreen)
    }

    func testSpokenReplyIsCappedAtTwelveWords() {
        let reply = VoiceReply(text: "one two three four five six seven eight nine ten eleven twelve thirteen fourteen")
        XCTAssertEqual(reply.spoken.split(separator: " ").count, 12)
        let long = VoiceCaddieReplyBuilder.distanceReply(richReading(), competitionMode: false)
        XCTAssertLessThanOrEqual(long.spoken.split(separator: " ").count, 12)
        XCTAssertGreaterThan(long.text.split(separator: " ").count, long.spoken.split(separator: " ").count - 1)
    }

    func testLoggedRepliesNeverGiveAdvice() {
        let shot = ShotDraft(hole: 3, club: .iron7, yardsToPinBefore: 150, miss: .shortRight)
        let lower = VoiceCaddieReplyBuilder.loggedReply(for: .shot(shot)).text.lowercased()
        XCTAssertEqual(lower, "logged 7i · 150 out · short right.")
        XCTAssertFalse(lower.contains("smooth"))
        XCTAssertEqual(VoiceCaddieReplyBuilder.loggedReply(for: .holeResult(HoleDraft(hole: 3, strokes: 5))).text, "Hole 3: 5 logged.")
        XCTAssertEqual(VoiceCaddieReplyBuilder.loggedReply(for: .undo).text, "Undone.")
        XCTAssertEqual(VoiceCaddieReplyBuilder.loggedReply(for: .setCompetitionMode(true)).text, "Competition mode on.")
        XCTAssertEqual(VoiceCaddieReplyBuilder.loggedReply(for: .unknown(transcript: "x")).text, VoiceCaddieReplyBuilder.didNotCatch)
    }

    func testQuestionReplyUsesTheFixedTemplate() {
        XCTAssertEqual(VoiceCaddieReplyBuilder.questionReply(.distanceMeaning(165)).text, "165 to the pin, or 165 hit?")
    }
}
