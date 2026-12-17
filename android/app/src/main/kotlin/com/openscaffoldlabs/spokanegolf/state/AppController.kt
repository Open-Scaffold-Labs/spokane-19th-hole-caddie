package com.openscaffoldlabs.spokanegolf.state

import com.openscaffoldlabs.spokanegolf.core.BagEntry
import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.CompetitionMode
import com.openscaffoldlabs.spokanegolf.core.DefaultBag
import com.openscaffoldlabs.spokanegolf.core.GameConfig
import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.OutingCode
import com.openscaffoldlabs.spokanegolf.core.Scoring
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourseAllowlist
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourses
import com.openscaffoldlabs.spokanegolf.core.api.ApiBaseUrl
import com.openscaffoldlabs.spokanegolf.core.api.ApiException
import com.openscaffoldlabs.spokanegolf.core.api.LoginRequest
import com.openscaffoldlabs.spokanegolf.core.api.OutboxStore
import com.openscaffoldlabs.spokanegolf.core.api.OutingView
import com.openscaffoldlabs.spokanegolf.core.api.Profile
import com.openscaffoldlabs.spokanegolf.core.api.RegisterRequest
import com.openscaffoldlabs.spokanegolf.core.api.SpokaneApiClient
import com.openscaffoldlabs.spokanegolf.core.api.SyncCoordinator
import com.openscaffoldlabs.spokanegolf.core.api.TokenStore
import com.openscaffoldlabs.spokanegolf.core.journal.ShotJournal
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupField
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupValues
import com.openscaffoldlabs.spokanegolf.core.voice.OnboardingIntake
import com.openscaffoldlabs.spokanegolf.voice.JournalCommit
import com.openscaffoldlabs.spokanegolf.voice.ScoreResult
import com.openscaffoldlabs.spokanegolf.voice.VoiceCaddieController
import com.openscaffoldlabs.spokanegolf.data.Account
import com.openscaffoldlabs.spokanegolf.data.LocalOuting
import com.openscaffoldlabs.spokanegolf.data.LocalPlayer
import com.openscaffoldlabs.spokanegolf.data.LocalProfile
import com.openscaffoldlabs.spokanegolf.data.MemoryValueStore
import com.openscaffoldlabs.spokanegolf.data.RoundState
import com.openscaffoldlabs.spokanegolf.data.Settings
import com.openscaffoldlabs.spokanegolf.data.SharedOutingState
import com.openscaffoldlabs.spokanegolf.data.ValueStore
import com.openscaffoldlabs.spokanegolf.data.WolfPick
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/** Everything the screens read. Persisted pieces are saved by [AppController] whenever they change. */
data class AppState(
    val settings: Settings = Settings(),
    val profile: LocalProfile = LocalProfile(),
    val account: Account? = null,
    val round: RoundState = RoundState(),
    val localOuting: LocalOuting? = null,
    val shared: SharedOutingState? = null,
    /** Shots, notes and voice-logged scores for the round on the Play tab. Cleared when a new round starts. */
    val journal: ShotJournal = ShotJournal(),
    /** A plain sentence about the last thing that went wrong or right, shown once. */
    val notice: String? = null,
    /** Scores waiting to send to the server this phone is set to use. */
    val pendingScores: Int = 0,
    /** Scores waiting for a different server (or of unknown origin): kept, never sent to the current one. */
    val heldScores: Int = 0,
    /** Sign-outs waiting for a different server to be reachable: kept, never sent to the current one. */
    val heldSignOuts: Int = 0,
    /** Set when the saved score queue could not be read; says plainly what was kept. */
    val storageProblem: String? = null,
    val busy: Boolean = false,
) {
    val isOnline: Boolean get() = ApiBaseUrl.normalized(settings.apiBaseUrl) != null
    val signedIn: Boolean get() = account != null

    /**
     * True for a brand new phone: setup was never finished or skipped and nothing about the golfer is saved yet. A phone
     * that already has a name, pass ID or handicap range is never sent to setup.
     */
    val needsInitialSetup: Boolean
        get() = !settings.initialSetupDone && profile.name.isBlank() && profile.coursePassID == null && profile.handicapRange == null

    /** The outing the 19th Hole tab shows: the shared one when joined, else the phone-only card. */
    val display: OutingDisplay?
        get() = shared?.view?.let { OutingDisplays.fromShared(it) } ?: localOuting?.let { OutingDisplays.fromLocal(it) }

    val roundInProgress: Boolean get() = round.scores.isNotEmpty() || localOuting != null || shared != null

    private val sharedActive: Boolean get() = shared != null && signedIn

    /** True when the Play card is for a different course than the shared outing, so its scores are never sent to the outing. */
    val sharedCourseMismatch: Boolean get() = sharedActive && shared?.view?.outing?.courseSlug != round.courseSlug

    /** True when the server already holds a score for the hole (the signed-in golfer's unless [golferId] says whose). It can still be cleared (a tombstone on the record) via [AppController.clearSharedScore]. */
    fun sharedScoreSent(hole: Int, golferId: String? = null): Boolean {
        val id = golferId ?: account?.golferId ?: return false
        return sharedActive && shared?.view?.scores.orEmpty().any { it.golferId == id && it.hole == hole }
    }

    /**
     * Who this phone may score for in the shared outing, while it is open: your own card, or anyone's when you
     * started the outing — the same rule the web client and the iPhone app show, and the server enforces.
     */
    fun canEditSharedScore(golferId: String): Boolean {
        val view = shared?.view ?: return false
        val me = account?.golferId ?: return false
        return signedIn && !view.outing.isFinal && (golferId == me || view.outing.createdByGolferId == me)
    }

    /**
     * Why this golfer cannot change the shared outing's games right now, in plain words, or null when they can: the
     * outing's creator, while it is open and before the first score locks the games. Null for a phone-only scorecard.
     */
    val sharedGamesEditBlock: String?
        get() {
            val view = shared?.view ?: return null
            if (!signedIn) return "Sign in to change the games."
            if (view.outing.isFinal) return "The outing is finished, so its games are settled."
            if (view.outing.createdByGolferId != account?.golferId) return "Only the person who started the outing can set its games. Everyone sees the same terms."
            if (view.outing.gamesLocked) return "The games locked when the first score was posted. Everyone is playing the terms shown here."
            return null
        }
}

