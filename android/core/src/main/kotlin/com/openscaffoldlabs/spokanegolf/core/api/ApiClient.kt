package com.openscaffoldlabs.spokanegolf.core.api

import com.openscaffoldlabs.spokanegolf.core.BagEntry
import com.openscaffoldlabs.spokanegolf.core.GameConfig
import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.OutingCode
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourseAllowlist
import kotlinx.serialization.KSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.encodeToString
import kotlinx.serialization.serializer

/** What a request can run into, each with a plain sentence. */
sealed class ApiException(override val message: String) : Exception(message) {
    /** No server address is set: this build is local only. */
    class NotConfigured : ApiException("Sharing is not turned on. Add a server address in Profile to share scores.")
    class NotSignedIn : ApiException("Sign in to share scores.")
    class Offline(val beforeSend: Boolean = false) : ApiException("No connection right now. Your scores are saved and will go up when you are back online.")
    class Server(val status: Int, val code: String, message: String) : ApiException(message)
    class InvalidResponse : ApiException("The server sent something the app could not read. Try again in a moment.")
    class UnsupportedSchema(val version: Int) :
        ApiException("This version of the app is out of step with the server. Update the app and try again.")

    /**
     * True when retrying the same request can never work (the server understood it and said no). 401, 408, 429 and 5xx
     * are not permanent: the golfer may sign in again, or the server may recover.
     */
    val isPermanentRejection: Boolean
        get() = this is Server && status in 400..499 && status !in listOf(401, 408, 429)

    val isUnauthorized: Boolean get() = this is Server && status == 401

    /**
     * True when a write that failed this way may still have been committed: the request went out and the answer was lost
     * or unreadable, or the server failed after receiving it. False only for certain non-commits (nothing was written, or
     * the server refused it with a 4xx).
     */
    val mayHaveReachedServer: Boolean
        get() = when (this) {
            is Offline -> !beforeSend
            is Server -> status >= 500
            is InvalidResponse, is UnsupportedSchema -> true
            else -> false
        }
}

/** A signed-in session as the phone keeps it. */
@kotlinx.serialization.Serializable
data class StoredSession(val token: String, val golferId: String, val tenantId: String)

/** Where the session token lives. The app supplies a file-backed store; tests use [InMemoryTokenStore]. */
interface TokenStore {
    fun session(): StoredSession?
    fun save(session: StoredSession)
    fun clear()

    /** Tokens of sessions the golfer signed out of while the server could not be told. Retried on the next sync. */
    fun pendingRevocations(): List<String>

    /** Only the tokens issued by exactly this normalized server address. A token is never sent anywhere else. */
    fun pendingRevocationsFor(baseUrl: String): List<String>

    /** [baseUrl] is the server that issued the token; null when that is not known, which keeps it held and never sent. */
    fun addPendingRevocation(token: String, baseUrl: String?): Boolean
    fun removePendingRevocation(token: String)
}

class InMemoryTokenStore : TokenStore {
    private var current: StoredSession? = null
    private val revocations = linkedMapOf<String, String?>()

    @Synchronized override fun session() = current
    @Synchronized override fun save(session: StoredSession) { current = session }
    @Synchronized override fun clear() { current = null }
    @Synchronized override fun pendingRevocations() = revocations.keys.toList()
    @Synchronized override fun pendingRevocationsFor(baseUrl: String) = revocations.filterValues { it == baseUrl }.keys.toList()
    @Synchronized override fun addPendingRevocation(token: String, baseUrl: String?): Boolean { revocations.putIfAbsent(token, baseUrl); return true }
    @Synchronized override fun removePendingRevocation(token: String) { revocations.remove(token) }
}

data class SignOutOutcome(val serverRevoked: Boolean, val revocationSaved: Boolean)

/**
 * Blocking client for the Phase 0 API. Call it from a background dispatcher. An empty or invalid [baseUrl] means
 * offline: every call throws [ApiException.NotConfigured] without touching the network.
 */
