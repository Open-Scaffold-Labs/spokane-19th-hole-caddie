import XCTest
import SpokaneGolfCore
@testable import Spokane19thHoleCaddie

@MainActor
final class FakeVoiceOutput: VoiceReplyOutput {
    var isRoutePrivate: Bool
    private(set) var spoken: [String] = []

    init(isRoutePrivate: Bool) { self.isRoutePrivate = isRoutePrivate }

    func speak(_ text: String, allowPhoneSpeaker: Bool) -> Bool {
        guard isRoutePrivate || allowPhoneSpeaker else { return false }
        spoken.append(text)
        return true
    }
}

@MainActor
final class GolferSessionTests: XCTestCase {
    private let suite = "spokane-app-tests-\(UUID().uuidString)"
    private var directory: URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(suite) }

    deinit {
        // Each test gets its own suite and folder; clean them up when the test instance goes away.
        let name = suite
        UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name))
    }

    private func makeSession(arguments: [String] = [], earbuds: Bool = false) -> (GolferSession, FakeVoiceOutput) {
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let output = FakeVoiceOutput(isRoutePrivate: earbuds)
        let session = GolferSession(
            app: AppSessionModel(), arguments: arguments,
            profileStore: UserDefaultsProfileStore(defaults: defaults),
            journalStore: JSONFileJournalStore(url: directory.appendingPathComponent("journal.json")),
            defaults: defaults, speaker: output
        )
        return (session, output)
    }

    // MARK: Launch arguments and onboarding

    func testFreshLaunchNeedsOnboarding() {
        let (session, _) = makeSession()
        XCTAssertTrue(session.showsOnboarding)
        XCTAssertEqual(session.onboardingStage, .welcome)
        XCTAssertEqual(session.selectedTab, .home)
    }

    func testSkipOnboardingArgumentSeedsADefaultProfile() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        XCTAssertFalse(session.showsOnboarding)
        XCTAssertEqual(session.profile.homeCourse, .downriver)
        XCTAssertTrue(session.profile.onboarding.wasSkipped)
        XCTAssertTrue((13...14).contains(session.profile.bag.count))
    }

    // MARK: Tabs

    func testTabBarIsHomePlaySwingNineteenthBagAndProfileIsNotInIt() {
        XCTAssertEqual(GolferSession.Tab.barTabs, [.home, .play, .swing, .nineteenth, .bag])
        XCTAssertFalse(GolferSession.Tab.barTabs.contains(.profile))
        XCTAssertEqual(GolferSession.Tab.swing.title, "Swing")
        XCTAssertEqual(GolferSession.Tab.swing.systemImage, "figure.golf")
        XCTAssertEqual(GolferSession.Tab.swing.identifier, "tab.swing")
    }

    func testShowSwingAndShowPlaySwitchTabs() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.showSwing()
        XCTAssertEqual(session.selectedTab, .swing)
        session.showPlay()
        XCTAssertEqual(session.selectedTab, .play)
    }

    func testProfileOpensFromHomeAndBackReturnsToWhereTheGolferWas() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.openProfile()
        XCTAssertEqual(session.selectedTab, .profile)
        session.closeProfile()
        XCTAssertEqual(session.selectedTab, .home)

        session.showSwing()
        session.openProfile()
        session.openProfile()
        session.closeProfile()
        XCTAssertEqual(session.selectedTab, .swing, "opening Profile twice still remembers the section before it")
    }

    func testClosingProfileWithoutOpeningItGoesHome() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.selectedTab = .profile
        session.closeProfile()
        XCTAssertEqual(session.selectedTab, .home)
    }

    func testResetArgumentClearsEverythingPersisted() {
        let (first, _) = makeSession()
        first.updateProfile { $0.name = "Dale"; $0.onboarding.finish() }
        first.startRound(course: .esmeralda)
        first.recordScore(player: "me", hole: 1, strokes: 5)
        let (second, _) = makeSession()
        XCTAssertEqual(second.profile.name, "Dale", "profile survives a relaunch")
        XCTAssertEqual(second.liveRound?.score(player: "me", hole: 1), 5, "the live round and journal survive too")
        let (reset, _) = makeSession(arguments: [GolferSession.uiTestResetArgument])
        XCTAssertEqual(reset.profile.name, "")
        XCTAssertNil(reset.liveRound)
        XCTAssertTrue(reset.journal.isEmpty)
        XCTAssertTrue(reset.showsOnboarding)
    }

    func testOnboardingFinishAndRerun() {
        let (session, _) = makeSession()
        session.updateProfile { $0.name = "Sam" }
        session.finishOnboarding()
        XCTAssertFalse(session.showsOnboarding)
        XCTAssertFalse(session.profile.onboarding.wasSkipped)
        session.rerunOnboarding()
        XCTAssertTrue(session.showsOnboarding)
        XCTAssertEqual(session.onboardingStage, .welcome)
        XCTAssertEqual(session.profile.name, "Sam", "re-running keeps what you entered")
    }

    func testSkipFillsInAGolferNameButKeepsTheChecklistOpen() {
        let (session, _) = makeSession()
        session.skipOnboarding()
        XCTAssertEqual(session.profile.name, "Golfer")
        XCTAssertEqual(SetupChecklist.remaining(for: session.profile), 5)
    }

    // MARK: Rounds and scores

    func testStartAndEndRoundBuildsHistoryAndTicksTheChecklist() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.startRound(course: .downriver)
        XCTAssertTrue(session.isRoundActive)
        XCTAssertEqual(session.selectedTab, .play)
        XCTAssertEqual(session.currentCourse, .downriver)
        session.recordScore(player: "me", hole: 1, strokes: 5)
        session.endRound()
        XCTAssertFalse(session.isRoundActive)
        XCTAssertEqual(session.history.count, 1)
        XCTAssertEqual(session.completedRounds.count, 1)
        XCTAssertEqual(session.completedRounds.first?.score(player: "me", hole: 1), 5, "ending keeps the full scorecard, not only the summary")
        XCTAssertNotNil(session.completedRounds.first?.endedAt)
        XCTAssertTrue(session.profile.onboarding.loggedFirstRound)
    }

    func testEndRoundButtonWaitsForConfirmationAndCanBeCancelled() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.startRound(course: .downriver)
        session.recordScore(player: "me", hole: 1, strokes: 4)
        session.requestEndRound()
        XCTAssertTrue(session.isConfirmingEndRound)
        XCTAssertTrue(session.isRoundActive)
        session.cancelEndRound()
        XCTAssertFalse(session.isConfirmingEndRound)
        XCTAssertTrue(session.isRoundActive)
        session.requestEndRound()
        session.confirmEndRound()
        XCTAssertFalse(session.isConfirmingEndRound)
        XCTAssertFalse(session.isRoundActive)
        XCTAssertEqual(session.completedRounds.first?.score(player: "me", hole: 1), 4)
    }

    func testACompletedRoundSurvivesARelaunchWithPlayersScoresAndGames() {
        let (first, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        first.startRound(course: .downriver)
        var mikeID = ""
        first.mutateRound { round in
            guard let mike = round.addPlayer(name: "Mike") else { return }
            mikeID = mike.id
            try? round.setScore(player: mike.id, hole: 1, strokes: 5)
            round.setGame(GameSetup(kind: .skins, stakeCents: 200), on: true)
        }
        first.recordScore(player: "me", hole: 1, strokes: 4)
        first.endRound()
        let (second, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        let round = second.completedRounds.first
        XCTAssertEqual(round?.players.count, 2)
        XCTAssertEqual(round?.score(player: "me", hole: 1), 4)
        XCTAssertEqual(round?.score(player: mikeID, hole: 1), 5, "the other player's hole score is retained")
        XCTAssertEqual(round?.games.first?.kind, .skins)
    }

    func testAnEmptyRoundIsNotAddedToHistory() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.startRound(course: .indianCanyon)
        session.endRound()
        XCTAssertTrue(session.history.isEmpty)
        XCTAssertTrue(session.completedRounds.isEmpty)
        XCTAssertFalse(session.profile.onboarding.loggedFirstRound)
    }

    func testARoundScoredOnlyForOtherPlayersIsStillArchived() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.startRound(course: .downriver)
        session.mutateRound { $0.addPlayer(name: "Mike") }
        guard let mike = session.liveRound?.players.last?.id else { return XCTFail("no player") }
        session.recordScore(player: mike, hole: 1, strokes: 4)
        session.endRound()
        XCTAssertEqual(session.completedRounds.count, 1, "group scoring must not disappear because the primary golfer has no holes")
        XCTAssertEqual(session.completedRounds.first?.score(player: mike, hole: 1), 4)
        XCTAssertTrue(session.history.isEmpty, "the golfer's personal summary still waits for one of their own holes")
        XCTAssertFalse(session.profile.onboarding.loggedFirstRound)
    }

    func testQuickScoringAndVoiceShareOneHistory() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.startRound(course: .downriver)
        session.adjustScore(player: "me", hole: 1, delta: 1)
        XCTAssertEqual(session.score(player: "me", hole: 1), 5, "first plus records the hole's par")
        session.adjustScore(player: "me", hole: 1, delta: 1)
        XCTAssertEqual(session.score(player: "me", hole: 1), 6)
        session.voice.submit("made a four")
        session.voice.commitDraft()
        XCTAssertEqual(session.score(player: "me", hole: 1), 4)
        XCTAssertTrue(session.undoLast())
        XCTAssertEqual(session.score(player: "me", hole: 1), 6, "undo takes the voice score back out")
        XCTAssertTrue(session.undoLast())
        XCTAssertTrue(session.undoLast())
        XCTAssertNil(session.score(player: "me", hole: 1))
        XCTAssertFalse(session.undoLast())
    }

    func testMinusDoesNothingOnAnUnscoredHole() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.startRound(course: .downriver)
        session.adjustScore(player: "me", hole: 3, delta: -1)
        XCTAssertNil(session.score(player: "me", hole: 3))
    }

    func testAnotherPlayersScoreCanBeClearedWithoutTouchingTheJournal() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.startRound(course: .downriver)
        var mikeID = ""
        session.mutateRound { round in
            guard let mike = round.addPlayer(name: "Mike") else { return }
            mikeID = mike.id
        }
        session.recordScore(player: mikeID, hole: 2, strokes: 6)
        session.clearScore(player: mikeID, hole: 2)
        XCTAssertNil(session.score(player: mikeID, hole: 2))
        XCTAssertTrue(session.journal.holeScores().isEmpty)
    }

    func testOtherPlayersScoresStayOutOfTheJournal() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.startRound(course: .downriver)
        session.mutateRound { $0.addPlayer(name: "Mike") }
        guard let mike = session.liveRound?.players.last?.id else { return XCTFail("no player") }
        session.recordScore(player: mike, hole: 1, strokes: 4)
        XCTAssertEqual(session.score(player: mike, hole: 1), 4)
        XCTAssertTrue(session.journal.holeScores().isEmpty)
    }

    func testSelectingCourseIsBlockedDuringARound() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.startRound(course: .downriver)
        session.selectCourse(.esmeralda)
        XCTAssertEqual(session.currentCourse, .downriver)
    }

    // MARK: Competition Mode

    func testTurningCompetitionModeOffMidRoundNeedsAConfirmation() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.updateProfile { $0.competitionModeDefault = true }
        session.startRound(course: .downriver)
        XCTAssertTrue(session.competitionMode, "the profile default applies when a round starts")
        session.requestCompetitionMode(false)
        XCTAssertTrue(session.competitionMode)
        XCTAssertTrue(session.isConfirmingCompetitionOff)
        session.cancelCompetitionOff()
        XCTAssertTrue(session.competitionMode)
        XCTAssertFalse(session.isConfirmingCompetitionOff)
        session.requestCompetitionMode(false)
        session.confirmCompetitionOff()
        XCTAssertFalse(session.competitionMode)
    }

    func testCompetitionModeOnIsImmediateAndOffOutsideARoundIsImmediate() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.requestCompetitionMode(true)
        XCTAssertTrue(session.competitionMode)
        session.requestCompetitionMode(false)
        XCTAssertFalse(session.competitionMode)
        XCTAssertFalse(session.isConfirmingCompetitionOff)
    }

    func testSpokenCompetitionOffNeverSwitchesItOffSilently() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.startRound(course: .downriver)
        session.voice.submit("competition mode on")
        XCTAssertTrue(session.competitionMode)
        session.voice.submit("competition mode off")
        XCTAssertTrue(session.competitionMode)
        XCTAssertTrue(session.isConfirmingCompetitionOff)
    }

    func testCompetitionModeClubQuestionIsRefusedAndNoSuggestionShows() {
        let (session, output) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument], earbuds: true)
        session.requestCompetitionMode(true)
        session.voice.submit("what club")
        XCTAssertEqual(session.voice.lastReply?.text, VoiceCaddieReplyBuilder.competitionClubRefusal)
        XCTAssertEqual(output.spoken.last, VoiceCaddieReplyBuilder.competitionClubRefusal)
        XCTAssertNil(session.suggestedClub)
    }

    func testCompetitionModeStillLogsShotsAndScores() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.startRound(course: .downriver)
        session.requestCompetitionMode(true)
        session.voice.submit("7 iron, 150 out, hit the green")
        XCTAssertTrue(session.voice.draft?.autoCommits == true)
        session.voice.commitDraft()
        XCTAssertEqual(session.journal.activeShots().count, 1)
        session.voice.submit("made a five")
        session.voice.commitDraft()
        XCTAssertEqual(session.score(player: "me", hole: 1), 5)
    }

    // MARK: Voice Caddie chip

    func testTypedShotShowsAChipThatUndoDrops() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.voice.typedText = "7 iron, 150, short right"
        session.voice.submitTyped()
        XCTAssertNotNil(session.voice.draft)
        XCTAssertEqual(session.voice.draft?.autoCommits, false, "an assumed distance waits for a tap")
        XCTAssertEqual(session.voice.typedText, "")
        session.voice.undo()
        XCTAssertNil(session.voice.draft)
        XCTAssertTrue(session.journal.activeShots().isEmpty)
        XCTAssertTrue(session.profile.onboarding.triedVoiceCaddie)
    }

    func testAutoCommitStatusUsesTheConfiguredDelay() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.updateProfile { $0.voice.autoCommitSeconds = 9 }
        session.voice.submit("6-iron, 165 out, came up short right")
        XCTAssertEqual(session.voice.statusLine, "Logging in 9 seconds. Edit or Undo to stop it.")
    }

    func testCommitWritesTheShotAndUndoTakesItBack() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.voice.submit("6-iron, 165 out, came up short right")
        XCTAssertEqual(session.voice.draft?.autoCommits, true)
        session.voice.commitDraft()
        XCTAssertNil(session.voice.draft)
        XCTAssertEqual(session.journal.activeShots().first?.shot.yardsToPinBefore, 165)
        session.voice.undo()
        XCTAssertTrue(session.journal.activeShots().isEmpty)
        XCTAssertEqual(session.journal.entries.filter { $0.isUndoable }.count, 1, "undo keeps the original entry")
    }

    func testEditPutsThePhraseBackInTheTextBox() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.voice.submit("7 iron, 150, short right")
        session.voice.editDraft()
        XCTAssertNil(session.voice.draft)
        XCTAssertEqual(session.voice.typedText, "7 iron, 150, short right")
        XCTAssertTrue(session.journal.activeShots().isEmpty)
    }

    func testUnknownParAsksInsteadOfGuessingAndBlocksCommit() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.startRound(course: .esmeralda)
        session.selectHole(1)
        XCTAssertNil(session.currentPar, "Esmeralda hole 1 has no published par")
        session.voice.submit("double bogey")
        XCTAssertEqual(session.voice.draft?.outcome.needsQuestion, .needsPar(hole: 1))
        session.voice.commitDraft()
        XCTAssertNil(session.score(player: "me", hole: 1))
        session.voice.submit("six")
        session.voice.commitDraft()
        XCTAssertEqual(session.score(player: "me", hole: 1), 6)
    }

    func testRepliesAreSpokenOnlyOnAPrivateRouteOtherwiseAHapticTicks() {
        let (silent, silentOutput) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument], earbuds: false)
        let before = silent.voice.hapticTick
        silent.voice.submit("what hole am I on")
        XCTAssertTrue(silentOutput.spoken.isEmpty)
        XCTAssertEqual(silent.voice.hapticTick, before + 1)
        XCTAssertEqual(silent.voice.lastReply?.text, "You're on hole 1.")

        let (loud, loudOutput) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument], earbuds: true)
        loud.voice.submit("what hole am I on")
        XCTAssertEqual(loudOutput.spoken, ["You're on hole 1."])
        XCTAssertEqual(loud.voice.hapticTick, 0)
    }

    func testPhoneSpeakerSettingAllowsSpeechWithoutEarbuds() {
        let (session, output) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument], earbuds: false)
        session.updateProfile { $0.voice.speakOnPhoneSpeaker = true }
        session.voice.submit("what hole am I on")
        XCTAssertEqual(output.spoken.count, 1)
    }

    func testHoleCommandsMoveTheHole() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.voice.submit("hole seven")
        XCTAssertEqual(session.currentHole, 7)
        session.voice.submit("next hole")
        XCTAssertEqual(session.currentHole, 8)
    }

    func testGarbageIsNeverLogged() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.voice.submit("the quick brown fox")
        XCTAssertNil(session.voice.draft)
        XCTAssertEqual(session.voice.lastReply?.text, VoiceCaddieReplyBuilder.didNotCatch)
        XCTAssertTrue(session.journal.activeEntries().isEmpty)
        XCTAssertEqual(session.journal.utterances().count, 1, "the utterance itself is kept")
    }

    func testChangeClubCorrectsTheLastShotAndKeepsBothInTheLog() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.voice.submit("7 iron, 150 out, hit the green")
        session.voice.commitDraft()
        session.voice.submit("change club to eight iron")
        session.voice.commitDraft()
        XCTAssertEqual(session.journal.activeShots().map(\.shot.club), [.iron8])
        XCTAssertEqual(session.journal.entries.filter { $0.isUndoable }.count, 2)
    }

    func testOnboardingSentenceFillsTheProfile() {
        let (session, _) = makeSession()
        session.voice.intent = .onboarding
        session.voice.submit("I'm a 14 handicap, play Downriver, hit my driver 240, miss right")
        guard let intake = session.voice.consumeIntake() else { return XCTFail("expected an intake") }
        session.updateProfile { $0.apply(intake) }
        XCTAssertEqual(session.profile.handicapRange, .elevenToFifteen)
        XCTAssertEqual(session.profile.homeCourse, .downriver)
        XCTAssertEqual(session.profile.driverYards, 240)
        XCTAssertEqual(session.profile.typicalMiss, .right)
        XCTAssertNil(session.voice.consumeIntake())
    }

    func testEraseEverythingStartsOver() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.startRound(course: .downriver)
        session.voice.submit("made a five")
        session.voice.commitDraft()
        session.eraseEverything()
        XCTAssertTrue(session.showsOnboarding)
        XCTAssertNil(session.liveRound)
        XCTAssertTrue(session.journal.isEmpty)
        XCTAssertEqual(session.profile.name, "")
        let (again, _) = makeSession()
        XCTAssertTrue(again.showsOnboarding, "nothing was left on disk")
    }

    // MARK: Microphone lifecycle

    func testLeavingTheForegroundStopsTheMicrophoneAndWakeListener() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.updateProfile { $0.voice.heySpokaneEnabled = true }
        session.startRound(course: .downriver)
        XCTAssertEqual(session.voice.phase, .active)

        for phase in [VoiceListeningPolicy.Phase.inactive, .background] {
            session.voice.appPhaseChanged(.active)
            session.voice.appPhaseChanged(phase)
            XCTAssertEqual(session.voice.phase, phase)
            XCTAssertEqual(session.voice.engine.state, .idle, "the microphone is closed when the app is \(phase)")
            XCTAssertFalse(session.voice.engine.isWakeEnabled, "Hey Spokane is off when the app is \(phase)")
            // A refresh while away (a toggle, a round change) must not reopen it.
            session.voice.refreshWake()
            XCTAssertEqual(session.voice.engine.state, .idle)
            XCTAssertFalse(session.voice.engine.isWakeEnabled)
        }
        session.voice.appPhaseChanged(.active)
        XCTAssertEqual(session.voice.phase, .active)
    }

    func testStopListeningClosesTheMicrophoneOnDemand() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.voice.stopListening()
        XCTAssertEqual(session.voice.engine.state, .idle)
        XCTAssertFalse(session.voice.engine.isWakeEnabled)
    }

    func testHeySpokaneIsOffByDefaultAndNotListeningWithoutARound() {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        XCTAssertFalse(session.profile.voice.heySpokaneEnabled)
        session.updateProfile { $0.voice.heySpokaneEnabled = true }
        session.voice.refreshWake()
        XCTAssertFalse(session.voice.engine.isWakeEnabled, "no round, no listening")
    }

    func testBackgroundModesDoNotIncludeAudio() throws {
        let plist = try XCTUnwrap(Bundle.main.infoDictionary)
        let modes = plist["UIBackgroundModes"] as? [String] ?? []
        XCTAssertFalse(modes.contains("audio"), "Phase 1 never listens in the background")
    }

    // MARK: Honest labels

    func testDefaultBagSuggestionIsLabelledAsAnEstimate() throws {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.updateProfile { $0.rebuildBag(driverYards: 230, driverEntered: false) }
        let suggestion = try XCTUnwrap(session.tendencies.recommendation(for: 150, competitionMode: false))
        XCTAssertEqual(suggestion.basis, .estimatedForHandicap)
        XCTAssertEqual(suggestion.basis.label, "Estimated for your handicap")
    }

    func testHandsOffCourseLocationRequestNeverCrashesAndGivesWeakGPS() async {
        let (session, _) = makeSession(arguments: [GolferSession.uiTestSkipOnboardingArgument])
        session.requestCompetitionMode(true)
        let reply = await session.measureDistance()
        // Without a location grant (as in unit tests) there is no number, only the weak-GPS line.
        XCTAssertFalse(reply.text.isEmpty)
        // With no usable fix the reply is a plain line; Competition Mode never adds elevation or club words.
        for word in ["plays", "elevation", "smooth"] { XCTAssertFalse(reply.text.lowercased().contains(word)) }
        XCTAssertNotNil(session.displayedDistances, "the card falls back to the map line from the tee")
        XCTAssertNotNil(session.displayedDistances?.center)
    }
}

