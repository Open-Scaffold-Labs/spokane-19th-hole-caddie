import Foundation
import Observation
import SpokaneGolfCore

/// Everything the golfer owns on this phone: profile, journal, the live round and history. It lives above the layout
/// switch, so fold, unfold and rotation never lose it. All of it is local; nothing here touches the network.
@MainActor
@Observable
final class GolferSession {
    enum Tab: String, CaseIterable, Identifiable {
        case home, play, swing, nineteenth, bag, profile

        /// The five sections in the tab bar, and in the sidebar on two panes. Profile is not one of them: it opens from
        /// the button at the top of Home.
        static let barTabs: [Tab] = [.home, .play, .swing, .nineteenth, .bag]

        var id: String { rawValue }

        var title: String {
            switch self {
            case .home: return "Home"
            case .play: return "Play"
            case .swing: return "Swing"
            case .nineteenth: return "19th Hole"
            case .bag: return "My Bag"
            case .profile: return "Profile"
            }
        }

        var systemImage: String {
            switch self {
            case .home: return "house"
            case .play: return "flag"
            case .swing: return "figure.golf"
            case .nineteenth: return "person.2"
            case .bag: return "bag"
            case .profile: return "person.crop.circle"
            }
        }

        var identifier: String { "tab.\(rawValue)" }
    }

    /// Launch arguments for UI tests. `-uiTestReset` clears the saved profile, journal and round; `-uiTestSkipOnboarding`
    /// then seeds a default profile so the test starts on Home.
    static let uiTestResetArgument = "-uiTestReset"
    static let uiTestSkipOnboardingArgument = "-uiTestSkipOnboarding"

    private static let liveRoundKey = IntentBridge.liveRoundKey
    private static let historyKey = "spokane.roundHistory.v1"
    private static let completedRoundsKey = "spokane.completedRounds.v1"
    private static let currentHoleKey = "spokane.currentHole"
    private static let paceNoticeKey = "spokane.paceNoticeMinutes"
    static let historyLimit = 20

    let app: AppSessionModel
    let locationManager: SpokaneLocationManager
    @ObservationIgnored private(set) var voice: VoiceCaddieController!
    /// Set by the app entry point when sharing is available: after every change to the golfer's own card, the card
    /// and its course go here so a followed shared outing gets the same scores. Nil in a local-only build.
    @ObservationIgnored var sharedScoreSink: ((_ scores: [Int: Int], _ course: SpokaneCourse, _ putts: [Int: Int]) -> Void)?
    /// Fires when a round actually starts: the survey model warms the course cache on the server (phase 10).
    /// Wired by the app entry point; nil in builds without a server, so starting a round stays purely local.
    @ObservationIgnored var roundStartSurveySink: ((_ course: SpokaneCourse) -> Void)?

    private let profileStore: any ProfileStore
    private let journalStore: JSONFileJournalStore
    private let defaults: UserDefaults
    private let teeTimeStore: TeeTimeBookStore
    private let feedbackStore: FeedbackLogStore

    private(set) var profile: GolferProfile
    private(set) var journal: ShotJournal
    private(set) var liveRound: LiveRound?
    private(set) var history: [RoundSummary]
    /// Complete finished rounds, kept separately from the compact Home history so ending a round never discards its
    /// scorecard, players, games, Wolf decisions or local outing code.
    private(set) var completedRounds: [LiveRound]
    /// Tee times the golfer saved from the City's confirmation, and what they said about their visits. Local only.
    private(set) var teeTimes: TeeTimeBook
    private(set) var feedbackLog: FeedbackLog
    /// A full-pane form open on Home (tee time editor or feedback). Never a sheet, so nothing straddles the fold.
    var inlineFlow: InlineFlow?
    /// Set when a round ends, so Home and Play can offer a skippable "How was your visit?".
    var feedbackOffer: FeedbackOffer?
    /// A delay the golfer was told about, in minutes. Shifts the pace target for the live round.
    private(set) var paceNotice: PaceNotice?

