package com.openscaffoldlabs.spokanegolf.core.api

import com.openscaffoldlabs.spokanegolf.core.BagEntry
import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.GameConfig
import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.OutingCode
import com.openscaffoldlabs.spokanegolf.core.TestPaths
import com.sun.net.httpserver.HttpExchange
import com.sun.net.httpserver.HttpServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.net.InetAddress
import java.net.InetSocketAddress
import java.util.concurrent.CopyOnWriteArrayList

/** The client against a local JDK HttpServer. No real network. */
class ApiClientTest {
    class Seen(val method: String, val path: String, val auth: String?, val contentType: String?, val body: String)

    private lateinit var server: HttpServer
    private val seen = CopyOnWriteArrayList<Seen>()
    private var handler: (HttpExchange, Seen) -> Pair<Int, String> = { _, _ -> 200 to "{}" }
    private val tokens = InMemoryTokenStore()
    private val outingJson = TestPaths.repoFile("server/tests/fixtures/outing-view.json").readText()
    private val authJson = TestPaths.repoFile("server/tests/fixtures/auth-session.json").readText()
    private val errorJson = TestPaths.repoFile("server/tests/fixtures/error.json").readText()

    private val baseUrl get() = "http://127.0.0.1:${server.address.port}"
    private fun client() = SpokaneApiClient(baseUrl, tokens)

    @Before fun start() {
        server = HttpServer.create(InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 0)
        server.createContext("/") { ex ->
            val body = ex.requestBody.readBytes().toString(Charsets.UTF_8)
            val s = Seen(ex.requestMethod, ex.requestURI.path, ex.requestHeaders.getFirst("Authorization"), ex.requestHeaders.getFirst("Content-Type"), body)
            seen += s
            val (status, text) = handler(ex, s)
            val bytes = text.toByteArray()
            ex.responseHeaders.add("Content-Type", "application/json")
            ex.sendResponseHeaders(status, if (bytes.isEmpty()) -1 else bytes.size.toLong())
            if (bytes.isNotEmpty()) ex.responseBody.use { it.write(bytes) }
            ex.close()
        }
        server.start()
    }

    @After fun stop() = server.stop(0)

    @Test fun registerStoresTheSessionAndSendsJson() {
        handler = { _, _ -> 201 to authJson }
        val session = client().register(RegisterRequest("dale@example.org", "correct horse battery", "Dale"))
        assertEquals("55555555-5555-4555-8555-555555555555", session.golferId)
        assertEquals(session.token, tokens.session()!!.token)
        val s = seen.single()
        assertEquals("POST", s.method)
        assertEquals("/api/v1/auth/register", s.path)
        assertEquals("application/json", s.contentType)
        assertNull(s.auth)
        assertEquals("""{"email":"dale@example.org","password":"correct horse battery","name":"Dale"}""", s.body)
    }

    @Test fun signedInCallsCarryTheBearerToken() {
        tokens.save(StoredSession("tok-123", "g1", "t1"))
        handler = { _, _ ->
            200 to """{"schemaVersion":1,"data":{"golferId":"g1","tenantId":"t1","email":"a@b.co","name":"Ana"}}"""
        }
        assertEquals("Ana", client().me().name)
        assertEquals("Bearer tok-123", seen.single().auth)
    }

    @Test fun signedOutCallsNeverReachTheNetwork() {
        try { client().me(); fail() } catch (e: ApiException.NotSignedIn) { assertEquals("Sign in to share scores.", e.message) }
        assertTrue(seen.isEmpty())
    }

    @Test fun emptyBaseUrlMeansOfflineAndNoNetwork() {
        val offline = SpokaneApiClient("", tokens)
        assertFalse(offline.isConfigured)
        try { offline.courses(); fail() } catch (e: ApiException.NotConfigured) { }
        try { offline.login(LoginRequest("a@b.co", "pw")); fail() } catch (e: ApiException.NotConfigured) { }
        assertTrue(seen.isEmpty())
    }

    @Test fun errorMessagesComeFromTheServerEnvelope() {
        tokens.save(StoredSession("tok", "g1", "t1"))
        handler = { _, _ -> 404 to errorJson }
        try {
            client().outing(OutingCode.parse("K7M2PQ")!!)
            fail()
        } catch (e: ApiException.Server) {
            assertEquals(404, e.status)
            assertEquals("not_found", e.code)
            assertEquals("There is no outing with that code that you have joined.", e.message)
            assertTrue(e.isPermanentRejection)
        }
    }

    @Test fun nonJsonErrorsGetAPlainMessage() {
        tokens.save(StoredSession("tok", "g1", "t1"))
        handler = { _, _ -> 502 to "<html>Bad gateway</html>" }
        try { client().me(); fail() } catch (e: ApiException.Server) {
            assertEquals(502, e.status)
            assertFalse(e.message.contains("html"))
            assertFalse(e.isPermanentRejection)
        }
    }

