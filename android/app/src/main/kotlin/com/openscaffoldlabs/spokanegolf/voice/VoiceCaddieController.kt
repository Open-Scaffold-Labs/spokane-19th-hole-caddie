package com.openscaffoldlabs.spokanegolf.voice

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.Scoring
import com.openscaffoldlabs.spokanegolf.core.journal.JournalKind
import com.openscaffoldlabs.spokanegolf.core.journal.ShotJournal
import com.openscaffoldlabs.spokanegolf.core.voice.OnboardingIntake
import com.openscaffoldlabs.spokanegolf.core.voice.DistanceReading
import com.openscaffoldlabs.spokanegolf.core.voice.GateDecision
import com.openscaffoldlabs.spokanegolf.core.voice.ParseOutcome
import com.openscaffoldlabs.spokanegolf.core.voice.ParsedVoiceCommand
import com.openscaffoldlabs.spokanegolf.core.voice.ReplyHaptic
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceCaddieParser
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceCaddieReplyBuilder
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceCommandGate
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceContext
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceQuery
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceQuestion
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceReply
import com.openscaffoldlabs.spokanegolf.core.voice.HoleDraft
import com.openscaffoldlabs.spokanegolf.core.voice.ShotDraft

/** What the controller needs from the app. The Play screen implements it over live state, so tests can use a fake. */
interface VoiceHost {
    val competitionMode: Boolean
    val currentHole: Int
    val currentPar: Int?
    val bagClubs: List<Club>

    /** Flat distances and GPS state for "how far". Never carries elevation (the app has none). */
    fun distanceReading(): DistanceReading

    /** The club My Bag points to for the distance, or null. Only asked when Competition Mode is off. */
    fun suggestedClub(): Club?

    /** One short line per golfer, best first. Empty when there is nothing to rank. */
    fun standingsLines(): List<String>

    fun scoreFor(hole: Int): Int?

    /**
     * Saves the score and then, once the app has committed (or refused) it, calls [done] with what really happened. The
     * app may take a moment, so the caller must not read [scoreFor] or assume success before [done] runs.
     */
    fun setScore(hole: Int, strokes: Int?, roundGeneration: Long, done: (ScoreResult) -> Unit)

    /** Changes each time the round is replaced (new round or course switch). A score write carries the value seen when the command was issued. */
    val roundGeneration: Long
    fun selectHole(hole: Int)

    /** This round's shots, notes and voice-logged scores. Reads the latest saved value, not a screen snapshot. */
    val journal: ShotJournal

    /**
     * Applies [edit] to the latest journal and saves the result, but only while the round is still [issuedIn]. The check,
     * the edit and the save run as one step on the lane that replaces the round, so a round change can never fall between
     * them. [edit] returns null for "nothing to change". [done] hears what happened; a stale write leaves the journal alone.
     */
    fun commitJournal(issuedIn: Long, edit: (ShotJournal) -> ShotJournal?, done: (JournalCommit) -> Unit)

    /** Applies what a spoken setup sentence told us (handicap range, home course, driver distance, typical miss). */
    fun applyIntake(intake: OnboardingIntake, done: (bagNote: String?) -> Unit)

    /** True when turning Competition Mode off now needs the on-screen confirmation. */
    fun needsConfirmToTurnCompetitionOff(): Boolean
    fun applyCompetitionMode(on: Boolean)
}

/**
 * What a score write did. [previous] is the committed score the write replaced (null: none), read at the moment of the
 * write. When [applied] is false nothing changed and [reason] says why in plain words.
 */
data class ScoreResult(val applied: Boolean, val previous: Int?, val reason: String? = null)

/** What a journal write did: saved, refused because the round changed, or had nothing to change. */
enum class JournalCommit { SAVED, STALE, NOTHING }

/** One parsed phrase waiting in the confirmation chip, stamped with the round it was said in. */
data class VoiceDraft(val id: Int, val transcript: String, val outcome: ParseOutcome, val issuedIn: Long, val typed: Boolean = false) {
    /** "Heard" for speech, "Typed" for text the golfer typed. */
    val sourceLabel: String get() = if (typed) "Typed" else "Heard"
    val command: ParsedVoiceCommand get() = outcome.command
    val autoCommits: Boolean get() = outcome.canAutoCommit