/** The stores and services the controller needs, so tests can use in-memory ones. */
class AppDependencies(
    val settings: ValueStore<Settings>,
    val profile: ValueStore<LocalProfile>,
    val account: ValueStore<Account?>,
    val round: ValueStore<RoundState>,
    val local: ValueStore<LocalOuting?>,
    val shared: ValueStore<SharedOutingState?>,
    val tokens: TokenStore,
    val outbox: OutboxStore,
    val clientFor: (baseUrl: String, tokens: TokenStore) -> SpokaneApiClient,
    val clock: () -> Long = System::currentTimeMillis,
    val journal: ValueStore<ShotJournal> = MemoryValueStore(ShotJournal()),
)

/**
 * The app's logic with no Android types in it. Calls that touch the network block, so the view model runs them on a
 * background dispatcher. Nothing here throws to the screen: failures become a plain [AppState.notice].
 */
class AppController(private val deps: AppDependencies) {
    private val _state = MutableStateFlow(AppState())
    val state: StateFlow<AppState> = _state.asStateFlow()

    private var client: SpokaneApiClient? = null
    @Volatile private var sync: SyncCoordinator? = null
    private var builtFor: String? = null

    /**
     * Held while the server address changes and while a finished send is checked and applied, so the check "is this still
     * the current server" and the saving of that send's view can never be split by an address change.
     */
    private val serverLane = Any()

    init {
        val settings = deps.settings.load()
        _state.value = AppState(
            settings = settings,
            profile = deps.profile.load(),
            account = deps.account.load().takeIf { deps.tokens.session() != null },
            round = deps.round.load().sanitized(),
            localOuting = deps.local.load(),
            shared = deps.shared.load(),
            journal = deps.journal.load(),
        )
        rebuildClient()
        sync?.storageProblem?.let { notice(it) }
        // The app may have died after saving a view and before forgetting the deliveries it proves.
        _state.value.shared?.view?.let { sync?.settleDelivered(it) }
    }

    private fun RoundState.sanitized(): RoundState {
        val course = SpokaneCourses.bySlug(courseSlug) ?: return RoundState()
        return copy(
            tee = if (tee in course.teeNames) tee else course.teeNames.first(),
            hole = hole.coerceIn(Scoring.HOLES),
            scores = scores.filter { it.key in Scoring.HOLES && it.value in Scoring.STROKES },
        )
    }

    private fun rebuildClient() {
        val base = ApiBaseUrl.normalized(_state.value.settings.apiBaseUrl)
        if (base == builtFor && (client != null || base == null)) return
        builtFor = base
        client = base?.let { deps.clientFor(it, deps.tokens) }
        sync = SyncCoordinator(client, deps.outbox, deps.clock)
        refreshCounts()
    }

    private fun refreshCounts() {
        val coordinator = sync
        _state.update {
            it.copy(
                pendingScores = coordinator?.pendingHere ?: 0,
                heldScores = coordinator?.heldElsewhere ?: 0,
                heldSignOuts = client?.heldRevocationCount() ?: deps.tokens.pendingRevocations().size,
                storageProblem = coordinator?.storageProblem,
            )
        }
    }

    private fun notice(message: String?) = _state.update { it.copy(notice = message) }

    fun dismissNotice() = notice(null)

    private inline fun <T> guarded(block: () -> T): T? = try {
        block()
    } catch (e: ApiException) {
        notice(e.message)
        null
    } catch (e: IllegalArgumentException) {
        notice(e.message ?: "That did not work. Check it and try again.")
        null
    } catch (e: Exception) {
        notice("Something went wrong. Try again in a moment.")
        null
    }

    // ---- Settings --------------------------------------------------------------------------------------------------