    var selectedTab: Tab = .home
    /// Where Back on Profile goes: the section the golfer was in when they opened it.
    @ObservationIgnored private var tabBeforeProfile: Tab = .home
    /// Where "Tell me about your game" is: welcome page, one of the five steps, or the summary.
    var onboardingStage: OnboardingStage = .welcome
    /// 19th Hole sub-screen, kept here so fold and unfold never reset it.
    var nineteenthMode: NineteenthMode = .myRound
    /// Distances for the hole on screen. GPS when there is a fix, the map line from the tee otherwise.
    private(set) var currentDistances: GreenDistances?
    private(set) var distanceNote: String?
    private var distanceKey: String?
    private(set) var isMeasuring = false
    /// Set when someone asked to turn Competition Mode off during a round; the UI asks for a tap before it happens.
    var isConfirmingCompetitionOff = false
    /// Set by Play's End round button; the golfer must explicitly confirm before the live round is locked.
    private(set) var isConfirmingEndRound = false
    /// Non-nil when saving to disk failed, so the golfer sees it instead of losing data silently.
    private(set) var storageWarning: String?

    init(
        app: AppSessionModel,
        arguments: [String] = ProcessInfo.processInfo.arguments,
        profileStore: (any ProfileStore)? = nil,
        journalStore: JSONFileJournalStore? = nil,
        teeTimeStore: TeeTimeBookStore? = nil,
        feedbackStore: FeedbackLogStore? = nil,
        defaults: UserDefaults = .standard,
        voiceEngine: SpokaneVoiceEngine? = nil,
        speaker: (any VoiceReplyOutput)? = nil,
        locationManager: SpokaneLocationManager? = nil
    ) {
        self.app = app
        self.defaults = defaults
        self.profileStore = profileStore ?? UserDefaultsProfileStore(defaults: defaults)
        self.journalStore = journalStore ?? JSONFileJournalStore(url: IntentBridge.journalURL)
        self.locationManager = locationManager ?? SpokaneLocationManager()
        self.teeTimeStore = teeTimeStore ?? TeeTimeBookStore(url: LocalDataLocations.teeTimesURL)
        self.feedbackStore = feedbackStore ?? FeedbackLogStore(url: LocalDataLocations.feedbackURL)

        if arguments.contains(Self.uiTestResetArgument) {
            try? self.profileStore.clear()
            try? self.journalStore.clear()
            defaults.removeObject(forKey: Self.liveRoundKey)
            defaults.removeObject(forKey: Self.historyKey)
            defaults.removeObject(forKey: Self.completedRoundsKey)
            defaults.removeObject(forKey: Self.currentHoleKey)
            defaults.removeObject(forKey: Self.paceNoticeKey)
            try? self.teeTimeStore.clear()
            try? self.feedbackStore.clear()
        }
        var loaded: GolferProfile
        do {
            loaded = try self.profileStore.load() ?? GolferProfile()
        } catch {
            loaded = GolferProfile()
            storageWarning = "Your saved profile could not be read, so setup starts fresh."
        }
        if arguments.contains(Self.uiTestSkipOnboardingArgument) {
            loaded = GolferProfile.defaultProfile()
            loaded.homeCourse = .downriver
        }
        self.profile = loaded
        self.onboardingStage = loaded.onboarding.currentStep == .nameAndPass ? .welcome : .step
        self.journal = (try? self.journalStore.load()) ?? ShotJournal()
        self.liveRound = Self.decode(LiveRound.self, defaults: defaults, key: Self.liveRoundKey)
        self.history = Self.decode([RoundSummary].self, defaults: defaults, key: Self.historyKey) ?? []
        self.completedRounds = Self.decode([LiveRound].self, defaults: defaults, key: Self.completedRoundsKey) ?? []
        self.teeTimes = (try? self.teeTimeStore.load()) ?? TeeTimeBook()
        self.feedbackLog = (try? self.feedbackStore.load()) ?? FeedbackLog()
        let savedDelay = defaults.integer(forKey: Self.paceNoticeKey)
        self.paceNotice = savedDelay > 0 ? PaceNotice(delayMinutes: savedDelay) : nil

        let engine = voiceEngine ?? SpokaneVoiceEngine()
        self.voice = VoiceCaddieController(session: self, engine: engine, output: speaker ?? SpokaneSpeaker())
        if liveRound != nil { syncGolferScores() }
        if arguments.contains(Self.uiTestSkipOnboardingArgument) { persistProfile() }
    }

