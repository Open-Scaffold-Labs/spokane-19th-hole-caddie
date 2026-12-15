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
    /**
     * The exact normalized server address this score was entered for. It is only ever sent there. Null on a score saved
     * by an older version: its server is unknown, so it is kept but never sent anywhere.
     */
    val serverUrl: String? = null,
    /**
     * Whether an attempt to send this score may have reached the server (it was claimed for sending, or failed in a way
     * that may have committed it). Saved before the request leaves, so it survives a restart, and sticky: only a confirmed
     * send settles it. Null on a score saved by an older version that did not record it; that is read as possibly sent,
     * because the file cannot say whether an attempt was ever made and wrongly allowing a clear would leave a hidden score
     * on the server. See [maybeOnServer].
     */
    val possiblySent: Boolean? = null,
) {
    /** True unless the score is known never to have left the phone. */
    val maybeOnServer: Boolean get() = possiblySent != false

    fun isAuthoredBy(golferId: String, tenantId: String): Boolean = authorGolferId == golferId && this.tenantId == tenantId
    fun isBoundTo(serverUrl: String): Boolean = this.serverUrl == serverUrl
}

/**
 * A score the server accepted, kept in the outbox file until the saved outing view provably holds it. The server cannot
 * delete a score, so until then the phone must refuse to clear it. Written in the same save that removes the queued entry,
 * so a crash can never leave neither. Absent in files from older versions, which read as no records.
 */
@Serializable
data class DeliveredScore(
    val outingCode: String,
    val hole: Int,
    val strokes: Int,
    val golferId: String? = null,
    val authorGolferId: String,
    val tenantId: String,
    val serverUrl: String,
) {
    /** The golfer whose scorecard holds this score on the server. */
    val scoreOwner: String get() = golferId ?: authorGolferId
}

class ScoreOutboxException(message: String) : IllegalArgumentException(message)

/**
 * Scores entered while offline, kept in order until the server has them. A newer score for the same hole replaces the
 * older one still waiting, so the queue never replays a stale number. Holds at most [CAPACITY] scores.
 */