    /** Returns null when saved, otherwise the plain reason it was refused. */
    fun setApiBaseUrl(raw: String): String? = when (val result = ApiBaseUrl.validate(raw)) {
        is ApiBaseUrl.Result.Invalid -> result.message
        ApiBaseUrl.Result.Offline -> { applyBaseUrl(""); null }
        is ApiBaseUrl.Result.Valid -> { applyBaseUrl(result.url); null }
    }

    private fun applyBaseUrl(url: String) = synchronized(serverLane) {
        val changed = _state.value.settings.apiBaseUrl != url
        update(settings = _state.value.settings.copy(apiBaseUrl = url))
        if (changed) {
            // A session belongs to one server. Moving to another address (or offline) forgets it on this phone. The old
            // server's sign-out is kept for that server only (no network call) and is never sent to the new address.
            client?.forgetSession() ?: deps.tokens.clear()
            deps.account.save(null)
            deps.shared.save(null)
            _state.update { it.copy(account = null, shared = null) }
        }
        rebuildClient()
    }

    fun requestCompetitionMode(on: Boolean): Boolean {
        val current = _state.value
        if (!on && CompetitionMode.needsConfirmToTurnOff(current.settings.competitionMode, current.roundInProgress)) return false
        setCompetitionMode(on)
        return true
    }

    /**
     * Called right after Competition Mode turns on, from any path (Play, Profile or the voice command), so the Swing
     * Coach can drop a running or imported clip even while the Swing tab is not on screen. Set by [AppViewModel].
     */
    var onCompetitionModeTurnedOn: (() -> Unit)? = null

    fun setCompetitionMode(on: Boolean) {
        val wasOn = _state.value.settings.competitionMode
        update(settings = _state.value.settings.copy(competitionMode = on))
        if (on && !wasOn) onCompetitionModeTurnedOn?.invoke()
    }

    fun setHeySpokane(on: Boolean) = update(settings = _state.value.settings.copy(heySpokaneEnabled = on))

    fun setSpeakOnPhoneSpeaker(on: Boolean) = update(settings = _state.value.settings.copy(speakOnPhoneSpeaker = on))

    fun setHomeCourse(slug: String?) {
        if (slug != null && !SpokaneCourseAllowlist.isAllowed(slug)) return
        update(settings = _state.value.settings.copy(homeCourse = slug))
        pushProfileQuietly()
    }

    private fun update(
        settings: Settings? = null,
        profile: LocalProfile? = null,
        round: RoundState? = null,
    ) {
        _state.update { it.copy(settings = settings ?: it.settings, profile = profile ?: it.profile, round = round ?: it.round) }
        // A failed save must not crash the app: the change stays on screen and the golfer is told plainly.
        var failed = false
        settings?.let { v -> runCatching { deps.settings.save(v) }.onFailure { failed = true } }
        profile?.let { v -> runCatching { deps.profile.save(v) }.onFailure { failed = true } }
        round?.let { v -> runCatching { deps.round.save(v) }.onFailure { failed = true } }
        if (failed) notice(SAVE_FAILED_MESSAGE)
    }

    // ---- Round (Play tab) ------------------------------------------------------------------------------------------

    /** Bumped whenever the round is replaced (new round or another course), so a late voice write can tell it is stale. */
    @Volatile var roundGeneration: Long = 0L
        private set

    fun selectCourse(slug: String) {
        val course = SpokaneCourses.bySlug(slug) ?: return notice(SpokaneCourseAllowlist.NOT_ALLOWED_MESSAGE)
        val round = _state.value.round
        if (round.courseSlug == slug) return
        roundGeneration += 1
        update(round = RoundState(courseSlug = slug, tee = course.teeNames.first()))
        clearJournal()
    }

    fun selectTee(tee: String) {
        val course = SpokaneCourses.require(_state.value.round.courseSlug)
        if (tee in course.teeNames) update(round = _state.value.round.copy(tee = tee))
    }

    fun selectHole(hole: Int) {
        if (hole in Scoring.HOLES) update(round = _state.value.round.copy(hole = hole))
    }

    fun newRound() {
        roundGeneration += 1
        update(round = _state.value.round.copy(hole = 1, scores = emptyMap()))
        clearJournal()
    }

    // ---- Shot journal (Voice Caddie) -------------------------------------------------------------------------------

    /**
     * Puts the new journal in the state at once, so the next voice command sees it, without touching the disk. The caller
     * then runs [persistJournal] on the local lane.
     */
    fun stageJournal(journal: ShotJournal) = _state.update { it.copy(journal = journal) }

    /**
     * Applies [edit] to the journal and saves it, but only while the round is still [issuedIn]. Meant to run on the local
     * lane, the same one that replaces the round, so the check, the edit and the save cannot be split by a round change.
     */
    fun commitJournalIn(issuedIn: Long, edit: (ShotJournal) -> ShotJournal?): JournalCommit {
        if (roundGeneration != issuedIn) return JournalCommit.STALE
        val next = edit(_state.value.journal) ?: return JournalCommit.NOTHING
        stageJournal(next)
        persistJournal()
        return JournalCommit.SAVED
    }

