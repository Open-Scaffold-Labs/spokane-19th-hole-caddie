package com.openscaffoldlabs.spokanegolf.core.api

/** What an explicit sign-out did. */
data class SignOutReport(
    /** Unsent scores of the golfer who signed out, thrown away. They are never sent under anyone else's account. */
    val discardedScores: Int,
    /** False when the server could not be told (offline); it will be told on the next successful sync. */
    val serverRevoked: Boolean,
    val revocationSaved: Boolean,
)

/** Exponential delay after network failures: 2 s, 4 s, 8 s ... capped at 5 minutes. */
object SyncBackoff {
    const val BASE_MILLIS = 2_000L
    const val MAX_MILLIS = 300_000L

    fun delayMillis(consecutiveFailures: Int): Long {
        if (consecutiveFailures <= 0) return 0
        val shift = minOf(consecutiveFailures - 1, 20)
        return minOf(MAX_MILLIS, BASE_MILLIS shl shift)
    }
}

/**
 * Offline-first score sync. Scores go into a local queue first, each stamped with the golfer and tenant who entered it,
 * and are sent when that same golfer is signed in and there is a connection. It does nothing at all when [client] is
 * null (no server address) or the golfer is signed out. The phone's own scorecard stays the source on screen.
 * Blocking; call it from a background dispatcher.
 */