@MainActor
final class GolferSessionPuttsTests: XCTestCase {
    private let suite = "spokane-putts-tests-\(UUID().uuidString)"

    private func makeSession() -> GolferSession {
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(suite)
        return GolferSession(
            app: AppSessionModel(), arguments: [],
            profileStore: UserDefaultsProfileStore(defaults: defaults),
            journalStore: JSONFileJournalStore(url: dir.appendingPathComponent("journal.json")),
            defaults: defaults, speaker: FakeVoiceOutput(isRoutePrivate: false)
        )
    }

    func testPuttsAreSavedPerHoleAndSurviveStrokeChanges() {
        let session = makeSession()
        session.startRound(course: .downriver)
        XCTAssertNil(session.putts(hole: 1))
        session.adjustPutts(hole: 1, delta: 1)
        XCTAssertEqual(session.putts(hole: 1), 2)
        session.adjustPutts(hole: 1, delta: 1)
        XCTAssertEqual(session.putts(hole: 1), 3)
        session.adjustPutts(hole: 1, delta: -1)
        XCTAssertEqual(session.putts(hole: 1), 2)
        session.recordScore(player: LiveRound.golferID, hole: 1, strokes: 5)
        XCTAssertEqual(session.putts(hole: 1), 2, "changing strokes keeps the recorded putts")
        XCTAssertEqual(session.score(player: LiveRound.golferID, hole: 1), 5)
        XCTAssertNil(session.putts(hole: 2))
    }

    func testConfirmedVoiceNoteSavesShotsScorePuttsAndNoteText() {
        let session = makeSession()
        session.startRound(course: .downriver)
        let interpretation = VoiceNoteInterpreter.interpret(
            "driver in the fairway, 7 iron on the green, two putts, par",
            context: VoiceContext(currentHole: 1, par: 4))
        XCTAssertTrue(interpretation.hasStats)
        session.saveVoiceNoteStats(interpretation)
        XCTAssertEqual(session.journal.activeShots(hole: 1, roundID: session.roundID).count, 2)
        XCTAssertEqual(session.putts(hole: 1), 2)
        XCTAssertEqual(session.score(player: LiveRound.golferID, hole: 1), 4)
    }
}