    fun persistJournal() {
        try {
            deps.journal.save(_state.value.journal)
        } catch (e: Exception) {
            notice("Your shot log could not be saved on this phone.")
        }
    }

    private fun clearJournal() {
        stageJournal(ShotJournal())
        persistJournal()
    }

    /** Setup was finished or skipped: it is not offered again on its own. */
    fun markInitialSetupDone() {
        if (!_state.value.settings.initialSetupDone) update(settings = _state.value.settings.copy(initialSetupDone = true))
    }

    /**
     * Saves what first-run setup captured, by voice or by hand, and marks setup done. Only answered fields change. The
     * handicap, driver, miss and home course go through the same path a spoken setup sentence uses, so a distance the golfer
     * set themselves is never overwritten.
     */
    fun applyInitialSetup(values: VoiceSetupValues) {
        val before = _state.value.profile
        var profile = before
        values.name?.trim()?.takeIf { it.isNotEmpty() }?.let { profile = profile.copy(name = it.take(40)) }
        val pass = values.coursePassID
        if (pass != null) {
            profile = profile.copy(coursePassID = pass.trim().take(24).ifEmpty { null })
        } else if (VoiceSetupField.PASS_ID in values.skipped) {
            profile = profile.copy(coursePassID = null)
        }
        values.favoriteGames?.let { profile = profile.copy(favoriteGames = it) }
        if (profile != before) update(profile = profile)
        applyVoiceIntake(
            OnboardingIntake(
                handicapRange = values.handicap?.range,
                course = values.homeCourse?.let { SpokaneCourses.bySlug(it) },
                driverYards = values.driverYards,
                typicalMiss = values.typicalMiss,
            ),
        )
        markInitialSetupDone()
        pushProfileQuietly()
    }

    fun markVoiceIntroSeen() {
        if (!_state.value.settings.voiceIntroSeen) update(settings = _state.value.settings.copy(voiceIntroSeen = true))
    }

    /**
     * Applies what a spoken setup sentence told us. Only the parts that were heard change: handicap range, home course,
     * typical miss, and the bag when a driver distance (or a new range) was heard. The bag keeps every club distance the
     * golfer set themselves; only the driver (when heard) and estimated carries change. Returns a plain sentence saying
     * what happened to the bag, or null when the bag was not touched.
     */
    fun applyVoiceIntake(intake: OnboardingIntake): String? {
        val before = _state.value.profile
        var profile = before
        intake.handicapRange?.let { profile = profile.copy(handicapRange = it) }
        intake.typicalMiss?.let { profile = profile.copy(typicalMiss = it) }
        // A driver distance with no range yet builds the bag on the range the My Bag screen starts from.
        val range = profile.handicapRange ?: DEFAULT_ASSUMED_RANGE.takeIf { intake.driverYards != null }
        val assumedRange = profile.handicapRange == null && range != null
        // A new range alone refreshes the estimates only around a driver distance the golfer typed or said before.
        val enteredDriver = before.bag.firstOrNull { it.club == Club.DRIVER }?.takeIf { !it.isEstimate }?.carryYards
        val driver = intake.driverYards ?: enteredDriver.takeIf { intake.handicapRange != null }
        var bagNote: String? = null
        if (range != null && driver != null) {
            val merged = DefaultBag.merge(before.bag, range, driver.coerceIn(DefaultBag.DRIVER_RANGE), driverHeard = intake.driverYards != null)
            profile = profile.copy(bag = merged.bag)
            val own = merged.keptOwn
            val kept = when (own) { 0 -> ""; 1 -> " Your own distance for 1 club was kept."; else -> " Your own distances for $own clubs were kept." }
            bagNote = (if (intake.driverYards != null) "Driver set to ${driver.coerceIn(DefaultBag.DRIVER_RANGE)} yards, other estimates updated" +
                (if (assumedRange) " for the ${range!!.displayName} range until you set your handicap." else ".") else "Estimated distances updated for your new range.") + kept
        }
        if (profile != before) update(profile = profile)
        intake.course?.let { setHomeCourse(it.slug) }
        if (profile != before) pushProfileQuietly()
        return bagNote
    }

    /**
     * Saves the golfer's own score on this phone, in the phone-only card too, and queues it when in a shared outing
     * played on the same course as this card. A card for another course is kept on the phone only. Clearing a score the
     * group already has goes through [clearSharedScore] instead (a tombstone on the server's record, behind a
     * confirmation), so this clear is refused with a pointer to it; a clear of a score that is still waiting to send
     * cancels that waiting write. A score that is being sent right now counts as sent: the clear is refused, so the
     * card never shows a hole as cleared while the group has it.
     */
    fun setOwnScore(hole: Int, strokes: Int?) {
        changeOwnScore(hole, strokes)
    }