class SyncCoordinator(
    private val client: SpokaneApiClient?,
    private val store: OutboxStore,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    enum class SkipReason { NOT_CONFIGURED, SIGNED_OUT, OFFLINE, ALREADY_SYNCING, WAITING_TO_RETRY }

    data class Dropped(val post: PendingScorePost, val message: String)

    data class Report(
        val sent: Int = 0,
        /** Scores the server refused for good (for example the outing is finished); removed so they cannot jam the queue. */
        val dropped: List<Dropped> = emptyList(),
        /** Scores still queued for the signed-in golfer. */
        val remaining: Int = 0,
        val skipped: SkipReason? = null,
        /** The newest outing view the server sent back, if any. */
        val latestView: OutingView? = null,
    )

    /** What [cancelQueued] did. */
    enum class CancelResult {
        /** Nothing for that hole was waiting. */
        NOTHING_WAITING,

        /** A waiting score was removed and will never be sent. */
        CANCELLED,

        /** The score is on its way to the server or already there, so it cannot be recalled. Nothing was changed. */
        ALREADY_SENT,
    }

    private companion object {
        val registry = java.util.WeakHashMap<OutboxStore, Shared>()
    }

    /** One golfer's score for one hole of one outing on one server. */
    private data class ScoreKey(val code: String, val hole: Int, val target: String?, val author: String, val tenant: String, val server: String)

    private fun PendingScorePost.key(server: String) = ScoreKey(outingCode, hole, golferId, authorGolferId, tenantId, server)

    /**
     * The queue, its lock and the sent-score bookkeeping belong to the [OutboxStore], not to one coordinator, so a
     * second coordinator made for a new server address shares them and can never overwrite the other's writes.
     */
    private class Shared(store: OutboxStore) {
        val lock = Any()
        /** Scores whose request is on the wire right now. After it ends, the saved possibly-sent flag on the queued score takes over. */
        val inFlight = mutableSetOf<ScoreKey>()
        var outbox: ScoreOutbox = store.load()
    }

    private val shared: Shared = synchronized(registry) { registry.getOrPut(store) { Shared(store) } }
    private val lock get() = shared.lock
    private val inFlight get() = shared.inFlight
    private var outbox: ScoreOutbox
        get() = shared.outbox
        set(value) { shared.outbox = value }
    private var flushing = false
    private var failures = 0
    private var nextAttemptAtMillis = 0L

    /** Every unsent score on the phone, whoever entered it and whichever server it is for. */
    val pendingCount: Int get() = synchronized(lock) { outbox.count }

    /** Unsent scores that belong to the server this coordinator talks to. */
    val pendingHere: Int get() = synchronized(lock) { serverUrl()?.let { outbox.countFor(it) } ?: 0 }

    /** Unsent scores kept for another server (or of unknown origin). They stay queued and are never sent from here. */
    val heldElsewhere: Int get() = pendingCount - pendingHere

    /** A plain sentence when the saved queue could not be read at startup, otherwise null. */
    val storageProblem: String? get() = store.problem

    private fun serverUrl(): String? = client?.baseUrl

    fun pendingFor(golferId: String, tenantId: String): Int =
        synchronized(lock) { serverUrl()?.let { outbox.pendingFor(golferId, tenantId, it).size } ?: 0 }

    private fun remainingForSignedIn(): Int {
        val session = client?.currentSession() ?: return 0
        return pendingFor(session.golferId, session.tenantId)
    }

    /**
     * Records a score as the signed-in golfer without touching the network. Returns false (and queues nothing) when
     * sharing is off or nobody is signed in.
     */
    fun enqueue(outingCode: String, hole: Int, strokes: Int, golferId: String? = null): Boolean {
        if (client == null || !client.isConfigured) return false
        val session = client.currentSession() ?: return false
        val server = client.baseUrl ?: return false
        synchronized(lock) {
            val before = outbox.snapshot()
            try {
                outbox.enqueue(outingCode, hole, strokes, golferId, session.golferId, session.tenantId, clock(), server)
                store.save(outbox)
            } catch (e: Exception) {
                // Not stored, so not queued: the in-memory queue always matches what is on disk.
                outbox = before
                throw e
            }
        }
        return true
    }

    /**
     * Drops the signed-in golfer's own waiting score for a hole so it is never sent. This cannot recall a score the
     * server already has or is receiving right now (that needs an explicit server-side clear, which the UI offers
     * separately), so that case is reported as [CancelResult.ALREADY_SENT] and nothing is changed. The check and the
     * removal happen under one lock, and a send claims its score under the same lock, so a score is either cancelled
     * before it leaves or refused, never both.
     */
    fun cancelQueued(outingCode: String, hole: Int, golferId: String? = null): CancelResult {
        val session = client?.currentSession() ?: return CancelResult.NOTHING_WAITING
        val server = client.baseUrl ?: return CancelResult.NOTHING_WAITING
        val code = com.openscaffoldlabs.spokanegolf.core.OutingCode.normalizeForServer(outingCode) ?: return CancelResult.NOTHING_WAITING
        synchronized(lock) {
            val key = ScoreKey(code, hole, golferId, session.golferId, session.tenantId, server)
            // Accepted scores are recorded in the saved queue itself, so this holds across a restart.
            if (key in inFlight || outbox.isDelivered(outingCode, hole, golferId, session.golferId, session.tenantId, server)) return CancelResult.ALREADY_SENT
            if (outbox.isPossiblySent(outingCode, hole, golferId, session.golferId, session.tenantId, server)) return CancelResult.ALREADY_SENT
            val before = outbox.snapshot()
            if (!outbox.cancel(outingCode, hole, golferId, session.golferId, session.tenantId, server)) return CancelResult.NOTHING_WAITING
            try {
                store.save(outbox)
            } catch (e: Exception) {
                outbox = before
                throw e
            }
            return CancelResult.CANCELLED
        }
    }

    /** Records a score as the signed-in golfer and tries to send. Queues nothing when sharing is off or nobody is signed in. */
    fun queueScore(outingCode: String, hole: Int, strokes: Int, golferId: String? = null): Report {
        if (client == null || !client.isConfigured) return Report(skipped = SkipReason.NOT_CONFIGURED)
        if (client.currentSession() == null) return Report(skipped = SkipReason.SIGNED_OUT)
        enqueue(outingCode, hole, strokes, golferId)
        // A fresh score is worth trying straight away even when an earlier failure is still backing off.
        return flush(force = true)
    }

    /**
     * Sends the signed-in golfer's queued scores oldest first, using the token captured once at the start. Other
     * golfers' scores are never touched. Stops at the first sign the network is down (and backs off) or the golfer must
     * sign in again. Also retries any sign-out the server has not confirmed.
     */
    fun flush(force: Boolean = false): Report {
        if (client == null || !client.isConfigured) return Report(skipped = SkipReason.NOT_CONFIGURED)
        if (!force && clock() < nextAttemptAtMillis) return Report(remaining = remainingForSignedIn(), skipped = SkipReason.WAITING_TO_RETRY)
        client.retryPendingRevocations()
        val session = client.currentSession() ?: return Report(skipped = SkipReason.SIGNED_OUT)
        synchronized(lock) {
            if (flushing) return Report(remaining = remainingForSignedIn(), skipped = SkipReason.ALREADY_SYNCING)
            flushing = true
        }
        var sent = 0
        val dropped = mutableListOf<Dropped>()
        var skipped: SkipReason? = null
        var latest: OutingView? = null
        try {
            val server = client.baseUrl ?: return Report(skipped = SkipReason.NOT_CONFIGURED)
            val queue = synchronized(lock) { outbox.pendingFor(session.golferId, session.tenantId, server) }
            for (post in queue) {
                // If the golfer changed since this pass began, stop; the rest stay queued for their own author.
                if (client.currentSession() != session) {
                    skipped = SkipReason.SIGNED_OUT
                    break
                }
                val code = com.openscaffoldlabs.spokanegolf.core.OutingCode.parse(post.outingCode)
                if (code == null) {
                    finish(post)
                    continue
                }
                // Claim the score for sending. A clear that won the lock first removed it from the queue; skip it. The
                // possibly-sent flag is saved before the request leaves, so a restart mid-send still remembers it.
                var claimError = false
                val claimed = synchronized(lock) {
                    if (post !in outbox.pending) return@synchronized null
                    val flagged = if (post.possiblySent == true) post else post.copy(possiblySent = true)
                    if (flagged !== post) {
                        val before = outbox.snapshot()
                        outbox.replace(post, flagged)
                        try {
                            store.save(outbox)
                        } catch (e: Exception) {
                            outbox = before
                            claimError = true
                            return@synchronized null
                        }
                    }
                    inFlight += post.key(server)
                    flagged
                }
                if (claimError) {
                    skipped = SkipReason.OFFLINE // the doubt could not be written down, so nothing is sent
                    break
                }
                if (claimed == null) continue
                try {
                    latest = client.putScore(code, ScoreRequest(post.hole, post.strokes, post.golferId), using = session)
                    sent += 1
                    synchronized(lock) { inFlight -= post.key(server) }
                    finishDelivered(claimed)
                    failures = 0
                    nextAttemptAtMillis = 0
                } catch (e: ApiException) {
                    synchronized(lock) { inFlight -= post.key(server) }
                    // Possibly-sent is sticky: only a confirmed send settles it. A certain non-commit puts back the doubt the
                    // score had before this attempt (none for a first try), and never clears an earlier attempt's doubt.
                    if (!e.mayHaveReachedServer && post.possiblySent == false) settleBack(claimed, post)
                    if (e.isPermanentRejection) {
                        // The server refused this attempt, which says nothing about an earlier timed-out one. If that one may
                        // have committed, keep the score queued and uncancellable rather than silently dropping it.
                        if (!post.maybeOnServer) {
                            dropped += Dropped(post, e.message)
                            finish(post)
                            finish(claimed)
                        }
                        continue
                    }
                    if (e is ApiException.Offline) {
                        skipped = SkipReason.OFFLINE
                        failures += 1
                        nextAttemptAtMillis = clock() + SyncBackoff.delayMillis(failures)
                    } else {
                        skipped = if (client.isSignedIn) SkipReason.OFFLINE else SkipReason.SIGNED_OUT
                        if (skipped == SkipReason.OFFLINE) {
                            failures += 1
                            nextAttemptAtMillis = clock() + SyncBackoff.delayMillis(failures)
                        }
                    }
                    break
                }
            }
        } finally {
            synchronized(lock) { flushing = false }
        }
        return Report(sent, dropped, remainingForSignedIn(), skipped, latest)
    }

    /**
     * Explicit sign-out: throws away this golfer's unsent scores (and says how many), forgets the session at once, and
     * tells the server. If the server cannot be reached the revocation is kept and retried on the next sync.
     */
    fun signOut(): SignOutReport {
        if (client == null) return SignOutReport(0, serverRevoked = true, revocationSaved = true)
        var discarded = 0
        val session = client.currentSession()
        if (session != null) {
            synchronized(lock) {
                discarded = client.baseUrl?.let { outbox.discard(session.golferId, session.tenantId, it) } ?: 0
                runCatching { store.save(outbox) } // signing out must still work if the queue file cannot be written
            }
        }
        val outcome = client.logout()
        return SignOutReport(discarded, outcome.serverRevoked, outcome.revocationSaved)
    }

    /** Puts a score back to how it was before its claim (never sent). If that cannot be saved the doubt stays, which is safe. */
    private fun settleBack(claimed: PendingScorePost, original: PendingScorePost) {
        synchronized(lock) {
            val before = outbox.snapshot()
            if (!outbox.replace(claimed, original)) return
            try {
                store.save(outbox)
            } catch (e: Exception) {
                outbox = before
            }
        }
    }

    /** Dequeues an accepted score and records its delivery in one save, so a crash never leaves the score in neither place. */
    private fun finishDelivered(post: PendingScorePost) {
        synchronized(lock) {
            outbox.markDelivered(post)
            runCatching { store.save(outbox) }
        }
    }

    /**
     * Forgets the delivery record for one hole after the golfer deliberately cleared that score on the server, so a
     * later waiting write for the same hole is a fresh score, not a "possibly already sent" one. Call it only after
     * the clear's view is saved.
     */
    fun forgetDelivered(outingCode: String, hole: Int, golferId: String? = null) {
        val session = client?.currentSession() ?: return
        val server = serverUrl() ?: return
        synchronized(lock) {
            val before = outbox.snapshot()
            if (!outbox.forgetDelivered(outingCode, hole, golferId, session.golferId, session.tenantId, server)) return
            try {
                store.save(outbox)
            } catch (e: Exception) {
                outbox = before // the record stays, which only keeps clears refused
            }
        }
    }

    /**
     * Call after an outing view has been saved on the phone: delivery records that view proves are forgotten. Call it
     * again at startup with the saved view, in case the app died between saving the view and this.
     */
    fun settleDelivered(view: OutingView) {
        val server = serverUrl() ?: return
        synchronized(lock) {
            val before = outbox.snapshot()
            if (outbox.settleDelivered(server, view.outing.code, view.scores) == 0) return
            try {
                store.save(outbox)
            } catch (e: Exception) {
                outbox = before // the records stay, which only keeps clears refused
            }
        }
    }

    private fun finish(post: PendingScorePost) {
        synchronized(lock) {
            outbox.remove(post)
            runCatching { store.save(outbox) }
        }
    }
}