class SpokaneApiClient(
    baseUrl: String,
    private val tokens: TokenStore,
    private val transport: HttpTransport = UrlConnectionTransport(),
) : SurveySource {
    private val base: String? = ApiBaseUrl.normalized(baseUrl)

    val isConfigured: Boolean get() = base != null

    /** The normalized server address this client talks to; null when offline. Queued work is bound to it. */
    val baseUrl: String? get() = base
    val isSignedIn: Boolean get() = tokens.session() != null
    fun currentSession(): StoredSession? = tokens.session()

    // ---- Accounts --------------------------------------------------------------------------------------------------

    fun register(request: RegisterRequest): AuthSession =
        call("POST", "/api/v1/auth/register", request, RegisterRequest.serializer(), AuthSession.serializer(), authorized = false).also(::store)

    fun login(request: LoginRequest): AuthSession =
        call("POST", "/api/v1/auth/login", request, LoginRequest.serializer(), AuthSession.serializer(), authorized = false).also(::store)

    fun me(): Me = get("/api/v1/auth/me", Me.serializer())

    /**
     * Signs out on this phone at once, then tells the server. If the server cannot be reached the token is kept for a
     * retry (see [retryPendingRevocations]) so the session does not stay alive on the server.
     */
    fun logout(): SignOutOutcome {
        val session = tokens.session() ?: return SignOutOutcome(serverRevoked = true, revocationSaved = true)
        val saved = forgetSession()
        val revoked = revoke(session.token)
        if (revoked) tokens.removePendingRevocation(session.token)
        return SignOutOutcome(serverRevoked = revoked, revocationSaved = revoked || saved)
    }

    /**
     * Forgets the session on this phone without any network call, keeping a revocation bound to this client's server so
     * that server (and only that server) is told when it is next reachable. True when the revocation is safely kept.
     */
    fun forgetSession(): Boolean {
        val session = tokens.session() ?: return true
        // Save the revocation before forgetting the session, so a crash in between cannot lose it.
        val saved = tokens.addPendingRevocation(session.token, base)
        tokens.clear()
        return saved
    }

    /** Sends only the sign-outs this client's own server issued. Others stay pending until that server is set again. */
    fun retryPendingRevocations() {
        val root = base ?: return
        for (token in tokens.pendingRevocationsFor(root)) if (revoke(token)) tokens.removePendingRevocation(token)
    }

    /** Sign-outs kept for a different server (or of unknown origin). They are never sent from here. */
    fun heldRevocationCount(): Int = tokens.pendingRevocations().size - (base?.let { tokens.pendingRevocationsFor(it).size } ?: 0)

    /** True when the server confirmed the token is gone (or already was). */
    private fun revoke(token: String): Boolean {
        if (base == null) return false
        return try {
            send("POST", "/api/v1/auth/logout", null, token, SignedOut.serializer())
            true
        } catch (e: ApiException) {
            e.isUnauthorized
        }
    }

    // ---- Profile and courses ---------------------------------------------------------------------------------------

    fun courses(): CoursesPayload = call("GET", "/api/v1/courses", null as Unit?, Unit.serializer(), CoursesPayload.serializer(), authorized = false)

    fun profile(): Profile = get("/api/v1/profile", Profile.serializer())

    fun saveProfile(profile: Profile): Profile = call("PUT", "/api/v1/profile", profile, Profile.serializer(), Profile.serializer())

    fun saveBag(current: Profile, bag: List<BagEntry>): Profile = saveProfile(current.copy(bag = bag))

    // ---- Outings ---------------------------------------------------------------------------------------------------

    fun createOuting(courseSlug: String): OutingView =
        call("POST", "/api/v1/outings", CreateOutingRequest(courseSlug), CreateOutingRequest.serializer(), OutingView.serializer())

    fun outing(code: OutingCode): OutingView = get("/api/v1/outings/${code.value}", OutingView.serializer())

    fun join(code: OutingCode): OutingView =
        call("POST", "/api/v1/outings/${code.value}/join", null as Unit?, Unit.serializer(), OutingView.serializer())

    fun putScore(code: OutingCode, request: ScoreRequest, using: StoredSession? = null): OutingView =
        call("PUT", "/api/v1/outings/${code.value}/scores", request, ScoreRequest.serializer(), OutingView.serializer(), using = using)

    /**
     * Clears a score: the server keeps it as a tombstone on the outing's record and stops counting it; re-entering
     * the hole restores it. A refused clear (someone else's score, or nothing to clear) comes back as
     * [ApiException.Server] with the server's plain message.
     */
    fun clearScore(code: OutingCode, hole: Int, golferId: String? = null): OutingView =
        call("DELETE", "/api/v1/outings/${code.value}/scores", ClearScoreRequest(hole, golferId), ClearScoreRequest.serializer(), OutingView.serializer())

    /** [baseVersion] is the view's gamesVersion and is required: the server refuses the save with 409 `games_changed` if it is stale, and with 400 if it is missing. */
    fun putGames(code: OutingCode, games: List<GameConfig>, baseVersion: String): OutingView =
        call("PUT", "/api/v1/outings/${code.value}/games", GamesRequest(games, baseVersion), GamesRequest.serializer(), OutingView.serializer())

    fun finalize(code: OutingCode, voidGames: List<GameKind> = emptyList()): OutingView =
        call(
            "POST", "/api/v1/outings/${code.value}/finalize",
            FinalizeRequest(voidGames.ifEmpty { null }), FinalizeRequest.serializer(), OutingView.serializer(),
        )

    // ---- Course surveys (phase 8) ---------------------------------------------------------------------------------
    // The survey credential never touches the phone: these call our own server, which holds it. Only the four Spokane
    // courses and holes 1 to 18 are ever asked for; anything else is refused here without a network call.

    override fun surveyHoleMap(courseSlug: String, hole: Int): SurveyHoleMap =
        get(surveyPath(courseSlug, hole, "map"), SurveyHoleMap.serializer())

    override fun surveyGreen(courseSlug: String, hole: Int): SurveyGreen =
        get(surveyPath(courseSlug, hole, "green"), SurveyGreen.serializer())

    override fun surveyElevation(courseSlug: String, hole: Int): SurveyElevation =
        get(surveyPath(courseSlug, hole, "elevation"), SurveyElevation.serializer())

    /** Asks the server to warm all 18 holes of a course into its cache (202; the walk runs and is budget-guarded there). */
    fun surveyPrefetch(courseSlug: String): SurveyPrefetchStatus =
        call("POST", "/api/v1/courses/${checkedSlug(courseSlug)}/prefetch", null as Unit?, Unit.serializer(), SurveyPrefetchStatus.serializer())

    // ---- Plumbing --------------------------------------------------------------------------------------------------

    private fun store(session: AuthSession) {
        tokens.save(StoredSession(session.token, session.golferId, session.tenantId))
    }

    private fun <R> get(path: String, response: KSerializer<R>): R =
        call("GET", path, null as Unit?, Unit.serializer(), response)

    private fun <B, R> call(
        method: String,
        path: String,
        body: B?,
        bodySerializer: KSerializer<B>,
        response: KSerializer<R>,
        authorized: Boolean = true,
        using: StoredSession? = null,
    ): R {
        val token = if (authorized) (using ?: tokens.session() ?: throw ApiException.NotSignedIn()).token else null
        val encoded = body?.let { ApiJson.json.encodeToString(bodySerializer, it) }
        return send(method, path, encoded, token, response)
    }

    private fun <R> send(method: String, path: String, jsonBody: String?, token: String?, response: KSerializer<R>): R {
        val root = base ?: throw ApiException.NotConfigured()
        val headers = linkedMapOf("Accept" to "application/json")
        if (jsonBody != null) headers["Content-Type"] = "application/json"
        if (token != null) headers["Authorization"] = "Bearer $token"
        val reply = try {
            transport.send(HttpRequest(method, root + path, headers, jsonBody?.toByteArray(Charsets.UTF_8)))
        } catch (e: TransportFailure) {
            throw ApiException.Offline(e.beforeSend)
        }
        val text = reply.body.toString(Charsets.UTF_8)
        if (reply.status in 200..299) {
            val envelope = try {
                ApiJson.json.decodeFromString(Envelope.serializer(response), text)
            } catch (e: Exception) {
                throw ApiException.InvalidResponse()
            }
            if (envelope.schemaVersion != ApiJson.SCHEMA_VERSION) throw ApiException.UnsupportedSchema(envelope.schemaVersion)
            return envelope.data
        }
        val error = try {
            ApiJson.json.decodeFromString(ErrorEnvelope.serializer(), text).error
        } catch (e: Exception) {
            null
        }
        throw ApiException.Server(reply.status, error?.code ?: "http_${reply.status}", error?.message ?: ApiException.InvalidResponse().message)
    }

    private fun checkedSlug(courseSlug: String): String {
        require(SpokaneCourseAllowlist.isAllowed(courseSlug)) { "Only the four City of Spokane courses have surveys." }
        return courseSlug
    }

    private fun surveyPath(courseSlug: String, hole: Int, section: String): String {
        require(hole in 1..18) { "Hole must be 1 to 18." }
        return "/api/v1/courses/${checkedSlug(courseSlug)}/holes/$hole/$section"
    }
}