@Serializable
class ScoreOutbox(
    private val items: MutableList<PendingScorePost> = mutableListOf(),
    private val delivered: MutableList<DeliveredScore> = mutableListOf(),
) {
    /** A copy that can be changed and thrown away, for rolling back a save that failed. */
    fun snapshot(): ScoreOutbox = ScoreOutbox(items.toMutableList(), delivered.toMutableList())

    /** Accepted scores not yet seen in a saved outing view. */
    val deliveredScores: List<DeliveredScore> get() = delivered.toList()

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
        serverUrl: String,
    ): PendingScorePost {
        if (authorGolferId.isEmpty() || tenantId.isEmpty()) throw ScoreOutboxException("Sign in to share scores.")
        val code = OutingCode.normalizeForServer(outingCode) ?: throw ScoreOutboxException("That is not a valid outing code.")
        if (hole !in Scoring.HOLES) throw ScoreOutboxException("Pick a hole from 1 to 18.")
        if (strokes !in Scoring.STROKES) throw ScoreOutboxException("Enter strokes from 1 to 20.")
        if (serverUrl.isEmpty()) throw ScoreOutboxException("Add a server address to share scores.")
        // A newer number for a hole whose older number may be on the server inherits that doubt: clearing it would still
        // leave the older number there.
        val replaced = items.filter { it.outingCode == code && it.hole == hole && it.golferId == golferId && it.isAuthoredBy(authorGolferId, tenantId) && it.isBoundTo(serverUrl) }
        // Likewise for a number the server already accepted: the newer queued one carries that doubt from here on.
        val acceptedBefore = isDelivered(code, hole, golferId, authorGolferId, tenantId, serverUrl)
        val post = PendingScorePost(code, hole, strokes, golferId, authorGolferId, tenantId, nowMillis, serverUrl, possiblySent = acceptedBefore || replaced.any { it.maybeOnServer })
        delivered.removeAll { it.matches(code, hole, golferId, authorGolferId, tenantId, serverUrl) }
        items.removeAll { it.outingCode == code && it.hole == hole && it.golferId == golferId && it.isAuthoredBy(authorGolferId, tenantId) && it.isBoundTo(serverUrl) }
        if (items.size >= CAPACITY) throw ScoreOutboxException("Too many scores are waiting to send. Connect to the internet to send them.")
        items += post
        return post
    }

    /**
     * The scores this golfer on this tenant may send to this server, oldest first. Everyone else's, and every score
     * entered for a different server, stay queued, untouched.
     */
    fun pendingFor(golferId: String, tenantId: String, serverUrl: String): List<PendingScorePost> =
        items.filter { it.isAuthoredBy(golferId, tenantId) && it.isBoundTo(serverUrl) }

    /** How many scores are queued for this server, whoever entered them. */
    fun countFor(serverUrl: String): Int = items.count { it.isBoundTo(serverUrl) }

    /** Throws away this golfer's own unsent scores for this server (an explicit sign-out) and says how many. */
    fun discard(golferId: String, tenantId: String, serverUrl: String): Int {
        val before = items.size
        items.removeAll { it.isAuthoredBy(golferId, tenantId) && it.isBoundTo(serverUrl) }
        delivered.removeAll { it.authorGolferId == golferId && it.tenantId == tenantId && it.serverUrl == serverUrl }
        return before - items.size
    }

    /** Drops this golfer's own waiting score for one hole, so it is never sent. True when there was one. */
    fun cancel(outingCode: String, hole: Int, golferId: String?, authorGolferId: String, tenantId: String, serverUrl: String): Boolean {
        val code = OutingCode.normalizeForServer(outingCode) ?: return false
        return items.removeAll {
            it.outingCode == code && it.hole == hole && it.golferId == golferId && it.isAuthoredBy(authorGolferId, tenantId) && it.isBoundTo(serverUrl)
        }
    }

    /** True when a waiting score for this hole may already be on the server. */
    fun isPossiblySent(outingCode: String, hole: Int, golferId: String?, authorGolferId: String, tenantId: String, serverUrl: String): Boolean {
        val code = OutingCode.normalizeForServer(outingCode) ?: return false
        return items.any {
            it.outingCode == code && it.hole == hole && it.golferId == golferId && it.isAuthoredBy(authorGolferId, tenantId) && it.isBoundTo(serverUrl) && it.maybeOnServer
        }
    }

    private fun DeliveredScore.matches(code: String, hole: Int, golferId: String?, author: String, tenant: String, server: String) =
        outingCode == code && this.hole == hole && this.golferId == golferId && authorGolferId == author && tenantId == tenant && serverUrl == server

    /** True when the server accepted a score for this hole and no saved outing view has shown it yet. */
    fun isDelivered(outingCode: String, hole: Int, golferId: String?, authorGolferId: String, tenantId: String, serverUrl: String): Boolean {
        val code = OutingCode.normalizeForServer(outingCode) ?: return false
        return delivered.any { it.matches(code, hole, golferId, authorGolferId, tenantId, serverUrl) }
    }

    /**
     * The server accepted this queued score: removes it and records the delivery in one step, so one save holds both. When
     * a newer score for the hole is already queued it carries the doubt, so no record is added.
     */
    fun markDelivered(post: PendingScorePost) {
        items.remove(post)
        val server = post.serverUrl ?: return
        if (items.any { it.outingCode == post.outingCode && it.hole == post.hole && it.golferId == post.golferId && it.isAuthoredBy(post.authorGolferId, post.tenantId) && it.isBoundTo(server) }) return
        delivered.removeAll { it.matches(post.outingCode, post.hole, post.golferId, post.authorGolferId, post.tenantId, server) }
        delivered += DeliveredScore(post.outingCode, post.hole, post.strokes, post.golferId, post.authorGolferId, post.tenantId, server)
        while (delivered.size > CAPACITY) delivered.removeAt(0)
    }

    /**
     * Forgets the delivery record for one hole after the server itself was told to clear that score: the record's only
     * job is to refuse a clear of a score the group already has, and the clear has now happened deliberately. Returns
     * true when there was a record to forget.
     */
    fun forgetDelivered(outingCode: String, hole: Int, golferId: String?, authorGolferId: String, tenantId: String, serverUrl: String): Boolean {
        val code = OutingCode.normalizeForServer(outingCode) ?: return false
        return delivered.removeAll { it.matches(code, hole, golferId, authorGolferId, tenantId, serverUrl) }
    }

    /**
     * Forgets the delivery records that [view]'s scores prove (same outing, golfer, hole and strokes). Once a saved view
     * shows the score, the view itself keeps the card from clearing it. Returns how many were forgotten.
     */
    fun settleDelivered(serverUrl: String, outingCode: String, scores: List<OutingScore>): Int {
        val before = delivered.size
        delivered.removeAll { d ->
            d.serverUrl == serverUrl && d.outingCode == outingCode && scores.any { it.golferId == d.scoreOwner && it.hole == d.hole && it.strokes == d.strokes }
        }
        return before - delivered.size
    }

    /** Swaps one exact entry for another, keeping its place in the queue. False when it is no longer queued. */
    fun replace(old: PendingScorePost, new: PendingScorePost): Boolean {
        val at = items.indexOf(old)
        if (at < 0) return false
        items[at] = new
        return true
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

    /** Throws when the queue could not be stored; the previous copy on disk is then left as it was. */
    fun save(outbox: ScoreOutbox)

    /** A plain sentence when the saved queue could not be read, otherwise null. */
    val problem: String? get() = null
}

