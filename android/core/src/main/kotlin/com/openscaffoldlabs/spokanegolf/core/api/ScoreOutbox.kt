package com.openscaffoldlabs.spokanegolf.core.api

import com.openscaffoldlabs.spokanegolf.core.OutingCode
import com.openscaffoldlabs.spokanegolf.core.Scoring
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import java.io.File

/** One score waiting to reach the server. */
@Serializable
data class PendingScorePost(
    val outingCode: String,
    val hole: Int,
    val strokes: Int,
    /** Null for the author's own score; a golfer id when the creator corrects another player. */
    val golferId: String? = null,
    /** Who was signed in when the score was entered, and on which tenant. Only that golfer's session may send it. */
    val authorGolferId: String,
    val tenantId: String,
    val queuedAtMillis: Long,
) {
    fun isAuthoredBy(golferId: String, tenantId: String): Boolean = authorGolferId == golferId && this.tenantId == tenantId
}

class ScoreOutboxException(message: String) : IllegalArgumentException(message)

/**
 * Scores entered while offline, kept in order until the server has them. A newer score for the same hole replaces the
 * older one still waiting, so the queue never replays a stale number. Holds at most [CAPACITY] scores.
 */
@Serializable
class ScoreOutbox(private val items: MutableList<PendingScorePost> = mutableListOf()) {
    val pending: List<PendingScorePost> get() = items.toList()
    val count: Int get() = items.size
    val isEmpty: Boolean get() = items.isEmpty()

    /** The code is cleaned like [OutingCode] and must be a full 6-character server code; hole and strokes are checked, never clamped. */
    fun enqueue(
        outingCode: String,
        hole: Int,
        strokes: Int,
        golferId: String? = null,
        authorGolferId: String,
        tenantId: String,
        nowMillis: Long,
    ): PendingScorePost {
        if (authorGolferId.isEmpty() || tenantId.isEmpty()) throw ScoreOutboxException("Sign in to share scores.")
        val code = OutingCode.normalizeForServer(outingCode) ?: throw ScoreOutboxException("That is not a valid outing code.")
        if (hole !in Scoring.HOLES) throw ScoreOutboxException("Pick a hole from 1 to 18.")
        if (strokes !in Scoring.STROKES) throw ScoreOutboxException("Enter strokes from 1 to 20.")
        val post = PendingScorePost(code, hole, strokes, golferId, authorGolferId, tenantId, nowMillis)
        items.removeAll { it.outingCode == code && it.hole == hole && it.golferId == golferId && it.isAuthoredBy(authorGolferId, tenantId) }
        if (items.size >= CAPACITY) throw ScoreOutboxException("Too many scores are waiting to send. Connect to the internet to send them.")
        items += post
        return post
    }

    /** The scores this golfer on this tenant may send, oldest first. Everyone else's stay queued, untouched. */
    fun pendingFor(golferId: String, tenantId: String): List<PendingScorePost> = items.filter { it.isAuthoredBy(golferId, tenantId) }

    /** Throws away this golfer's own unsent scores (an explicit sign-out) and says how many. */
    fun discard(golferId: String, tenantId: String): Int {
        val before = items.size
        items.removeAll { it.isAuthoredBy(golferId, tenantId) }
        return before - items.size
    }

    /** Removes a score once the server has accepted it (or refused it for good). Only an exact match is removed. */
    fun remove(post: PendingScorePost) {
        items.remove(post)
    }

    companion object {
        const val CAPACITY = 500
    }
}

/** Where the unsent scores are kept between launches. */
interface OutboxStore {
    fun load(): ScoreOutbox
    fun save(outbox: ScoreOutbox)
}

class InMemoryOutboxStore(private var outbox: ScoreOutbox = ScoreOutbox()) : OutboxStore {
    @Synchronized override fun load(): ScoreOutbox = ScoreOutbox(outbox.pending.toMutableList())
    @Synchronized override fun save(outbox: ScoreOutbox) { this.outbox = ScoreOutbox(outbox.pending.toMutableList()) }
}

/** One JSON file, written to a temporary file first and then renamed, so a crash never leaves half a queue. */
class FileOutboxStore(private val file: File) : OutboxStore {
    override fun load(): ScoreOutbox = try {
        if (file.exists()) ApiJson.json.decodeFromString(ScoreOutbox.serializer(), file.readText()) else ScoreOutbox()
    } catch (e: Exception) {
        ScoreOutbox()
    }

    override fun save(outbox: ScoreOutbox) {
        file.parentFile?.mkdirs()
        val temp = File(file.parentFile, file.name + ".tmp")
        temp.writeText(ApiJson.json.encodeToString(ScoreOutbox.serializer(), outbox))
        if (!temp.renameTo(file)) {
            file.delete()
            check(temp.renameTo(file)) { "could not save the score queue" }
        }
    }
}
