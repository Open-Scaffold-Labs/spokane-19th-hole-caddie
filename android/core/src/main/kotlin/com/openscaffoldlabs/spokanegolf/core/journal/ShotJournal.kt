package com.openscaffoldlabs.spokanegolf.core.journal

import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.voice.ShotDraft
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.util.UUID

@Serializable
enum class JournalKind { SHOT, NOTE, SCORE, VOIDED, RESTORED }

/**
 * One line of the journal. Which fields are filled depends on [kind]: a shot carries [shot], a note carries [hole] and
 * [text], a score change carries [hole] with the strokes [beforeStrokes] and [afterStrokes] (null means no score), and a
 * reversal carries the [targetId] it reverses. Times are epoch milliseconds.
 */
@Serializable
data class JournalEntry(
    val id: String,
    val timestampMillis: Long,
    val kind: JournalKind,
    val shot: ShotDraft? = null,
    val hole: Int? = null,
    val text: String? = null,
    val beforeStrokes: Int? = null,
    val afterStrokes: Int? = null,
    val targetId: String? = null,
) {
    /** Shots, notes and score changes are the entries undo can reverse. */
    val isUndoable: Boolean get() = kind == JournalKind.SHOT || kind == JournalKind.NOTE || kind == JournalKind.SCORE
}

/** A journal after a change, with the entry the change was about. */
data class JournalChange(val journal: ShotJournal, val entry: JournalEntry)

/**
 * Append-only local journal of one round: shots, notes and the scores logged by voice. Nothing is ever deleted: undo
 * appends a reversal entry, and state is a fold over the entries that skips anything currently undone. Mirrors the iPhone
 * journal, except that the transcript of what the golfer said is never kept, and a journal covers one round (it is
 * cleared when a new round starts), so entries carry no round id.
 */
@Serializable
data class ShotJournal(val entries: List<JournalEntry> = emptyList()) {
    val isEmpty: Boolean get() = entries.isEmpty()

    // ---- Append ----------------------------------------------------------------------------------------------------

    fun appendShot(shot: ShotDraft, at: Long, id: String = newId()): JournalChange =
        append(JournalEntry(id, at, JournalKind.SHOT, shot = shot))

    /** A note is kept to [MAX_NOTE_CHARS] characters. */
    fun appendNote(hole: Int, text: String, at: Long, id: String = newId()): JournalChange =
        append(JournalEntry(id, at, JournalKind.NOTE, hole = hole, text = text.take(MAX_NOTE_CHARS)))

    fun appendScore(hole: Int, before: Int?, after: Int?, at: Long, id: String = newId()): JournalChange =
        append(JournalEntry(id, at, JournalKind.SCORE, hole = hole, beforeStrokes = before, afterStrokes = after))

    private fun append(entry: JournalEntry) = JournalChange(copy(entries = entries + entry), entry)

    // ---- Undo and redo ---------------------------------------------------------------------------------------------

    /** Appends a reversal for the most recent entry that is still active. Null when there is nothing to undo. */
    fun undoLast(at: Long): JournalChange? {
        val target = activeEntries().lastOrNull() ?: return null
        return voidEntry(target, at)
    }

    /**
     * Appends a reversal for the entry [id]; the journal itself when it is already undone. Null when this journal has no
     * such undoable entry (for example it was cleared by a new round), so a stale id is never an error.
     */
    fun undoEntry(id: String, at: Long): JournalChange? {
        val target = entries.firstOrNull { it.id == id && it.isUndoable } ?: return null
        return if (target.id in undoneIds) JournalChange(this, target) else voidEntry(target, at)
    }

    /** Appends a restore for the undone entry [id]; null when it is not undone. */
    fun restoreEntry(id: String, at: Long): JournalChange? {
        if (id !in undoneIds) return null
        val target = entries.firstOrNull { it.id == id } ?: return null
        val restore = JournalEntry(newId(), at, JournalKind.RESTORED, targetId = id)
        return JournalChange(copy(entries = entries + restore), target)
    }

    private fun voidEntry(target: JournalEntry, at: Long): JournalChange {
        val reversal = JournalEntry(newId(), at, JournalKind.VOIDED, targetId = target.id)
        return JournalChange(copy(entries = entries + reversal), target)
    }

    /** Restores the most recently undone entry, as long as nothing new was logged after the undo. */
    fun redoLast(at: Long): JournalChange? {
        val undone = undoneIds
        val voidIndex = entries.indexOfLast { it.kind == JournalKind.VOIDED && it.targetId in undone }
        if (voidIndex < 0) return null
        val target = entries.firstOrNull { it.id == entries[voidIndex].targetId } ?: return null
        if (entries.drop(voidIndex + 1).any { it.isUndoable }) return null
        val restore = JournalEntry(newId(), at, JournalKind.RESTORED, targetId = target.id)
        return JournalChange(copy(entries = entries + restore), target)
    }

    /**
     * "Change club to eight iron": the last active shot is undone and a corrected copy appended, so the journal keeps
     * both. Null when there is no active shot. Notes and scores logged after that shot are left alone.
     */
    fun editLastShotClub(club: Club, at: Long): JournalChange? {
        val last = activeEntries().lastOrNull { it.kind == JournalKind.SHOT } ?: return null
        val voided = voidEntry(last, at).journal
        return voided.appendShot(requireNotNull(last.shot).copy(club = club), at)
    }

    // ---- Derived state ---------------------------------------------------------------------------------------------

    /** Ids whose latest reversal event is "voided". */
    internal val undoneIds: Set<String>
        get() {
            val undone = mutableSetOf<String>()
            for (entry in entries) {
                val target = entry.targetId ?: continue
                when (entry.kind) {
                    JournalKind.VOIDED -> undone += target
                    JournalKind.RESTORED -> undone -= target
                    else -> Unit
                }
            }
            return undone
        }

    fun isUndone(id: String): Boolean = id in undoneIds

    /** Shots, notes and score changes that are not undone, oldest first. */
    fun activeEntries(): List<JournalEntry> {
        val undone = undoneIds
        return entries.filter { it.isUndoable && it.id !in undone }
    }

    fun activeShots(): List<ShotDraft> = activeEntries().mapNotNull { it.shot }

    fun activeShots(hole: Int): List<ShotDraft> = activeShots().filter { it.hole == hole }

    fun activeNotes(hole: Int): List<String> =
        activeEntries().filter { it.kind == JournalKind.NOTE && it.hole == hole }.mapNotNull { it.text }

    /** Strokes derived from shot rows on a hole: active shots plus penalty strokes. A cross-check against what was said. */
    fun derivedStrokes(hole: Int): Int = activeShots(hole).sumOf { 1 + it.penaltyStrokes }

    // ---- Coding ----------------------------------------------------------------------------------------------------

    fun encoded(): String = CODEC.encodeToString(serializer(), this)

    companion object {
        const val MAX_NOTE_CHARS = 140
        private val CODEC = Json { encodeDefaults = true; ignoreUnknownKeys = true }

        fun decode(text: String): ShotJournal = CODEC.decodeFromString(serializer(), text)

        private fun newId(): String = UUID.randomUUID().toString()
    }
}