class InMemoryOutboxStore(private var outbox: ScoreOutbox = ScoreOutbox()) : OutboxStore {
    @Synchronized override fun load(): ScoreOutbox = outbox.snapshot()
    @Synchronized override fun save(outbox: ScoreOutbox) { this.outbox = outbox.snapshot() }
}

/**
 * One JSON file, replaced atomically so a crash never leaves half a queue. A missing file is an empty queue. A file that
 * cannot be decoded is moved aside to `<name>.corrupt-<millis>` (never overwritten) and [problem] says so. A file that
 * cannot be read at all is left in place and saving is refused until it can be read, so it is never overwritten either.
 */
class FileOutboxStore(private val file: File, private val clock: () -> Long = System::currentTimeMillis) : OutboxStore {
    private var blocked = false
    override var problem: String? = null
        private set

    @Synchronized
    override fun load(): ScoreOutbox {
        if (!file.exists()) {
            blocked = false
            return ScoreOutbox()
        }
        val text = try {
            file.readText()
        } catch (e: java.io.IOException) {
            blocked = true
            problem = "The scores waiting to send could not be read, so they were left alone. New scores are saved on this phone only until you restart the app."
            return ScoreOutbox()
        }
        return try {
            ApiJson.json.decodeFromString(ScoreOutbox.serializer(), text).also { blocked = false; problem = null }
        } catch (e: Exception) {
            val kept = SafeFile.moveAside(file, clock())
            if (kept == null) {
                blocked = true
                problem = "The scores waiting to send are damaged and could not be set aside, so they were left alone. New scores are saved on this phone only until you restart the app."
            } else {
                blocked = false
                problem = "The scores waiting to send were damaged. A copy was kept as ${kept.name} in the app's files; the queue started empty."
            }
            ScoreOutbox()
        }
    }

    @Synchronized
    override fun save(outbox: ScoreOutbox) {
        if (blocked) throw ScoreOutboxException("The saved score queue could not be read, so this score is saved on this phone only. Restart the app to try again.")
        SafeFile.writeAtomically(file, ApiJson.json.encodeToString(ScoreOutbox.serializer(), outbox))
    }
}