    /**
     * Scores another player's card in the shared outing — only the person who started the outing can (the rule
     * [AppState.canEditSharedScore] states and the server enforces). Queued exactly like the golfer's own scores and
     * sent on the next flush; the card on screen is the server's view, so the score shows once the server has it.
     * Scoring yourself goes through [setOwnScore], which also keeps this phone's cards.
     */
    fun setSharedScore(golferId: String, hole: Int, strokes: Int) {
        val before = _state.value
        if (!before.canEditSharedScore(golferId) || hole !in Scoring.HOLES || strokes !in Scoring.STROKES) return
        if (golferId == before.account?.golferId) return setOwnScore(hole, strokes)
        val shared = before.shared ?: return
        if (before.sharedCourseMismatch) return notice(courseMismatchMessage(shared))
        guarded {
            sync?.enqueue(shared.code, hole, strokes, golferId)
            refreshCounts()
        }
    }

    /**
     * A voice score write: applies only when the round is still the one the command was issued in. Otherwise nothing is
     * written and the reply says so, so a late write never lands in a new round or on another course.
     */
    fun changeOwnScoreIn(issuedInGeneration: Long, hole: Int, strokes: Int?): ScoreResult {
        if (issuedInGeneration != roundGeneration) return ScoreResult(false, null, VoiceCaddieController.ROUND_CHANGED)
        return changeOwnScore(hole, strokes)
    }

    /** Same as [setOwnScore], and says whether the change applied and which committed score it replaced. */
    fun changeOwnScore(hole: Int, strokes: Int?): ScoreResult {
        if (hole !in Scoring.HOLES || (strokes != null && strokes !in Scoring.STROKES)) return ScoreResult(false, null, "That score looks off.")
        val before = _state.value
        val previous = before.round.scores[hole]
        if (strokes == null && !before.sharedCourseMismatch && before.sharedScoreSent(hole)) {
            notice(SHARED_SCORE_CLEAR_MESSAGE)
            return ScoreResult(false, previous, SHARED_SCORE_CLEAR_MESSAGE)
        }
        // Cancel the waiting write first, so the card is only cleared once the score can no longer reach the server.
        if (strokes == null && before.shared != null && before.signedIn && !before.sharedCourseMismatch) {
            when (cancelQueuedScore(before.shared.code, hole)) {
                SyncCoordinator.CancelResult.ALREADY_SENT -> {
                    notice(SHARED_SCORE_STAYS_MESSAGE)
                    return ScoreResult(false, previous, SHARED_SCORE_STAYS_MESSAGE)
                }
                // The waiting write could not be cancelled, so the card is left as it is; the notice says why.
                null -> return ScoreResult(false, previous, _state.value.notice ?: CLEAR_NOT_POSSIBLE_NOW)
                else -> Unit
            }
        }
        // Crash safety: a score meant for the group is written to the outbox BEFORE the card is saved. If the process dies
        // between the two, the score is still queued and goes out on the next flush; the card merely lacks it, which the
        // golfer can see and re-enter. The other order would leave a score on the phone that nothing would ever send.
        val sharing = before.shared != null && before.signedIn
        if (strokes != null && sharing) {
            if (before.sharedCourseMismatch) notice(courseMismatchMessage(before.shared!!)) else queueScore(before.shared!!.code, hole, strokes)
        }
        val round = before.round
        update(round = round.copy(scores = if (strokes == null) round.scores - hole else round.scores + (hole to strokes)))
        _state.value.localOuting?.let { local ->
            val mine = local.scores[LocalOuting.YOU].orEmpty()
            saveLocal(local.copy(scores = local.scores + (LocalOuting.YOU to (if (strokes == null) mine - hole else mine + (hole to strokes)))))
        }
        return ScoreResult(true, previous)
    }

    private fun courseMismatchMessage(shared: SharedOutingState): String {
        val outingCourse = shared.view?.outing?.courseName ?: "another course"
        val cardCourse = SpokaneCourses.bySlug(_state.value.round.courseSlug)?.displayName ?: "this course"
        return "Your shared outing is at $outingCourse, but this card is for $cardCourse. Scores on this card stay on this phone and are not sent to the outing."
    }

    /** Null when it could not be done (the notice says why); [SyncCoordinator.CancelResult.NOTHING_WAITING] when there is no sharing to cancel. */
    private fun cancelQueuedScore(code: String, hole: Int, golferId: String? = null): SyncCoordinator.CancelResult? {
        val coordinator = sync ?: return SyncCoordinator.CancelResult.NOTHING_WAITING
        return guarded {
            coordinator.cancelQueued(code, hole, golferId).also { refreshCounts() }
        }
    }

    /** Saves the score in the outbox only. The caller then runs [flushPending] off the main thread. */
    private fun queueScore(code: String, hole: Int, strokes: Int) {
        val coordinator = sync ?: return
        guarded {
            coordinator.enqueue(code, hole, strokes)
            refreshCounts()
        }
    }