    val summary: String
        get() = when (val c = command) {
            is ParsedVoiceCommand.HoleResult -> c.draft.summary
            is ParsedVoiceCommand.Shot -> c.draft.summary.ifEmpty { "Shot" }
            is ParsedVoiceCommand.Note -> "Note: ${c.text}"
            is ParsedVoiceCommand.EditLastClub -> "Change last club to ${c.club.displayName.lowercase()}"
            else -> transcript
        }
}

/**
 * Runs the Voice Caddie loop: transcript in, parsed draft in the confirmation chip, commit on a tap or after a few quiet
 * seconds, reply out. The parser, the Competition Mode gate and every reply sentence live in :core; this class only
 * sequences them and never talks to the network. Spoken output is handed to [speak]; when it returns false (phone
 * speaker, or no on-device voice) the reply stays on screen with a small vibration.
 */
class VoiceCaddieController(
    private val host: VoiceHost,
    private val now: () -> Long = System::currentTimeMillis,
    private val speak: (String) -> Boolean = { false },
) {
    var draft: VoiceDraft? by mutableStateOf(null)
        private set
    private var retainedReply: VoiceReply? by mutableStateOf(null)

    /**
     * The last reply, for the screen and for "repeat". A reply that carried club or plays-like advice is hidden the moment
     * Competition Mode is on, however it came to be on, and is never replayed. The check goes through the core gate.
     */
    val lastReply: VoiceReply?
        get() = visibleReply(host.competitionMode)

    /** The last reply as it may be shown with Competition Mode [competitionMode]. The screen passes its own copy of the mode. */
    fun visibleReply(competitionMode: Boolean): VoiceReply? = retainedReply?.takeIf { VoiceCommandGate.mayReplay(it, competitionMode) }
    var statusLine: String by mutableStateOf(IDLE_STATUS)
        private set
    var typedText: String by mutableStateOf("")

    /** "Heard" or "Typed", for the input that produced the current status line. */
    private var sourceWord = "Heard"
    private var submittedTyped = false

    /** Counts up whenever a reply wants a haptic tap; the screen watches it. */
    var hapticTick: Int by mutableIntStateOf(0)
        private set
    var hapticKind: ReplyHaptic = ReplyHaptic.NONE
        private set

    private val parser = VoiceCaddieParser()
    private var pendingQuestion: VoiceQuestion? = null
    private var pendingHole: HoleDraft? = null
    private var pendingShot: ShotDraft? = null
    private var nextDraftId = 1

    // Score writes, undo and redo run one at a time, each starting only when the one before has finished.
    private val scoreWork = ArrayDeque<(finish: () -> Unit) -> Unit>()
    private var scoreBusy = false

    private fun enqueueScoreWork(work: (finish: () -> Unit) -> Unit) {
        scoreWork.addLast(work)
        pumpScoreWork()
    }

    /**
     * Queues a journal command stamped with the round it was issued in. When the round has changed by the time its turn
     * comes, it is dropped with the plain round-changed reply, before it looks at the journal. [work] gets the stamp so it
     * can check again after anything asynchronous.
     */
    private fun enqueueJournalCommand(issuedIn: Long = host.roundGeneration, work: (issuedIn: Long, finish: () -> Unit) -> Unit) {
        enqueueScoreWork { finish ->
            if (host.roundGeneration != issuedIn) {
                roundChanged()
                finish()
            } else {
                work(issuedIn, finish)
            }
        }
    }

    private fun pumpScoreWork() {
        if (scoreBusy) return
        val next = scoreWork.removeFirstOrNull() ?: return
        scoreBusy = true
        next {
            scoreBusy = false
            pumpScoreWork()
        }
    }

    val context: VoiceContext
        get() = VoiceContext(
            currentHole = host.currentHole, par = host.currentPar, bagClubs = host.bagClubs,
            competitionMode = host.competitionMode, pendingQuestion = pendingQuestion, pendingHole = pendingHole, pendingShot = pendingShot,
        )

    fun submitTyped() {
        val text = typedText.trim()
        if (text.isEmpty()) return
        typedText = ""
        submit(text, typed = true)
    }

    fun submit(transcript: String, typed: Boolean = false) {
        sourceWord = if (typed) "Typed" else "Heard"
        submittedTyped = typed
        val outcome = parser.parse(transcript, context)
        if (outcome.isLowConfidence && outcome.command is ParsedVoiceCommand.Unknown) {
            present(VoiceReply(VoiceCaddieReplyBuilder.DID_NOT_CATCH, ReplyHaptic.SHORT_TAP))
            statusLine = "$sourceWord: \"$transcript\""
            return
        }
        // The one Competition Mode gate for voice lives in :core. Refused commands never reach the code below.
        val decision = VoiceCommandGate.decide(outcome.command, host.competitionMode)
        if (decision is GateDecision.Refused) {
            present(VoiceReply(decision.plainReply, ReplyHaptic.SHORT_TAP))
            statusLine = "$sourceWord: \"$transcript\""
            return
        }
        when (val c = outcome.command) {
            is ParsedVoiceCommand.HoleResult, is ParsedVoiceCommand.Shot, is ParsedVoiceCommand.Note, is ParsedVoiceCommand.EditLastClub ->
                stage(outcome, transcript)
            ParsedVoiceCommand.Undo -> { draft = null; clearPending(); undoLastLogged() }
            ParsedVoiceCommand.Redo -> redo()
            is ParsedVoiceCommand.SetHole -> { host.selectHole(c.hole); present(VoiceCaddieReplyBuilder.holeReply(c.hole)) }
            ParsedVoiceCommand.NextHole -> {
                val next = minOf(host.currentHole + 1, Scoring.HOLES.last)
                host.selectHole(next)
                present(VoiceCaddieReplyBuilder.holeReply(next))
            }
            ParsedVoiceCommand.PreviousHole -> {
                val previous = maxOf(host.currentHole - 1, Scoring.HOLES.first)
                host.selectHole(previous)
                present(VoiceCaddieReplyBuilder.holeReply(previous))
            }
            is ParsedVoiceCommand.Query -> answer(c)
            is ParsedVoiceCommand.SetCompetitionMode -> setCompetition(c.on)
            is ParsedVoiceCommand.Onboarding -> applySetup(c.intake)
            is ParsedVoiceCommand.Unknown -> present(VoiceReply(VoiceCaddieReplyBuilder.DID_NOT_CATCH, ReplyHaptic.SHORT_TAP))
        }
    }

    private fun setCompetition(on: Boolean) {
        if (on) {
            host.applyCompetitionMode(true)
            present(VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.SetCompetitionMode(true)))
        } else if (host.needsConfirmToTurnCompetitionOff()) {
            present(VoiceReply(CONFIRM_OFF_BY_TAP, ReplyHaptic.SHORT_TAP))
        } else {
            host.applyCompetitionMode(false)
            present(VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.SetCompetitionMode(false)))
        }
    }

    private fun answer(query: ParsedVoiceCommand.Query) {
        val competition = host.competitionMode
        when (query.query) {
            VoiceQuery.DISTANCE_TO_PIN -> {
                // Without Competition Mode the club comes from My Bag; with it, the club is not even looked up.
                val reading = host.distanceReading().let { it.copy(suggestedClub = if (competition) null else host.suggestedClub(), elevationDeltaFeet = null) }
                present(VoiceCaddieReplyBuilder.distanceReply(reading, competition, query.edge))
            }
            VoiceQuery.WHICH_HOLE -> present(VoiceCaddieReplyBuilder.holeReply(host.currentHole))
            VoiceQuery.CLUB_SUGGESTION -> {
                val club = if (competition) null else host.suggestedClub()
                present(VoiceCaddieReplyBuilder.clubReply(club, competition))
            }
            // lastReply already hides advice while Competition Mode is on; say why instead of staying silent.
            VoiceQuery.REPEAT_LAST -> repeatLast()
            VoiceQuery.GAME_STANDINGS -> present(VoiceCaddieReplyBuilder.standingsReply(host.standingsLines()))
        }
    }

    private fun repeatLast() {
        val previous = retainedReply ?: return
        if (VoiceCommandGate.mayReplay(previous, host.competitionMode)) present(previous)
        else present(VoiceReply(VoiceCaddieReplyBuilder.COMPETITION_CLUB_REFUSAL, ReplyHaptic.SHORT_TAP))
    }

    private fun applySetup(intake: OnboardingIntake) {
        if (intake.filledSlotCount == 0) return present(VoiceReply(VoiceCaddieReplyBuilder.DID_NOT_CATCH, ReplyHaptic.SHORT_TAP))
        val parts = listOfNotNull(
            intake.handicapRange?.let { "handicap ${it.displayName}" },
            intake.course?.displayName,
            intake.driverYards?.let { "driver $it yd" },
            intake.typicalMiss?.let { "miss ${it.displayName.lowercase()}" },
        )
        host.applyIntake(intake) { bagNote ->
            statusLine = "$sourceWord: ${parts.joinToString(", ")}. Filled in for you.${bagNote?.let { " $it" }.orEmpty()}"
            val reply = VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.Onboarding(intake))
            present(if (bagNote == null) reply else reply.copy(text = "$bagNote ${reply.text}"))
        }
    }

    private fun stage(outcome: ParseOutcome, transcript: String) {
        val staged = VoiceDraft(nextDraftId++, transcript, outcome, host.roundGeneration, typed = submittedTyped)
        draft = staged
        val question = outcome.needsQuestion
        if (question != null) {
            pendingQuestion = question
            (outcome.command as? ParsedVoiceCommand.HoleResult)?.let { pendingHole = it.draft }
            (outcome.command as? ParsedVoiceCommand.Shot)?.let { pendingShot = it.draft }
            statusLine = question.text
            present(VoiceCaddieReplyBuilder.questionReply(question))
            return
        }
        clearPending()
        statusLine = if (staged.autoCommits) "Saving in $AUTO_COMMIT_SECONDS seconds. Edit or Undo to stop it." else "Tap Log to save it, or Edit to fix it."
    }

    private fun clearPending() {
        pendingQuestion = null
        pendingHole = null
        pendingShot = null
    }

    /** Called by the screen after [AUTO_COMMIT_SECONDS] seconds of the same draft sitting there. A newer draft is left alone. */
    fun autoCommit(draftId: Int) {
        val current = draft ?: return
        if (current.id == draftId && current.autoCommits) commitDraft()
    }

    fun commitDraft() {
        val staged = draft ?: return
        if (staged.outcome.needsQuestion != null) return
        if (staged.issuedIn != host.roundGeneration) {
            // The round changed while the draft waited: it belongs to the old round and must not land in the new one.
            draft = null
            clearPending()
            roundChanged()
            return
        }
        when (val command = staged.command) {
            is ParsedVoiceCommand.HoleResult -> {
                val strokes = command.draft.strokes
                val hole = command.draft.hole
                if (strokes == null || strokes !in Scoring.STROKES || hole !in Scoring.HOLES) {
                    draft = null
                    clearPending()
                    present(VoiceReply("That score for hole $hole looks off. Say it again or use the stepper.", ReplyHaptic.SHORT_TAP))
                    return
                }
                draft = null
                clearPending()
                recordScore(hole, strokes, staged)
                return
            }
            is ParsedVoiceCommand.Shot, is ParsedVoiceCommand.Note, is ParsedVoiceCommand.EditLastClub -> {
                // Same lane as score writes, so the journal keeps the order things were said, and so does undo.
                val hole = host.currentHole
                draft = null
                clearPending()
                recordJournalLine(command, hole, staged)
            }
            else -> return
        }
    }

    private fun recordJournalLine(command: ParsedVoiceCommand, hole: Int, staged: VoiceDraft) = enqueueJournalCommand(staged.issuedIn) { issuedIn, finish ->
        val edit = { journal: ShotJournal ->
            when (command) {
                is ParsedVoiceCommand.Shot -> journal.appendShot(command.draft, now())
                is ParsedVoiceCommand.Note -> journal.appendNote(hole, command.text, now())
                is ParsedVoiceCommand.EditLastClub -> journal.editLastShotClub(command.club, now())
                else -> null
            }?.journal
        }
        host.commitJournal(issuedIn, edit) { outcome ->
            when (outcome) {
                JournalCommit.NOTHING -> present(VoiceReply(NO_SHOT_TO_CHANGE, ReplyHaptic.SHORT_TAP))
                JournalCommit.STALE -> roundChanged()
                JournalCommit.SAVED -> {
                    statusLine = "Logged."
                    present(VoiceCaddieReplyBuilder.loggedReply(staged.command))
                }
            }
            finish()
        }
    }

    /** The journal line and the reply come only after the app has committed the score, with the value it replaced. */
    private fun recordScore(hole: Int, strokes: Int, staged: VoiceDraft) {
        enqueueJournalCommand(staged.issuedIn) { issuedIn, finish ->
            host.setScore(hole, strokes, issuedIn) { result ->
                if (!result.applied) {
                    refuse(result)
                    finish()
                } else {
                    // The write landed; the journal line is saved only if the round is still the one it was said in.
                    host.commitJournal(issuedIn, { it.appendScore(hole, result.previous, strokes, now()).journal }) { outcome ->
                        if (outcome == JournalCommit.SAVED) {
                            statusLine = "Logged."
                            present(VoiceCaddieReplyBuilder.loggedReply(staged.command))
                        } else {
                            roundChanged()
                        }
                        finish()
                    }
                }
            }
        }
    }

    /** Edit puts the phrase back in the text box and drops the draft, so nothing is logged until it is sent again. */
    fun editDraft() {
        val staged = draft ?: return
        typedText = staged.transcript
        draft = null
        clearPending()
        statusLine = "Fix the text, then send it again."
    }

    /** Undo drops an uncommitted draft; with none, it takes back the last score logged by voice. */
    fun undo() {
        if (draft != null) {
            draft = null
            clearPending()
            statusLine = "Dropped. Nothing was logged."
            present(VoiceReply("Dropped.", ReplyHaptic.SHORT_TAP))
            return
        }
        undoLastLogged()
    }

    private fun undoLastLogged() {
        enqueueJournalCommand { issuedIn, finish ->
        val target = host.journal.activeEntries().lastOrNull()
        if (target == null) {
            statusLine = "Nothing to undo."
            present(VoiceReply("Nothing to undo.", ReplyHaptic.SHORT_TAP))
            return@enqueueJournalCommand finish()
        }
        // The round may change while a score write is pending; then the target is gone and nothing is touched.
        val afterUndo = { done: () -> Unit ->
            host.commitJournal(issuedIn, { it.undoEntry(target.id, now())?.journal }) { outcome ->
                if (outcome != JournalCommit.SAVED) roundChanged() else {
                    statusLine = "Undone."
                    present(VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.Undo))
                }
                done()
            }
        }
        if (target.kind != JournalKind.SCORE) return@enqueueJournalCommand afterUndo(finish)
        host.setScore(requireNotNull(target.hole), target.beforeStrokes, issuedIn) { result ->
            // Only a score that really went back is marked undone and called "Undone".
            if (result.applied) afterUndo(finish) else { refuse(result); finish() }
        }
        }
    }

    private fun roundChanged() {
        statusLine = ROUND_CHANGED
        present(VoiceReply(ROUND_CHANGED, ReplyHaptic.SHORT_TAP))
    }

    private fun refuse(result: ScoreResult) {
        val why = result.reason ?: SCORE_NOT_SAVED
        statusLine = why
        present(VoiceReply(why, ReplyHaptic.SHORT_TAP))
    }

    private fun redo() {
        enqueueJournalCommand { issuedIn, finish ->
        val change = host.journal.redoLast(now())
        if (change == null) {
            present(VoiceReply("Nothing to restore.", ReplyHaptic.SHORT_TAP))
            return@enqueueJournalCommand finish()
        }
        val target = change.entry
        val afterRedo = { done: () -> Unit ->
            host.commitJournal(issuedIn, { it.restoreEntry(target.id, now())?.journal }) { outcome ->
                if (outcome != JournalCommit.SAVED) roundChanged() else {
                    present(VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.Redo))
                }
                done()
            }
        }
        if (target.kind != JournalKind.SCORE) return@enqueueJournalCommand afterRedo(finish)
        host.setScore(requireNotNull(target.hole), target.afterStrokes, issuedIn) { result ->
            if (result.applied) afterRedo(finish) else { refuse(result); finish() }
        }
        }
    }

    val canUndoLast: Boolean get() = host.journal.activeEntries().isNotEmpty()

    /** Shows a reply and speaks it when a private audio route or the speaker setting allows; otherwise asks for a haptic tap. */
    fun present(reply: VoiceReply) {
        retainedReply = reply
        if (reply.text.isEmpty()) return
        val spoke = speak(reply.spoken)
        if (!spoke && reply.haptic != ReplyHaptic.NONE) {
            hapticKind = reply.haptic
            hapticTick += 1
        }
    }

    fun setStatus(message: String) { statusLine = message }

    fun reset() {
        draft = null
        retainedReply = null
        typedText = ""
        statusLine = IDLE_STATUS
        clearPending()
    }

    companion object {
        const val IDLE_STATUS = "Hold to talk, or type below."
        const val AUTO_COMMIT_SECONDS = 5
        const val SCORE_NOT_SAVED = "That score could not be saved."
        const val ROUND_CHANGED = "That round has changed, so nothing was changed in the new one."
        const val NO_SHOT_TO_CHANGE = "There is no logged shot to change yet."
        const val CONFIRM_OFF_BY_TAP = "Tap the Competition Mode badge to confirm turning it off."
    }
}
