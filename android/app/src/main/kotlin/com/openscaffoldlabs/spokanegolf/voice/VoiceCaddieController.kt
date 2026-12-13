package com.openscaffoldlabs.spokanegolf.voice

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.Scoring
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
    private val speak: (String) -> Boolean = { false },
) {
    var draft: VoiceDraft? by mutableStateOf(null)
        private set
    var lastReply: VoiceReply? by mutableStateOf(null)
        private set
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

    /** Scores logged by voice, newest last: hole, the score before, and the score after. For undo and redo. */
    private val undoStack = ArrayDeque<ScoreChange>()
    private val redoStack = ArrayDeque<ScoreChange>()

    private data class ScoreChange(val hole: Int, val before: Int?, val after: Int?)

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
            is ParsedVoiceCommand.HoleResult -> stage(outcome, transcript)
            is ParsedVoiceCommand.Shot, is ParsedVoiceCommand.Note, is ParsedVoiceCommand.EditLastClub -> {
                clearPending()
                draft = null
                present(VoiceReply(SHOT_LOG_NOT_HERE, ReplyHaptic.SHORT_TAP))
            }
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
            is ParsedVoiceCommand.Onboarding -> present(VoiceReply(ONBOARDING_NOT_HERE, ReplyHaptic.SHORT_TAP))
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
            VoiceQuery.REPEAT_LAST -> lastReply?.let { present(it) }
            VoiceQuery.GAME_STANDINGS -> present(VoiceCaddieReplyBuilder.standingsReply(host.standingsLines()))
        }
    }

    private fun stage(outcome: ParseOutcome, transcript: String) {
        val staged = VoiceDraft(nextDraftId++, transcript, outcome)
        draft = staged
        val question = outcome.needsQuestion
        if (question != null) {
            pendingQuestion = question
            (outcome.command as? ParsedVoiceCommand.HoleResult)?.let { pendingHole = it.draft }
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
        val command = staged.command as? ParsedVoiceCommand.HoleResult ?: return
        val strokes = command.draft.strokes
        val hole = command.draft.hole
        if (strokes == null || strokes !in Scoring.STROKES || hole !in Scoring.HOLES) {
            draft = null
            clearPending()
            present(VoiceReply("That score for hole $hole looks off. Say it again or use the stepper.", ReplyHaptic.SHORT_TAP))
            return
        }
        recordScore(hole, strokes)
        draft = null
        clearPending()
        statusLine = "Logged."
        present(VoiceCaddieReplyBuilder.loggedReply(command))
    }

    private fun recordScore(hole: Int, strokes: Int?) {
        val before = host.scoreFor(hole)
        host.setScore(hole, strokes)
        undoStack.addLast(ScoreChange(hole, before, strokes))
        redoStack.clear()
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
        val change = undoStack.removeLastOrNull()
        if (change == null) {
            statusLine = "Nothing to undo."
            present(VoiceReply("Nothing to undo.", ReplyHaptic.SHORT_TAP))
            return
        }
        host.setScore(change.hole, change.before)
        redoStack.addLast(change)
        statusLine = "Undone."
        present(VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.Undo))
    }

    private fun redo() {
        val change = redoStack.removeLastOrNull()
        if (change == null) {
            present(VoiceReply("Nothing to restore.", ReplyHaptic.SHORT_TAP))
            return
        }
        host.setScore(change.hole, change.after)
        undoStack.addLast(change)
        present(VoiceCaddieReplyBuilder.loggedReply(ParsedVoiceCommand.Redo))
    }

    val canUndoLast: Boolean get() = undoStack.isNotEmpty()

    /** Shows a reply and speaks it when a private audio route or the speaker setting allows; otherwise asks for a haptic tap. */
    fun present(reply: VoiceReply) {
        lastReply = reply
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
        lastReply = null
        typedText = ""
        statusLine = IDLE_STATUS
        clearPending()
    }

    companion object {
        const val IDLE_STATUS = "Hold to talk, or type below."
        const val AUTO_COMMIT_SECONDS = 5
        const val SHOT_LOG_NOT_HERE = "Shot logging is not in the Android app yet. Say a hole score, like \"hole 4, five\"."
        const val ONBOARDING_NOT_HERE = "Set up your bag in My Bag. Voice setup is not in the Android app yet."
        const val CONFIRM_OFF_BY_TAP = "Tap the Competition Mode badge to confirm turning it off."
    }
}