    private static func decode<T: Decodable>(_ type: T.Type, defaults: UserDefaults, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    // MARK: Profile

    var showsOnboarding: Bool { !profile.onboarding.isComplete }

    func updateProfile(_ change: (inout GolferProfile) -> Void) {
        change(&profile)
        persistProfile()
    }

    private func persistProfile() {
        do {
            try profileStore.save(profile)
            storageWarning = nil
        } catch {
            storageWarning = "Your profile could not be saved on this phone."
        }
    }

    func skipOnboarding() {
        updateProfile { profile in
            if profile.name.isEmpty { profile.name = "Golfer" }
            profile.onboarding.skip()
        }
    }

    func finishOnboarding() {
        updateProfile { $0.onboarding.finish() }
        selectedTab = .home
    }

    func rerunOnboarding() {
        updateProfile { $0.onboarding.restart() }
        onboardingStage = .welcome
    }

    /// Resets the profile, the journal and the saved swing history to a clean first launch. Used by "Erase everything on this phone".
    func eraseEverything() {
        try? profileStore.clear()
        try? journalStore.clear()
        defaults.removeObject(forKey: Self.liveRoundKey)
        defaults.removeObject(forKey: Self.historyKey)
        defaults.removeObject(forKey: Self.completedRoundsKey)
        defaults.removeObject(forKey: Self.paceNoticeKey)
        try? teeTimeStore.clear()
        try? feedbackStore.clear()
        teeTimes = TeeTimeBook()
        feedbackLog = FeedbackLog()
        inlineFlow = nil
        feedbackOffer = nil
        paceNotice = nil
        voice.reset()
        app.swingCoach.eraseHistory()
        profile = GolferProfile()
        journal = ShotJournal()
        liveRound = nil
        history = []
        completedRounds = []
        isConfirmingEndRound = false
        currentDistances = nil
        distanceNote = nil
        selectedTab = .home
    }

    // MARK: Competition Mode

    var competitionMode: Bool { app.competitionMode }

    /// Turning it on is always immediate. Turning it off during a round needs the golfer's confirming tap.
    func requestCompetitionMode(_ on: Bool) {
        if on {
            isConfirmingCompetitionOff = false
            app.setCompetitionMode(true)
        } else if liveRound != nil, app.competitionMode {
            isConfirmingCompetitionOff = true
        } else {
            app.setCompetitionMode(false)
        }
    }

    func confirmCompetitionOff() {
        isConfirmingCompetitionOff = false
        app.setCompetitionMode(false)
    }

    func cancelCompetitionOff() {
        isConfirmingCompetitionOff = false
    }

    // MARK: Rounds

    var isRoundActive: Bool { liveRound != nil }
    var currentHole: Int { app.selectedHole }
    var currentCourse: SpokaneCourse { app.selectedCourse }
    var currentPar: Int? { app.selectedCourse.hole(app.selectedHole)?.par }
    var homeCourse: SpokaneCourse { profile.homeCourse ?? app.selectedCourse }
    var roundID: String? { liveRound?.id }

    func startRound(course: SpokaneCourse) {
        guard liveRound == nil else {
            selectedTab = .play
            return
        }
        app.selectCourse(course)
        app.selectHole(1)
        app.setCompetitionMode(profile.competitionModeDefault)
        liveRound = LiveRound(course: course, golferName: profile.name, handicap: profile.handicapRange.representativeHandicap)
        isConfirmingEndRound = false
        feedbackOffer = nil
        currentDistances = nil
        distanceNote = nil
        persistRound()
        selectedTab = .play
        voice.refreshWake()
        roundStartSurveySink?(course)
    }

    func requestEndRound() {
        guard liveRound != nil else { return }
        isConfirmingEndRound = true
    }

    func confirmEndRound() {
        isConfirmingEndRound = false
        endRound()
    }

    func cancelEndRound() {
        isConfirmingEndRound = false
    }

    func endRound() {
        guard let round = liveRound else { return }
        var completed = round
        let endedAt = Date()
        completed.endedAt = endedAt
        let summary = completed.summary(endedAt: endedAt)
        if completed.hasAnyScores {
            completedRounds.insert(completed, at: 0)
            completedRounds = Array(completedRounds.prefix(Self.historyLimit))
        }
        if summary.holesPlayed > 0 {
            history.insert(summary, at: 0)
            history = Array(history.prefix(Self.historyLimit))
            updateProfile { $0.onboarding.loggedFirstRound = true }
        }
        feedbackOffer = FeedbackOffer(course: round.course, playedOn: round.startedAt,
                                      reservationID: teeTimes.reservation(course: round.course, playedOn: round.startedAt)?.id)
        setPaceNotice(minutes: 0)
        liveRound = nil
        isConfirmingEndRound = false
        isConfirmingCompetitionOff = false
        locationManager.setBackgroundUpdatesAllowed(false)
        persistRound()
        voice.refreshWake()
    }

    func selectHole(_ hole: Int) {
        app.selectHole(hole)
        defaults.set(app.selectedHole, forKey: Self.currentHoleKey)
        currentDistances = nil
        distanceNote = nil
    }

    func selectCourse(_ course: SpokaneCourse) {
        guard liveRound == nil else { return }
        app.selectCourse(course)
        currentDistances = nil
        distanceNote = nil
    }

    func mutateRound(_ change: (inout LiveRound) -> Void) {
        guard var round = liveRound else { return }
        change(&round)
        liveRound = round
        persistRound()
    }

    private func persistRound() {
        do {
            if let round = liveRound {
                defaults.set(try JSONEncoder().encode(round), forKey: Self.liveRoundKey)
            } else {
                defaults.removeObject(forKey: Self.liveRoundKey)
            }
        } catch {
            storageWarning = "Your live round could not be saved on this phone."
        }
        do {
            defaults.set(try JSONEncoder().encode(history), forKey: Self.historyKey)
            defaults.set(try JSONEncoder().encode(completedRounds), forKey: Self.completedRoundsKey)
        } catch {
            storageWarning = "Your finished rounds could not be saved on this phone."
        }
    }

    // MARK: Tee times, feedback and pace (local only)

    /// Applies a change to the saved tee times and writes them to this phone. Rethrows the change's own error and
    /// saves nothing in that case.
    func mutateTeeTimes(_ change: (inout TeeTimeBook) throws -> Void) rethrows {
        var copy = teeTimes
        try change(&copy)
        teeTimes = copy
        do {
            try teeTimeStore.save(copy)
        } catch {
            storageWarning = "Your tee times could not be saved on this phone."
        }
    }

    func mutateFeedback(_ change: (inout FeedbackLog) throws -> Void) rethrows {
        var copy = feedbackLog
        try change(&copy)
        feedbackLog = copy
        do {
            try feedbackStore.save(copy)
        } catch {
            storageWarning = "Your feedback could not be saved on this phone."
        }
    }

    /// 0 clears the notice. Values outside 0...180 are ignored.
    func setPaceNotice(minutes: Int) {
        guard let notice = PaceNotice(delayMinutes: minutes) else { return }
        paceNotice = minutes == 0 ? nil : notice
        defaults.set(minutes, forKey: Self.paceNoticeKey)
    }

    // MARK: Scores (shared by quick scoring and Voice Caddie)

    func score(player: String, hole: Int) -> Int? { liveRound?.score(player: player, hole: hole) }

    /// Records a score for anyone in the round. The golfer's own scores go through the journal, so voice undo and the
    /// plus and minus buttons share one history.
    func recordScore(player: String, hole: Int, strokes: Int) {
        guard ScoreRules.strokeRange.contains(strokes), ScoreRules.holeRange.contains(hole) else { return }
        if player == LiveRound.golferID {
            journal.appendHoleResult(HoleDraft(hole: hole, strokes: strokes), roundID: roundID)
            persistJournal()
            syncGolferScores()
        } else {
            mutateRound { try? $0.setScore(player: player, hole: hole, strokes: strokes) }
        }
    }

    /// Removes another player's score for a hole. The golfer's own scores stay journal-backed so Voice Caddie undo can
    /// put the exact journal entry back; use Undo for those.
    func clearScore(player: String, hole: Int) {
        guard player != LiveRound.golferID, ScoreRules.holeRange.contains(hole) else { return }
        mutateRound { $0.clearScore(player: player, hole: hole) }
    }

    /// The first plus on an unscored hole records par (4 when no par is published); later taps move one stroke.
    func adjustScore(player: String, hole: Int, delta: Int) {
        let current = score(player: player, hole: hole)
        guard current != nil || delta > 0 else { return }
        let par = app.selectedCourse.hole(hole)?.par ?? 4
        let next = (current.map { $0 + delta }) ?? par
        recordScore(player: player, hole: hole, strokes: min(max(next, ScoreRules.strokeRange.lowerBound), ScoreRules.strokeRange.upperBound))
    }

    /// Putts recorded for the golfer's own hole in the live round, from the local journal: the newest active hole
    /// result on that hole that states putts. The shared score mirror sends them with the hole's strokes.
    func putts(hole: Int) -> Int? {
        for draft in journal.holeResults(roundID: roundID).reversed() where draft.hole == hole {
            if let putts = draft.putts { return putts }
        }
        return nil
    }

    /// Putts recorded for each of the given holes in the live round, for the shared score mirror.
    func recordedPutts(holes: some Sequence<Int>) -> [Int: Int] {
        var result: [Int: Int] = [:]
        for hole in holes {
            if let putts = putts(hole: hole) { result[hole] = putts }
        }
        return result
    }

    /// Records putts for the golfer's own hole, keeping the strokes already on the card.
    func setPutts(hole: Int, putts: Int) {
        guard liveRound != nil, ScoreRules.holeRange.contains(hole), (0...10).contains(putts) else { return }
        let strokes = score(player: LiveRound.golferID, hole: hole)
        let par = app.selectedCourse.hole(hole)?.par
        journal.appendHoleResult(HoleDraft(hole: hole, strokes: strokes, putts: putts).inferringGIR(par: par), roundID: roundID)
        persistJournal()
        syncGolferScores()
    }

    /// Plus and minus on the putts control. The first plus starts at 2 putts.
    func adjustPutts(hole: Int, delta: Int) {
        let current = putts(hole: hole)
        guard current != nil || delta > 0 else { return }
        let next = current.map { $0 + delta } ?? 2
        setPutts(hole: hole, putts: min(max(next, 0), 10))
    }

    /// Saves a confirmed voice note: every understood shot, the hole result (strokes and putts), and the note text.
    func saveVoiceNoteStats(_ interpretation: VoiceNoteInterpretation) {
        for shot in interpretation.shots { _ = commit(.shot(shot)) }
        if let result = interpretation.holeResult { _ = commit(.holeResult(result)) }
        _ = commit(.note(interpretation.transcript))
    }

    /// The one funnel every change to the golfer's own card passes through (quick scoring, Voice Caddie, undo and
    /// redo), which is why the shared-outing mirror hangs here and nowhere else.
    func syncGolferScores() {
        let derived = journal.holeScores(roundID: roundID)
        mutateRound { $0.syncGolferScores(derived) }
        if let round = liveRound { sharedScoreSink?(derived, round.course, recordedPutts(holes: derived.keys)) }
    }

    // MARK: Strokes Gained & Putting (quick hole stats)

    /// My Bag is showing the full Strokes Gained & Putting screen. Kept here so fold and unfold never reset it.
    var showsStrokesGainedDetail = false
    /// "Preview sample rounds" on the Strokes Gained screen, used only while no real rounds have data.
    var previewSampleStrokesGainedRounds = false

    /// Newest active hole result on the golfer's hole in the live round that states a first-putt distance.
    func firstPuttFeet(hole: Int) -> Int? {
        for draft in journal.holeResults(roundID: roundID).reversed() where draft.hole == hole {
            if let feet = draft.firstPuttFeet { return feet }
        }
        return nil
    }

    /// Newest active hole result on the golfer's hole in the live round that states a fairway result.
    func fairwayResult(hole: Int) -> FairwayResult? {
        for draft in journal.holeResults(roundID: roundID).reversed() where draft.hole == hole {
            if let fairway = draft.fairwayResult { return fairway }
        }
        return nil
    }

    /// Records putts from the quick chips (0...5, where 5 means "5 or more"). Tapping the selected value again is a no-op.
    func setPuttsQuick(hole: Int, putts: Int) {
        guard self.putts(hole: hole) != putts else { return }
        setPutts(hole: hole, putts: putts)
    }

    /// Records the first-putt distance in feet, keeping the strokes and putts already on the card.
    func setFirstPuttFeet(hole: Int, feet: Int) {
        guard liveRound != nil, ScoreRules.holeRange.contains(hole), (0...150).contains(feet) else { return }
        guard firstPuttFeet(hole: hole) != feet else { return }
        let strokes = score(player: LiveRound.golferID, hole: hole)
        journal.appendHoleResult(HoleDraft(hole: hole, strokes: strokes, putts: putts(hole: hole), firstPuttFeet: feet), roundID: roundID)
        persistJournal()
    }

    /// Records where the tee shot finished, keeping the strokes already on the card.
    func setFairwayResult(hole: Int, result: FairwayResult) {
        guard liveRound != nil, ScoreRules.holeRange.contains(hole) else { return }
        guard fairwayResult(hole: hole) != result else { return }
        let strokes = score(player: LiveRound.golferID, hole: hole)
        journal.appendHoleResult(HoleDraft(hole: hole, strokes: strokes, fairwayResult: result), roundID: roundID)
        persistJournal()
    }

    /// Finished rounds plus the live round, built from the local journal, newest first.
    var recordedPerformances: [RoundPerformance] {
        var rounds: [RoundPerformance] = []
        if let live = liveRound {
            rounds.append(RoundPerformanceBuilder.performance(
                id: live.id, course: live.course, date: live.startedAt, journal: journal, roundID: live.id,
                scores: live.scores[LiveRound.golferID], isLive: true
            ))
        }
        for done in completedRounds {
            rounds.append(RoundPerformanceBuilder.performance(
                id: done.id, course: done.course, date: done.startedAt, journal: journal, roundID: done.id,
                scores: done.scores[LiveRound.golferID]
            ))
        }
        return rounds
    }

    /// True when at least one real hole has a score and a published par, so strokes gained can be computed.
    var hasRealStrokesGainedData: Bool {
        recordedPerformances.contains { round in
            round.holes.contains { StrokesGainedEngine.holeStrokesGained($0, benchmark: .scratch) != nil }
        }
    }

    /// The benchmark that matches the golfer's handicap range.
    var defaultStrokesGainedBenchmark: StrokesGainedBenchmark {
        StrokesGainedBenchmark(handicapRange: profile.handicapRange)
    }

    // MARK: Journal

    func persistJournal() {
        do {
            try journalStore.save(journal)
        } catch {
            storageWarning = "Your shot log could not be saved on this phone."
        }
    }

    @discardableResult
    func commit(_ command: ParsedVoiceCommand) -> Bool {
        let entry = journal.commit(command, roundID: roundID)
        persistJournal()
        if case .holeResult = command { syncGolferScores() }
        return entry != nil
    }

    func logUtterance(_ transcript: String, confidence: Double) {
        journal.appendUtterance(transcript, confidence: confidence, roundID: roundID)
        persistJournal()
    }

    @discardableResult
    func undoLast() -> Bool {
        let undone = journal.undoLast(roundID: roundID)
        persistJournal()
        syncGolferScores()
        return undone != nil
    }

    @discardableResult
    func redoLast() -> Bool {
        let restored = journal.redoLast(roundID: roundID)
        persistJournal()
        syncGolferScores()
        return restored != nil
    }

    /// "Change club to eight iron": the old shot is undone and a corrected one appended, so the log keeps both.
    @discardableResult
    func editLastShotClub(_ club: Club) -> Bool {
        guard let last = journal.activeShots(roundID: roundID).last else { return false }
        var corrected = last.shot
        corrected.club = club
        journal.undoLast(roundID: roundID)
        journal.appendShot(corrected, roundID: roundID)
        persistJournal()
        return true
    }

    func reloadJournalFromDisk() {
        if let fresh = try? journalStore.load(), fresh != journal {
            journal = fresh
            syncGolferScores()
        }
    }

    var activeShots: [(entry: JournalEntry, shot: ShotDraft)] { journal.activeShots() }

    /// Logged averages and miss tendencies from every shot ever logged, plus the bag as a fallback.
    var tendencies: ClubTendencies {
        ClubTendencies(shots: journal.activeShots().map(\.shot), bag: profile.bag)
    }

    // MARK: Distance

    /// One "I'm at my ball" reading for the hole on screen. Competition Mode strips everything but the flat numbers.
    func measureDistance() async -> VoiceReply {
        isMeasuring = true
        defer { isMeasuring = false }
        let course = app.selectedCourse
        let hole = app.selectedHole
        let competition = app.competitionMode
        if locationManager.authorization == .notDetermined { locationManager.requestAuthorization() }
        let result = await locationManager.captureBurst()
        distanceKey = "\(course.rawValue)-\(hole)"
        var reading: DistanceReading
        switch result {
        case let .fix(point, _):
            if let distances = GreenDistanceCalculator.distances(from: point, course: course, hole: hole),
               GreenDistanceCalculator.isOnCourse(point, course: course) {
                currentDistances = distances
                distanceNote = GreenDistances.estimateLabel
                reading = DistanceReading(distances: distances)
                if !competition {
                    reading.elevationDeltaFeet = GreenDistanceCalculator.remainingElevationDeltaFeet(course: course, hole: hole, yardsToGreen: distances.center)
                    reading.suggestedClub = tendencies.recommendClub(for: distances.center, competitionMode: false)
                }
            } else {
                currentDistances = GreenDistanceCalculator.distancesFromTee(course: course, hole: hole)
                distanceNote = GreenDistances.teeLineLabel
                return VoiceReply(text: GreenDistanceCalculator.distances(from: point, course: course, hole: hole) == nil
                                  ? VoiceCaddieReplyBuilder.noMappedGreen : VoiceCaddieReplyBuilder.noFix, haptic: .shortTap)
            }
        case .weak:
            currentDistances = GreenDistanceCalculator.distancesFromTee(course: course, hole: hole)
            distanceNote = GreenDistances.teeLineLabel
            reading = DistanceReading(distances: nil, isWeakGPS: true)
        }
        return VoiceCaddieReplyBuilder.distanceReply(reading, competitionMode: competition)
    }

    private var distancesAreCurrent: Bool { distanceKey == "\(app.selectedCourse.rawValue)-\(app.selectedHole)" }

    /// Yardages to show on the card: the last reading for this hole, else the map line from the tee.
    var displayedDistances: GreenDistances? {
        (distancesAreCurrent ? currentDistances : nil) ?? GreenDistanceCalculator.distancesFromTee(course: app.selectedCourse, hole: app.selectedHole)
    }

    var displayedDistanceNote: String? {
        if distancesAreCurrent, currentDistances != nil { return distanceNote }
        return displayedDistances == nil ? "No mapped line for this hole yet." : GreenDistances.teeLineLabel
    }

    /// Club suggestion for the card. Always nil in Competition Mode.
    var suggestedClub: Club? { clubSuggestion?.club }

    /// The suggestion with where its number came from (logged shots, the golfer's own carry, or a handicap estimate).
    var clubSuggestion: ClubTendencies.Recommendation? {
        guard !app.competitionMode, distancesAreCurrent, let center = currentDistances?.center else { return nil }
        return tendencies.recommendation(for: center, competitionMode: false)
    }

    /// Opens Profile from the button at the top of Home. Profile is not a tab, so Back returns to where the golfer was.
    func openProfile() {
        if selectedTab != .profile { tabBeforeProfile = selectedTab }
        selectedTab = .profile
    }

    func closeProfile() {
        selectedTab = tabBeforeProfile == .profile ? .home : tabBeforeProfile
    }

    /// Opens the Swing tab. Swing Coach is its own tab; it shows the locked view while Competition Mode is on.
    func showSwing() {
        selectedTab = .swing
    }

    /// Back to the on-course caddie on the Play tab.
    func showPlay() {
        selectedTab = .play
    }

    /// Applies launch arguments used by UI tests and screenshot runs: `--launch-swing-coach` opens the Swing tab.
    func applyLaunchArguments() {
        if AppSessionModel.isLaunchSwingCoach { selectedTab = .swing }
        #if DEBUG
        // Screenshot runs only: SPOKANE_LAUNCH_HOLE=downriver:7 opens Play on that course and hole.
        if let spec = ProcessInfo.processInfo.environment["SPOKANE_LAUNCH_HOLE"] {
            let parts = spec.split(separator: ":")
            if parts.count == 2, let course = SpokaneCourse(rawValue: String(parts[0])), let hole = Int(parts[1]) {
                app.selectCourse(course)
                app.selectHole(hole)
                selectedTab = .play
            }
        }
        #endif
    }

    // MARK: Intents and lifecycle

    func handleBecameActive() {
        reloadJournalFromDisk()
        defaults.set(app.selectedHole, forKey: Self.currentHoleKey)
        guard let action = IntentBridge.takePending() else { return }
        switch action {
        case .startRound:
            startRound(course: profile.homeCourse ?? app.selectedCourse)
        case .askDistance:
            selectedTab = .play
            Task { [weak self] in
                guard let self else { return }
                let reply = await self.measureDistance()
                self.voice.present(reply: reply)
            }
        }
    }
}
