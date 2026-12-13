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

    private val lock = Any()
    private var outbox: ScoreOutbox = store.load()
    private var flushing = false
    private var failures = 0
    private var nextAttemptAtMillis = 0L

    /** Every unsent score on the phone, whoever entered it. */
    val pendingCount: Int get() = synchronized(lock) { outbox.count }

    fun pendingFor(golferId: String, tenantId: String): Int = synchronized(lock) { outbox.pendingFor(golferId, tenantId).size }

    private fun remainingForSignedIn(): Int {
        val session = client?.currentSession() ?: return 0
        return synchronized(lock) { outbox.pendingFor(session.golferId, session.tenantId).size }
    }

    /**
     * Records a score as the signed-in golfer without touching the network. Returns false (and queues nothing) when
     * sharing is off or nobody is signed in.
     */
    fun enqueue(outingCode: String, hole: Int, strokes: Int, golferId: String? = null): Boolean {
        if (client == null || !client.isConfigured) return false
        val session = client.currentSession() ?: return false
        synchronized(lock) {
            outbox.enqueue(outingCode, hole, strokes, golferId, session.golferId, session.tenantId, clock())
            store.save(outbox)
        }
        return true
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
            val queue = synchronized(lock) { outbox.pendingFor(session.golferId, session.tenantId) }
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
                try {
                    latest = client.putScore(code, ScoreRequest(post.hole, post.strokes, post.golferId), using = session)
                    sent += 1
                    finish(post)
                    failures = 0
                    nextAttemptAtMillis = 0
                } catch (e: ApiException) {
                    if (e.isPermanentRejection) {
                        dropped += Dropped(post, e.message)
                        finish(post)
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
                discarded = outbox.discard(session.golferId, session.tenantId)
                store.save(outbox)
            }
        }
        val outcome = client.logout()
        return SignOutReport(discarded, outcome.serverRevoked, outcome.revocationSaved)
    }

    private fun finish(post: PendingScorePost) {
        synchronized(lock) {
            outbox.remove(post)
            runCatching { store.save(outbox) }
        }
    }
}