    @Test fun unreadableSuccessAndWrongSchemaAreReported() {
        tokens.save(StoredSession("tok", "g1", "t1"))
        handler = { _, _ -> 200 to "not json" }
        try { client().me(); fail() } catch (e: ApiException.InvalidResponse) { }
        handler = { _, _ -> 200 to """{"schemaVersion":2,"data":{"golferId":"g","tenantId":"t","email":"a@b.co","name":"A"}}""" }
        try { client().me(); fail() } catch (e: ApiException.UnsupportedSchema) { assertEquals(2, e.version) }
    }

    @Test fun connectionFailureIsOffline() {
        tokens.save(StoredSession("tok", "g1", "t1"))
        val dead = SpokaneApiClient("http://127.0.0.1:1", tokens)
        try { dead.me(); fail() } catch (e: ApiException.Offline) { assertTrue(e.message.contains("No connection")) }
    }

    @Test fun decodesTheFixtureOutingView() {
        tokens.save(StoredSession("tok", "g1", "t1"))
        handler = { _, _ -> 200 to outingJson }
        val view = client().join(OutingCode.parse("K7M2PQ")!!)
        assertEquals("K7M2PQ", view.outing.code)
        assertEquals("/api/v1/outings/K7M2PQ/join", seen.single().path)
        assertEquals(4, view.players.size)
        assertEquals(11, view.scores.size)
        assertEquals(GameKind.SKINS, view.games.first().gameKind)
        assertFalse(view.outing.isFinal)
        assertTrue("the fixture outing has scores, so its games are locked", view.outing.gamesLocked)
        assertEquals("2026-12-13T18:11:00Z", view.outing.gamesLockedAt)
        assertEquals("dadf4a38798cf0d03932f127c080014a", view.gamesVersion)
        assertTrue(view.scoreEvents.isEmpty())
    }

    @Test fun scoreAndGameBodiesMatchTheServerShape() {
        tokens.save(StoredSession("tok", "g1", "t1"))
        handler = { _, _ -> 200 to outingJson }
        val code = OutingCode.parse("K7M2PQ")!!
        client().putScore(code, ScoreRequest(3, 5))
        client().putScore(code, ScoreRequest(4, 6, "22222222-2222-4222-8222-222222222222"))
        client().putGames(code, listOf(GameConfig(GameKind.SKINS, 200), GameConfig(GameKind.NASSAU, 500, nassauAutoPress = true)), baseVersion = "v-first")
        client().createOuting("downriver")
        client().finalize(code, listOf(GameKind.WOLF))
        client().clearScore(code, 3)
        client().clearScore(code, 4, "22222222-2222-4222-8222-222222222222")
        client().putGames(code, listOf(GameConfig(GameKind.SKINS, 250)), baseVersion = "v-prev")
        assertEquals("""{"hole":3,"strokes":5}""", seen[0].body)
        assertEquals("""{"hole":4,"strokes":6,"golferId":"22222222-2222-4222-8222-222222222222"}""", seen[1].body)
        assertEquals("PUT", seen[2].method)
        assertEquals(
            """{"games":[{"gameKind":"skins","stakeCents":200,"enabled":true,"skinsCarryover":true,"nassauAutoPress":false},""" +
                """{"gameKind":"nassau","stakeCents":500,"enabled":true,"skinsCarryover":true,"nassauAutoPress":true}],"baseVersion":"v-first"}""",
            seen[2].body,
        )
        assertEquals("""{"courseSlug":"downriver"}""", seen[3].body)
        assertEquals("""{"voidGames":["wolf"]}""", seen[4].body)
        assertEquals("DELETE", seen[5].method)
        assertEquals("/api/v1/outings/K7M2PQ/scores", seen[5].path)
        assertEquals("""{"hole":3}""", seen[5].body)
        assertEquals("""{"hole":4,"golferId":"22222222-2222-4222-8222-222222222222"}""", seen[6].body)
        assertEquals(
            """{"games":[{"gameKind":"skins","stakeCents":250,"enabled":true,"skinsCarryover":true,"nassauAutoPress":false}],"baseVersion":"v-prev"}""",
            seen[7].body,
        )
    }

    @Test fun profileRoundTripKeepsTheBag() {
        tokens.save(StoredSession("tok", "g1", "t1"))
        val profileJson = TestPaths.repoFile("server/tests/fixtures/profile.json").readText()
        handler = { _, _ -> 200 to profileJson }
        val profile = client().profile()
        assertEquals("indian-canyon", profile.homeCourse)
        assertEquals(HandicapRange.SIX_TO_TEN, profile.handicapRange)
        assertEquals(BagEntry(Club.IRON7, 150, "Example 7", true), profile.bag[1])
        client().saveBag(profile, profile.bag.take(1))
        val sent = seen.last()
        assertEquals("PUT", sent.method)
        assertTrue(sent.body.contains(""""bag":[{"club":"driver","carryYards":250,"isEstimate":false}]"""))
        assertFalse(sent.body.contains("null"))
    }