    private fun afterSync(report: SyncCoordinator.Report, from: SyncCoordinator) = synchronized(serverLane) {
        // The address changed while this send ran: its outing view and refusals belong to the old server. Drop them.
        if (sync !== from) {
            refreshCounts()
            return@synchronized
        }
        report.latestView?.let { view -> saveShared(SharedOutingState(view.outing.code, view)) }
        _state.update { it.copy(notice = report.dropped.firstOrNull()?.message ?: it.notice) }
        refreshCounts()
    }

    /** Sends anything waiting. Safe to call often; it backs off by itself while offline. */
    fun flushPending() {
        val coordinator = sync ?: return
        guarded { afterSync(coordinator.flush(), coordinator) }
    }

    // ---- Account ---------------------------------------------------------------------------------------------------

    fun signIn(email: String, password: String): Boolean = guarded {
        val api = requireClient()
        api.login(LoginRequest(email.trim(), password))
        finishSignIn(api)
        true
    } ?: false

    fun createAccount(email: String, password: String, name: String, coursePassId: String): Boolean = guarded {
        val api = requireClient()
        api.register(RegisterRequest(email.trim(), password, name.trim(), coursePassId.trim().ifEmpty { null }))
        finishSignIn(api)
        true
    } ?: false

    private fun finishSignIn(api: SpokaneApiClient) {
        val me = api.me()
        val account = Account(me.golferId, me.tenantId, me.email, me.name)
        deps.account.save(account)
        _state.update { it.copy(account = account, notice = "Signed in as ${me.name}.") }
        // The server profile (bag, home course) wins on a fresh sign in; fall back to what is on the phone.
        runCatching { api.profile() }.getOrNull()?.let { remote ->
            val local = _state.value.profile
            update(
                profile = local.copy(
                    name = remote.name,
                    coursePassID = remote.coursePassID,
                    handicapRange = remote.handicapRange ?: local.handicapRange,
                    bag = remote.bag.ifEmpty { local.bag },
                ),
                settings = _state.value.settings.copy(homeCourse = remote.homeCourse ?: _state.value.settings.homeCourse),
            )
            if (remote.bag.isEmpty()) pushProfileQuietly()
        }
        flushPending()
    }

    fun signOut() {
        val report = sync?.signOut()
        deps.account.save(null)
        deps.shared.save(null)
        _state.update { it.copy(account = null, shared = null) }
        refreshCounts()
        notice(
            when {
                report == null -> "Signed out."
                !report.revocationSaved -> "Signed out on this phone. The server could not be told, and the retry could not be saved; the old sign-in remains valid until it expires."
                report.discardedScores > 0 -> "Signed out. ${report.discardedScores} unsent scores from this account were discarded."
                !report.serverRevoked -> "Signed out on this phone. The server will be told when you are back online."
                else -> "Signed out."
            },
        )
    }

    private fun requireClient(): SpokaneApiClient = client ?: throw ApiException.NotConfigured()

    // ---- Profile and bag -------------------------------------------------------------------------------------------

    fun saveProfileDetails(name: String, coursePassId: String, handicap: HandicapRange?) {
        val cleanName = name.trim().take(40)
        update(
            profile = _state.value.profile.copy(
                name = cleanName,
                coursePassID = coursePassId.trim().take(24).ifEmpty { null },
                handicapRange = handicap,
            ),
        )
        pushProfileQuietly()
    }

    /** Returns the plain reason when the carry is refused, otherwise null. A putter has no carry. */
    fun setCarry(club: Club, typed: String): String? {
        if (club.isPutter) return "A putter has no carry distance."
        val yards = typed.trim().toIntOrNull()
        if (typed.isNotBlank() && (yards == null || yards !in BagEntry.CARRY_RANGE)) return "A carry distance must be from 1 to 400 yards."
        val bag = _state.value.profile.bag.map {
            if (it.club == club) it.copy(carryYards = yards, isEstimate = false) else it
        }
        update(profile = _state.value.profile.copy(bag = bag))
        return null
    }

    fun addClub(club: Club) {
        val bag = _state.value.profile.bag
        if (bag.any { it.club == club }) return
        update(profile = _state.value.profile.copy(bag = (bag + BagEntry(club)).sortedBy { it.club.bagOrder }))
    }

    fun removeClub(club: Club) = update(profile = _state.value.profile.copy(bag = _state.value.profile.bag.filter { it.club != club }))

    fun resetBag(range: HandicapRange, driverYards: Int) =
        update(profile = _state.value.profile.copy(handicapRange = range, bag = DefaultBag.bag(range, driverYards, driverEntered = true)))

    /** Saves the bag to the server when signed in. Always saved on the phone first. */
    fun syncBag(): Boolean {
        if (!_state.value.signedIn) { notice("Your bag is saved on this phone. Sign in to keep it on your account."); return false }
        return pushProfile(announce = true)
    }

    private fun pushProfileQuietly() {
        if (_state.value.signedIn && client != null) pushProfile(announce = false)
    }

