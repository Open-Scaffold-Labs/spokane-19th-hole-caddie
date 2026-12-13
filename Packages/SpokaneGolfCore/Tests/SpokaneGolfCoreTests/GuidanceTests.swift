import XCTest
@testable import SpokaneGolfCore

final class GuidanceTests: XCTestCase {
    func testFirstVisitGuideCombinesTerrainArriveEarlyAndCaution() {
        let guide = FirstVisitGuide(course: .indianCanyon)
        XCTAssertEqual(guide.lines.count, 3)
        XCTAssertTrue(guide.lines[0].contains("hilly"))
        XCTAssertTrue(guide.lines[1].contains("starter"))
        XCTAssertEqual(guide.lines[2], "Check each hole card. Illustration · not a GPS map.")
    }

    func testFirstVisitDependsOnLoggedRounds() {
        let summary = RoundSummary(id: "1", course: .downriver, date: Date(), endedAt: Date(), holesPlayed: 9, totalStrokes: 50, toPar: 5, playerCount: 1)
        XCTAssertFalse(FirstVisitGuide.isFirstVisit(course: .downriver, history: [summary]))
        XCTAssertTrue(FirstVisitGuide.isFirstVisit(course: .esmeralda, history: [summary]))
        XCTAssertTrue(FirstVisitGuide.isFirstVisit(course: .downriver, history: []))
    }

    func testNextHoleNeverCrashesForAnyHoleOfAnyCourse() {
        for course in SpokaneCourse.allCases {
            for after in -1...19 {
                let guidance = NextHoleGuidance(course: course, afterHole: after)
                XCTAssertFalse(guidance.title.isEmpty)
                XCTAssertFalse(guidance.lines.isEmpty)
            }
        }
    }

    func testRoundCompleteAfterHole18() {
        let guidance = NextHoleGuidance(course: .downriver, afterHole: 18)
        XCTAssertEqual(guidance.state, .roundComplete)
        XCTAssertEqual(guidance.title, "Round complete")
        XCTAssertNil(guidance.nextHole)
    }

    func testMappedHoleUsesOnlyExistingData() {
        let guidance = NextHoleGuidance(course: .downriver, afterHole: 0)
        XCTAssertEqual(guidance.state, .details)
        XCTAssertEqual(guidance.nextHole, 1)
        XCTAssertEqual(guidance.lines[0], "Par 5")
        XCTAssertTrue(guidance.lines[1].contains("436 yards"))
        XCTAssertTrue(guidance.lines.contains("Green is about 39 ft below the tee"))
        XCTAssertTrue(guidance.lines.contains("Plays toward the south"))
        XCTAssertFalse(guidance.lines.contains { $0.contains("not available yet") })
    }

    func testEveryDownriverHoleHasDetailsAndUnmappedEsmeraldaHolesSayNoDetails() {
        for hole in 0...17 { XCTAssertEqual(NextHoleGuidance(course: .downriver, afterHole: hole).state, .details) }
        let unmapped = NextHoleGuidance(course: .esmeralda, afterHole: 0)
        XCTAssertEqual(unmapped.state, .noDetails)
        XCTAssertEqual(unmapped.lines, ["No hole details yet for this course"])
        let noDetailHoles = (0...17).filter { NextHoleGuidance(course: .esmeralda, afterHole: $0).state == .noDetails }
        XCTAssertEqual(noDetailHoles.count, 15)
        let hole3 = NextHoleGuidance(course: .esmeralda, afterHole: 2)
        XCTAssertEqual(hole3.state, .details)
        XCTAssertTrue(hole3.lines[0].contains("not yet confirmed by the City"))
    }

    func testCompassWords() {
        XCTAssertEqual(NextHoleGuidance.compassWord(forBearing: 0), "north")
        XCTAssertEqual(NextHoleGuidance.compassWord(forBearing: 359), "north")
        XCTAssertEqual(NextHoleGuidance.compassWord(forBearing: 45), "north-east")
        XCTAssertEqual(NextHoleGuidance.compassWord(forBearing: 180), "south")
        XCTAssertEqual(NextHoleGuidance.compassWord(forBearing: 270), "west")
        XCTAssertEqual(NextHoleGuidance.compassWord(forBearing: -90), "west")
    }

    func testOutOfRangeHoleIsHandled() {
        XCTAssertEqual(NextHoleGuidance(course: .downriver, afterHole: 19).state, .outOfRange)
        XCTAssertEqual(NextHoleGuidance(course: .downriver, afterHole: -1).state, .outOfRange)
    }
}