    @Test fun coursesNeedNoSignIn() {
        val coursesJson = TestPaths.repoFile("server/tests/fixtures/courses.json").readText()
        handler = { _, _ -> 200 to coursesJson }
        val courses = client().courses().courses
        assertEquals("downriver", courses.first().slug)
        assertNull(seen.single().auth)
    }

    @Test fun logoutRevokesOnTheServerAndForgetsTheSession() {
        tokens.save(StoredSession("tok-9", "g1", "t1"))
        handler = { _, _ -> 200 to """{"schemaVersion":1,"data":{"signedOut":true}}""" }
        val outcome = client().logout()
        assertTrue(outcome.serverRevoked)
        assertNull(tokens.session())
        assertTrue(tokens.pendingRevocations().isEmpty())
        assertEquals("Bearer tok-9", seen.single().auth)
    }

    @Test fun logoutWhileOfflineKeepsTheRevocationForRetry() {
        tokens.save(StoredSession("tok-9", "g1", "t1"))
        val dead = SpokaneApiClient("http://127.0.0.1:1", tokens)
        val outcome = dead.logout()
        assertFalse(outcome.serverRevoked)
        assertTrue(outcome.revocationSaved)
        assertNull(tokens.session())
        assertEquals(listOf("tok-9"), tokens.pendingRevocations())
        // The retry goes to the same address that issued the session (M2: never to a different server).
        val sameServer = object : HttpTransport {
            override fun send(request: HttpRequest) = HttpResponse(200, """{"schemaVersion":1,"data":{"signedOut":true}}""".toByteArray())
        }
        SpokaneApiClient("http://127.0.0.1:1", tokens, sameServer).retryPendingRevocations()
        assertTrue(tokens.pendingRevocations().isEmpty())
    }

    @Test fun aSignOutIsNeverSentToADifferentServerAndStaysPending() {
        tokens.save(StoredSession("tok-9", "g1", "t1"))
        SpokaneApiClient("http://old.example.org", tokens, object : HttpTransport {
            override fun send(request: HttpRequest): HttpResponse = throw TransportFailure("down")
        }).logout()
        val seenByNew = mutableListOf<HttpRequest>()
        val newServer = object : HttpTransport {
            override fun send(request: HttpRequest): HttpResponse {
                seenByNew += request
                return HttpResponse(200, """{"schemaVersion":1,"data":{"signedOut":true}}""".toByteArray())
            }
        }
        val other = SpokaneApiClient("https://new.example.org", tokens, newServer)
        other.retryPendingRevocations()
        assertTrue(seenByNew.isEmpty())
        assertEquals(listOf("tok-9"), tokens.pendingRevocations())
        assertEquals(1, other.heldRevocationCount())
        // Same server written differently (case, trailing slash) is still that server, and only then is it sent.
        SpokaneApiClient("HTTP://Old.Example.org/", tokens, newServer).retryPendingRevocations()
        assertEquals("http://old.example.org/api/v1/auth/logout", seenByNew.single().url)
        assertTrue(tokens.pendingRevocations().isEmpty())
    }

    @Test fun forgettingASessionKeepsItsSignOutForThatServerOnlyWithoutANetworkCall() {
        tokens.save(StoredSession("tok-3", "g1", "t1"))
        val calls = mutableListOf<HttpRequest>()
        val old = SpokaneApiClient("https://old.example.org", tokens, object : HttpTransport {
            override fun send(request: HttpRequest): HttpResponse { calls += request; throw TransportFailure("down") }
        })
        assertTrue(old.forgetSession())
        assertNull(tokens.session())
        assertTrue(calls.isEmpty())
        assertEquals(listOf("tok-3"), tokens.pendingRevocationsFor("https://old.example.org"))
        assertTrue(tokens.pendingRevocationsFor("https://new.example.org").isEmpty())
    }

    @Test fun baseUrlValidation() {
        assertEquals(ApiBaseUrl.Result.Offline, ApiBaseUrl.validate("  "))
        assertEquals(ApiBaseUrl.Result.Valid("https://golf.example.org"), ApiBaseUrl.validate(" https://golf.example.org/ "))
        assertEquals(ApiBaseUrl.Result.Valid("http://10.0.2.2:8080"), ApiBaseUrl.validate("http://10.0.2.2:8080"))
        for (bad in listOf("ftp://x.org", "golf.example.org", "http://", "javascript:alert(1)", "https://u:p@x.org", "https://x.org?a=1", "https://x.org#f", "http://a b.org")) {
            assertTrue(bad, ApiBaseUrl.validate(bad) is ApiBaseUrl.Result.Invalid)
        }
        assertEquals("https://golf.example.org/join/K7M2PQ", ApiBaseUrl.joinLink("https://golf.example.org/", "K7M2PQ"))
        assertNull(ApiBaseUrl.joinLink("", "K7M2PQ"))
    }
}