    private fun pushProfile(announce: Boolean): Boolean = guarded {
        val api = requireClient()
        val s = _state.value
        val name = s.profile.name.ifBlank { s.account?.name ?: "Golfer" }
        api.saveProfile(Profile(name, s.profile.coursePassID, s.profile.handicapRange, s.settings.homeCourse, s.profile.bag))
        if (announce) notice("Bag saved to your account.")
        true
    } ?: false

    // ---- Shared outings --------------------------------------------------------------------------------------------

    fun createSharedOuting(courseSlug: String) {
        if (!SpokaneCourseAllowlist.isAllowed(courseSlug)) return notice(SpokaneCourseAllowlist.NOT_ALLOWED_MESSAGE)
        guarded {
            val view = requireSignedInClient().createOuting(courseSlug)
            saveShared(SharedOutingState(view.outing.code, view))
            notice("Outing ${OutingCode.parse(view.outing.code)?.display} is open. Share the code with your group.")
        }
    }

    fun joinSharedOuting(typed: String) {
        val code = OutingCode.normalizeForServer(typed) ?: return notice("Outing codes are 6 letters and numbers, like ABC-234.")
        guarded {
            val view = requireSignedInClient().join(OutingCode.parse(code)!!)
            saveShared(SharedOutingState(view.outing.code, view))
            // Bring the golfer's own scores over so the group sees the round so far.
            if (view.outing.courseSlug == _state.value.round.courseSlug) {
                _state.value.round.scores.forEach { (hole, strokes) -> queueScore(view.outing.code, hole, strokes) }
                flushPending()
            }
        }
    }

    fun refreshShared() {
        val shared = _state.value.shared ?: return
        if (!_state.value.signedIn) return
        flushPending()
        guarded {
            val view = requireClient().outing(OutingCode.parse(shared.code)!!)
            saveShared(SharedOutingState(view.outing.code, view))
        }
    }

    /**
     * Saves games for the shared outing. [games] must already be validated (see [com.openscaffoldlabs.spokanegolf.core.Money]).
     * Only the outing's creator can save, and only before the first score locks the games; the view's gamesVersion goes
     * along so a save based on stale terms is refused (409 `games_changed`) instead of silently overwriting.
     */
    fun saveSharedGames(games: List<GameConfig>) {
        val shared = _state.value.shared ?: return
        _state.value.sharedGamesEditBlock?.let { notice(it); return }
        // The server requires the version the save is based on; without one (a view from an older server) read the outing again first.
        val baseVersion = shared.view?.gamesVersion
        if (baseVersion == null) {
            notice("These games need a refresh before they can be saved. Try again in a moment.")
            refreshShared()
            return
        }
        guarded {
            val view = requireSignedInClient().putGames(OutingCode.parse(shared.code)!!, games, baseVersion = baseVersion)
            saveShared(SharedOutingState(view.outing.code, view))
        }
    }

    /**
     * Clears a score the group already has: the server tombstones it (the clear stays on the outing's record), the
     * leaderboard and the tab stop counting it, and re-entering the hole restores it. The card is cleared only after
     * the server confirms, so the card and the group never disagree; a waiting write for the same hole is cancelled
     * first so it cannot re-post after the clear. With [golferId] the outing's creator clears another player's score
     * (the same rule the server enforces); only the golfer's own clear touches this phone's cards.
     */
    fun clearSharedScore(hole: Int, golferId: String? = null) {
        val before = _state.value
        val shared = before.shared ?: return
        val target = golferId ?: before.account?.golferId ?: return
        if (hole !in Scoring.HOLES || !before.canEditSharedScore(target) || before.sharedCourseMismatch || !before.sharedScoreSent(hole, target)) return
        when (cancelQueuedScore(shared.code, hole, golferId)) {
            // The waiting write could not be cancelled, so the score is left as it is; the notice says why.
            null -> return
            // ALREADY_SENT is fine here: the server-side clear below covers exactly what the server has.
            else -> Unit
        }
        guarded {
            val view = requireSignedInClient().clearScore(OutingCode.parse(shared.code)!!, hole, golferId)
            saveShared(SharedOutingState(view.outing.code, view))
            // The delivered record's job (refusing a clear of a score the group has) is done: the clear just happened.
            sync?.forgetDelivered(shared.code, hole, golferId)
            if (golferId == null || golferId == before.account?.golferId) {
                update(round = _state.value.round.copy(scores = _state.value.round.scores - hole))
                _state.value.localOuting?.let { local ->
                    val mine = local.scores[LocalOuting.YOU].orEmpty()
                    saveLocal(local.copy(scores = local.scores + (LocalOuting.YOU to (mine - hole))))
                }
            }
            notice(SHARED_SCORE_CLEARED_MESSAGE)
        }
    }

    fun finishSharedOuting(voidUnfinished: Boolean) {
        val shared = _state.value.shared ?: return
        guarded {
            val code = OutingCode.parse(shared.code)!!
            val voidKinds = if (voidUnfinished) {
                shared.view?.settlement?.games?.filter { it.status.name != "SETTLED" }?.map { it.gameKind }.orEmpty()
            } else {
                emptyList()
            }
            val view = requireSignedInClient().finalize(code, voidKinds)
            saveShared(SharedOutingState(view.outing.code, view))
            notice("The outing is finished. The tab below is final.")
        }
    }