final class PaceTrackerTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }
    // 255 minutes for 18 holes = 14.1667 minutes a hole.

    func testBeforeStartAndHoleOneAreNotStarted() {
        let t = PaceTracker(roundStart: start)
        XCTAssertEqual(t.status(currentHole: 1, holesCompleted: 0, now: at(-5)).kind, .notStarted)
        XCTAssertEqual(t.status(currentHole: 1, holesCompleted: 0, now: at(0)).kind, .notStarted)
        XCTAssertEqual(t.status(currentHole: 1, holesCompleted: 0, now: at(10)).kind, .notStarted)
        XCTAssertTrue(t.status(currentHole: 1, holesCompleted: 0, now: at(10)).sentence.contains("once you finish hole 1"))
    }

    func testOnPaceBoundaries() {
        let t = PaceTracker(roundStart: start)
        // 3 holes done: slot is 42.5 ... 56.67 minutes. On pace from 37.5 to 61.67.
        XCTAssertEqual(t.status(currentHole: 4, holesCompleted: 3, now: at(50)).kind, .onPace)
        XCTAssertEqual(t.status(currentHole: 4, holesCompleted: 3, now: at(38)).kind, .onPace)
        XCTAssertEqual(t.status(currentHole: 4, holesCompleted: 3, now: at(61)).kind, .onPace)
        XCTAssertEqual(t.status(currentHole: 4, holesCompleted: 3, now: at(37)).kind, .ahead(minutes: 6))
        XCTAssertEqual(t.status(currentHole: 4, holesCompleted: 3, now: at(62)).kind, .behind(minutes: 5))
    }

    func testBehindAndAheadAmounts() {
        let t = PaceTracker(roundStart: start)
        let behind = t.status(currentHole: 4, holesCompleted: 3, now: at(76.67))
        XCTAssertEqual(behind.kind, .behind(minutes: 20))
        XCTAssertEqual(behind.expectedHole, 6)
        XCTAssertTrue(behind.sentence.contains("20 minutes behind"))
        let ahead = t.status(currentHole: 7, holesCompleted: 6, now: at(60))
        XCTAssertEqual(ahead.kind, .ahead(minutes: 25))
        XCTAssertTrue(ahead.sentence.contains("25 minutes ahead"))
    }

    func testDelayNoticeShiftsTheTarget() {
        let delayed = PaceTracker(roundStart: start, notice: PaceNotice(delayMinutes: 20))
        XCTAssertEqual(delayed.targetMinutes, 275)
        // Without the notice 76.67 minutes after 3 holes is 20 behind; with 20 minutes of delay it is on pace.
        let status = delayed.status(currentHole: 4, holesCompleted: 3, now: at(76.67))
        XCTAssertEqual(status.kind, .onPace)
        XCTAssertTrue(status.sentence.contains("20 minutes for the delay you noted"))
    }

    func testPaceNoticeRange() {
        XCTAssertNotNil(PaceNotice(delayMinutes: 0))
        XCTAssertNotNil(PaceNotice(delayMinutes: 180))
        XCTAssertNil(PaceNotice(delayMinutes: 181))
        XCTAssertNil(PaceNotice(delayMinutes: -1))
    }

    func testNineHolesUseHalfTheTarget() {
        let t = PaceTracker(roundStart: start, holesInRound: 9)
        XCTAssertEqual(t.baseTargetMinutes, 127)
        XCTAssertEqual(t.minutesPerHole, 127.0 / 9, accuracy: 0.001)
        XCTAssertEqual(t.status(currentHole: 5, holesCompleted: 4, now: at(61)).kind, .onPace)
        XCTAssertEqual(t.status(currentHole: 5, holesCompleted: 4, now: at(100)).kind, .behind(minutes: 29))  // slot ends at 5 x 14.11 = 70.6 min
    }

    func testFinishedRoundComparesWithTheTarget() {
        let t = PaceTracker(roundStart: start)
        XCTAssertEqual(t.status(currentHole: 18, holesCompleted: 18, now: at(300)).kind, .behind(minutes: 45))
        XCTAssertEqual(t.status(currentHole: 18, holesCompleted: 18, now: at(250)).kind, .onPace)
    }

    func testWordingNeverBlamesStaff() {
        let t = PaceTracker(roundStart: start)
        for minutes in [10.0, 40, 90, 200] {
            let sentence = t.status(currentHole: 4, holesCompleted: 3, now: at(minutes)).sentence.lowercased()
            for word in ["staff", "starter", "marshal", "fault", "guarantee", "promise"] { XCTAssertFalse(sentence.contains(word), sentence) }
        }
    }
}
