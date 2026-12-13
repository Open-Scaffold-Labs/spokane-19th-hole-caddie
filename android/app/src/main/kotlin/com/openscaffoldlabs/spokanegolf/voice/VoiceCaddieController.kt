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
    fun setScore(hole: Int, strokes: Int?)
    fun selectHole(hole: Int)

    /** This round's shots, notes and voice-logged scores. Reads the latest saved value, not a screen snapshot. */
    val journal: ShotJournal

    /** Keeps [journal] as the new value at once and saves it to the phone in the background. */
    fun saveJournal(journal: ShotJournal)

    /** Applies what a spoken setup sentence told us (handicap range, home course, driver distance, typical miss). */
    fun applyIntake(intake: OnboardingIntake)

    /** True when turning Competition Mode off now needs the on-screen confirmation. */
    fun needsConfirmToTurnCompetitionOff(): Boolean
    fun applyCompetitionMode(on: Boolean)
}

/** One parsed phrase waiting in the confirmation chip. */
data class VoiceDraft(val id: Int, val transcript: String, val outcome: ParseOutcome) {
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

    val context: VoiceContext
        get() = VoiceContext(
            currentHole = host.currentHole, par = host.currentPar, bagClubs = host.bagClubs,
            competitionMode = host.competitionMode, pendingQuestion = pendingQuestion, pendingHole = pendingHole, pendingShot = pendingShot,
        )

    fun submitTyped() {
        val text = typedText.trim()
        if (text.isEmpty()) return
        typedText = ""
        submit(text)
    }

    fun submit(transcript: String) {
        val outcome = parser.parse(transcript, context)
        if (outcome.isLowConfidence && outcome.command is ParsedVoiceCommand.Unknown) {
            present(VoiceReply(VoiceCaddieReplyBuilder.DID_NOT_CATCH, ReplyHaptic.SHORT_TAP))
            statusLine = "Heard: \"$transcript\""
            return
        }
        // The one Competition Mode gate for voice lives in :core. Refused commands never reach the code below.
        val decision = VoiceCommandGate.decide(outcome.command, host.competitionMode)
        if (decision is GateDecision.Refused) {
            present(VoiceReply(decision.plainReply, ReplyHaptic.SHORT_TAP))
            statusLine = "Heard: \"$transcript\""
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
        host.applyIntake(intake)
        val parts = listOfNotNull(
            intake.handicapRange?.let { "handicap ${it.displayName}" },
            intake.course?.displayName,
            intake.driverYards?.let { "driver $it yd" },
            intake.typicalMiss?.let { "miss ${it.displayName.lowercase()}" },
        )
        statusLine = "Heard: ${parts.joinToString(", ")}. Filled in for you."
        present(VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.Onboarding(intake)))
    }

    private fun stage(outcome: ParseOutcome, transcript: String) {
        val staged = VoiceDraft(nextDraftId++, transcript, outcome)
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
                recordScore(hole, strokes)
            }
            is ParsedVoiceCommand.Shot -> host.saveJournal(host.journal.appendShot(command.draft, now()).journal)
            is ParsedVoiceCommand.Note -> host.saveJournal(host.journal.appendNote(host.currentHole, command.text, now()).journal)
            is ParsedVoiceCommand.EditLastClub -> {
                val edited = host.journal.editLastShotClub(command.club, now())
                draft = null
                clearPending()
                if (edited == null) return present(VoiceReply(NO_SHOT_TO_CHANGE, ReplyHaptic.SHORT_TAP))
                host.saveJournal(edited.journal)
            }
            else -> return
        }
        draft = null
        clearPending()
        statusLine = "Logged."
        present(VoiceCaddieReplyBuilder.loggedReply(staged.command))
    }

    private fun recordScore(hole: Int, strokes: Int?) {
        val before = host.scoreFor(hole)
        host.setScore(hole, strokes)
        host.saveJournal(host.journal.appendScore(hole, before, strokes, now()).journal)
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
        val change = host.journal.undoLast(now())
        if (change == null) {
            statusLine = "Nothing to undo."
            present(VoiceReply("Nothing to undo.", ReplyHaptic.SHORT_TAP))
            return
        }
        host.saveJournal(change.journal)
        if (change.entry.kind == JournalKind.SCORE) host.setScore(requireNotNull(change.entry.hole), change.entry.beforeStrokes)
        statusLine = "Undone."
        present(VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.Undo))
    }

    private fun redo() {
        val change = host.journal.redoLast(now())
        if (change == null) {
            present(VoiceReply("Nothing to restore.", ReplyHaptic.SHORT_TAP))
            return
        }
        host.saveJournal(change.journal)
        if (change.entry.kind == JournalKind.SCORE) host.setScore(requireNotNull(change.entry.hole), change.entry.afterStrokes)
        present(VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.Redo))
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
        const val NO_SHOT_TO_CHANGE = "There is no logged shot to change yet."
        const val CONFIRM_OFF_BY_TAP = "Tap the Competition Mode badge to confirm turning it off."
    }
}
