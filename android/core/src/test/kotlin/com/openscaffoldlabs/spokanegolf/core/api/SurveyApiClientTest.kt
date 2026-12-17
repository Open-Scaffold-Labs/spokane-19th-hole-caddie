package com.openscaffoldlabs.spokanegolf.core.api

import com.openscaffoldlabs.spokanegolf.core.survey.CourseSurveyStore
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyState
import com.sun.net.httpserver.HttpServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.net.InetAddress
import java.net.InetSocketAddress
import java.util.concurrent.CopyOnWriteArrayList

/** The survey calls against a local JDK HttpServer: paths, auth, envelope and error mapping. No real network. */
class SurveyApiClientTest {
    private lateinit var server: HttpServer
    private val seen = CopyOnWriteArrayList<Pair<String, String?>>()
    private var routes: (String) -> Pair<Int, String> = { 404 to "" }
    private val tokens = InMemoryTokenStore()

    private fun client() = SpokaneApiClient("http://127.0.0.1:" + server.address.port, tokens)
    private fun ok(data: String) = 200 to """{"schemaVersion":1,"data":$data}"""
    private fun error(status: Int, code: String) = status to """{"schemaVersion":1,"error":{"code":"$code","message":"Plain words."}}"""

    @Before fun start() {
        server = HttpServer.create(InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 0)
        server.createContext("/") { ex ->
            seen += ex.requestURI.path to ex.requestHeaders.getFirst("Authorization")
            val (status, text) = routes(ex.requestURI.path)
            val bytes = text.toByteArray()
            ex.responseHeaders.add("Content-Type", "application/json")
            ex.sendResponseHeaders(status, if (bytes.isEmpty()) -1 else bytes.size.toLong())
            if (bytes.isNotEmpty()) ex.responseBody.use { it.write(bytes) }
            ex.close()
        }
        server.start()
        tokens.save(StoredSession("tok-1", "g1", "t1"))
    }

    @After fun stop() = server.stop(0)

    @Test fun callsTheServersMapGreenAndElevationPathsSignedIn() {
        routes = { path ->
            when {
                path.endsWith("/map") -> ok("""{"get_hole":{"par":4,"tee":{"latitude":47.69,"longitude":-117.46},"green":{"center":{"latitude":47.693,"longitude":-117.458}}},"fetchedAt":"2026-12-17T18:00:00Z"}""")
                path.endsWith("/green") -> ok("""{"grid":{"rows":1,"columns":1,"cellSizeM":{"east":1,"north":1},"heightsCm":[[0]],"greenMask":["1"]},"fetchedAt":"2026-12-17T18:00:00Z"}""")
                path.endsWith("/elevation") -> ok("""{"netChangeFt":-6.2,"profile":[{"yards":0,"ftFromTee":0},{"yards":380,"ftFromTee":-6.2}],"attribution":["USGS 3DEP lidar"],"fetchedAt":"2026-12-17T18:00:00Z"}""")
                else -> 404 to ""
            }
        }
        val api = client()
        assertEquals(4, api.surveyHoleMap("creek-at-qualchan", 12).hole?.par)
        assertEquals(1, api.surveyGreen("creek-at-qualchan", 12).grid.rows)
        assertEquals("-6 ft", api.surveyElevation("creek-at-qualchan", 12).callouts().single().label)
        assertEquals(
            listOf(
                "/api/v1/courses/creek-at-qualchan/holes/12/map",
                "/api/v1/courses/creek-at-qualchan/holes/12/green",
                "/api/v1/courses/creek-at-qualchan/holes/12/elevation",
            ),
            seen.map { it.first },
        )
        assertTrue("survey paths have no extra surveys segment", seen.none { it.first.contains("/surveys/") })
        assertTrue(seen.all { it.second == "Bearer tok-1" })
    }

    @Test fun elevationNotFoundIsAServerErrorTheStoreTurnsIntoNoTags() {
        routes = { path ->
            when {
                path.endsWith("/map") -> ok("""{"get_hole":{"par":3,"tee":{"latitude":47.69,"longitude":-117.46},"green":{"center":{"latitude":47.6915,"longitude":-117.46}}},"fetchedAt":"2026-12-17T18:00:00Z"}""")
                path.endsWith("/elevation") -> error(404, "surveys_no_data")
                else -> error(404, "surveys_no_data")
            }
        }
        try {
            client().surveyElevation("downriver", 5)
            fail("expected a 404")
        } catch (e: ApiException.Server) {
            assertEquals(404, e.status)
            assertEquals("surveys_no_data", e.code)
        }
        val state = CourseSurveyStore().load("downriver", 5, false, client(), true, "g1") as SurveyState.Loaded
        assertNull(state.elevation)
        assertNull(state.green)
    }

    @Test fun elevationAnsweringNullDataIsReadAsNoProfile() {
        routes = { ok("""{"netChangeFt":null,"profile":[],"fetchedAt":"2026-12-17T18:00:00Z"}""") }
        val e = client().surveyElevation("esmeralda", 1)
        assertNull(e.netChangeFt)
        assertTrue(e.callouts().isEmpty())
    }

    @Test fun aRejectedServerKeyMapsToMisconfiguredNotOff() {
        routes = { error(500, "surveys_misconfigured") }
        assertEquals(SurveyState.Unavailable(SurveyState.Reason.MISCONFIGURED), CourseSurveyStore().load("downriver", 1, false, client(), true, "g1"))
    }

    @Test fun refusesOtherCoursesAndHolesWithoutTouchingTheNetwork() {
        val api = client()
        for (call in listOf<() -> Unit>(
            { api.surveyHoleMap("not-a-course", 1) },
            { api.surveyGreen("downriver", 0) },
            { api.surveyElevation("downriver", 19) },
            { api.surveyPrefetch("not-spokane") },
        )) {
            try {
                call()
                fail("expected a refusal")
            } catch (e: IllegalArgumentException) {
                // refused on the phone
            }
        }
        assertTrue(seen.isEmpty())
    }

    @Test fun signedOutSendsNothing() {
        tokens.clear()
        try {
            client().surveyHoleMap("downriver", 1)
            fail("expected NotSignedIn")
        } catch (e: ApiException.NotSignedIn) {
            // expected
        }
        assertTrue(seen.isEmpty())
    }
}