    /** Stops showing the shared outing on this phone. Nothing is deleted on the server. */
    fun leaveSharedOuting() = saveShared(null)

    private fun requireSignedInClient(): SpokaneApiClient {
        val api = requireClient()
        if (!api.isSignedIn) throw ApiException.NotSignedIn()
        return api
    }

    private fun saveShared(value: SharedOutingState?) {
        deps.shared.save(value)
        _state.update { it.copy(shared = value) }
        // Only after the view is saved: until then the outbox keeps the record that stops a clear of a delivered score.
        value?.view?.let { sync?.settleDelivered(it) }
    }

    // ---- Phone-only scorecard --------------------------------------------------------------------------------------

    fun startLocalOuting(courseSlug: String, otherNames: List<String>) {
        if (!SpokaneCourseAllowlist.isAllowed(courseSlug)) return notice(SpokaneCourseAllowlist.NOT_ALLOWED_MESSAGE)
        val me = _state.value.profile.name.ifBlank { _state.value.account?.name ?: "You" }
        val others = otherNames.map { it.trim().take(40) }.filter { it.isNotEmpty() }.take(LocalOuting.MAX_PLAYERS - 1)
        val players = listOf(LocalPlayer(LocalOuting.YOU, me)) + others.mapIndexed { i, n -> LocalPlayer("p${i + 2}", n) }
        val mine = _state.value.round.takeIf { it.courseSlug == courseSlug }?.scores.orEmpty()
        saveLocal(LocalOuting(courseSlug, players, scores = mapOf(LocalOuting.YOU to mine)))
    }

    fun addLocalPlayer(name: String) {
        val local = _state.value.localOuting ?: return
        val clean = name.trim().take(40)
        if (clean.isEmpty() || local.players.size >= LocalOuting.MAX_PLAYERS) return
        val nextId = "p${(local.players.mapNotNull { it.id.removePrefix("p").toIntOrNull() }.maxOrNull() ?: 1) + 1}"
        saveLocal(local.copy(players = local.players + LocalPlayer(nextId, clean)))
    }

    fun removeLocalPlayer(id: String) {
        val local = _state.value.localOuting ?: return
        if (id == LocalOuting.YOU) return
        saveLocal(local.copy(players = local.players.filter { it.id != id }, scores = local.scores - id))
    }

    fun setLocalScore(playerId: String, hole: Int, strokes: Int?) {
        val local = _state.value.localOuting ?: return
        if (playerId == LocalOuting.YOU) return setOwnScore(hole, strokes)
        if (local.players.none { it.id == playerId } || hole !in Scoring.HOLES || (strokes != null && strokes !in Scoring.STROKES)) return
        val mine = local.scores[playerId].orEmpty()
        saveLocal(local.copy(scores = local.scores + (playerId to (if (strokes == null) mine - hole else mine + (hole to strokes)))))
    }

    fun saveLocalGames(games: List<GameConfig>) {
        val local = _state.value.localOuting ?: return
        saveLocal(local.copy(games = games))
    }

    fun setWolfPick(hole: Int, pick: WolfPick?) {
        val local = _state.value.localOuting ?: return
        if (hole !in Scoring.HOLES) return
        saveLocal(local.copy(wolfPicks = if (pick == null) local.wolfPicks - hole else local.wolfPicks + (hole to pick)))
    }

    fun endLocalOuting() = saveLocal(null)

    private fun saveLocal(value: LocalOuting?) {
        deps.local.save(value)
        _state.update { it.copy(localOuting = value) }
    }

    fun gameKindsInOrder(): List<GameKind> = GameKind.entries

    companion object {
        /** The range assumed for a spoken driver distance when no handicap range is known; the same one My Bag starts from. */
        private val DEFAULT_ASSUMED_RANGE = HandicapRange.ELEVEN_TO_FIFTEEN
        const val CLEAR_NOT_POSSIBLE_NOW = "That score could not be cleared right now, so it is left as it is. Try again in a moment."
        const val SAVE_FAILED_MESSAGE =
            "That change could not be saved on this phone. It shows on screen now, but it may be gone after you close the app. Try again in a moment."

        /** A clear while the score is on the wire (or its answer was lost): the group may already have it, so it stays. */
        const val SHARED_SCORE_STAYS_MESSAGE =
            "That score is on its way to your group, so it stays for now. Once it shows in the outing it can be cleared; the group keeps a record of the clear."

        /** A voice or programmatic clear of a score the group already has: point at the explicit, confirmed clear. */
        const val SHARED_SCORE_CLEAR_MESSAGE =
            "This score is already shared with your group. On the Play tab, \"Clear shared score\" removes it; the clear is recorded in the outing's score history."

        const val SHARED_SCORE_CLEARED_MESSAGE =
            "Score cleared. It no longer counts, the clear is recorded in the outing's score history, and re-entering the hole brings the score back."
    }
}
