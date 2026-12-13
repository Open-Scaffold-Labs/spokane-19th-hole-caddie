package com.openscaffoldlabs.spokanegolf.state

import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.GameConfig
import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.api.StoredSession
import com.openscaffoldlabs.spokanegolf.data.LocalOuting
import com.openscaffoldlabs.spokanegolf.data.Settings
import com.openscaffoldlabs.spokanegolf.data.WolfPick
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AppControllerTest {
    private val authJson = Fixtures.read("auth-session.json")
    private val meJson = Fixtures.read("me.json")
    private val profileJson = Fixtures.read("profile.json")
    private val outingJson = Fixtures.read("outing-view.json")

    private fun server(extra: (String) -> Pair<Int, String>? = { null }) = FakeServer { r ->
        extra("${r.method} ${r.url.substringAfter("//").substringAfter('/').let { "/$it" }}") ?: when {
            r.url.endsWith("/auth/login") || r.url.endsWith("/auth/register") -> 200 to authJson
            r.url.endsWith("/auth/me") -> 200 to meJson
            r.url.endsWith("/profile") -> 200 to profileJson
            r.url.endsWith("/auth/logout") -> 200 to envelope("""{"signedOut":true}""")
            r.url.contains("/outings") -> 200 to outingJson
            else -> 404 to """{"schemaVersion":1,"error":{"code":"not_found","message":"Nothing there."}}"""
        }
    }

    private fun online(server: FakeServer = server()) = Harness(server, Settings(apiBaseUrl = "http://api.test"))

    // ---- Offline first ---------------------------------------------------------------------------------------------

    @Test fun startsOfflineAndNeverTouchesTheNetwork() {
        val h = Harness()
        val c = h.controller()
        assertFalse(c.state.value.isOnline)
        c.setOwnScore(1, 5)
        c.flushPending()
        c.refreshShared()
        assertTrue(c.signIn("a@b.co", "longenoughpassword").not())
        assertTrue(h.server.requests.isEmpty())
        assertEquals(5, c.state.value.round.scores[1])
        assertNotNull(c.state.value.notice) // the sign-in said why it could not
    }

    @Test fun localScorecardNeedsNoAccount() {
        val c = Harness().controller()
        c.startLocalOuting("downriver", listOf("Ben", " ", "Cal"))
        val local = c.state.value.localOuting!!
        assertEquals(listOf("You", "Ben", "Cal"), local.players.map { it.name })
        c.setOwnScore(1, 4)
        c.setLocalScore("p2", 1, 5)
        c.setLocalScore("p3", 1, 4)
        c.saveLocalGames(listOf(GameConfig(GameKind.SKINS, 200)))
        val d = c.state.value.display!!
        assertFalse(d.isShared)
        assertEquals("Gross (stroke index pending)", d.basisLabel)
        assertEquals(4, d.scores.getValue("you")[1])
        // Everyone scored hole 1: "you" and Cal tie at 4, so the skin carries and nothing is paid yet.
        assertEquals(0, d.net.values.sum())
        c.setLocalScore("p2", 2, 3); c.setLocalScore("p3", 2, 4); c.setOwnScore(2, 4)
        val after = c.state.value.display!!
        assertEquals(2 * 200 * 2, after.net.getValue("p2")) // two skins from two opponents
        assertEquals(-400, after.net.getValue("you"))
        assertEquals(-400, after.net.getValue("p3"))
        assertEquals(0, after.net.values.sum())
        assertEquals(2, after.transfers.size)
    }

    @Test fun localOutingMirrorsMyOwnPlayScores() {
        val c = Harness().controller()
        c.setOwnScore(3, 6)
        c.startLocalOuting("downriver", listOf("Ben"))
        assertEquals(6, c.state.value.localOuting!!.scores.getValue("you")[3])
        c.setOwnScore(4, 5)
        assertEquals(5, c.state.value.localOuting!!.scores.getValue("you")[4])
    }

    @Test fun localWolfIsScoredOnThePhone() {
        val c = Harness().controller()
        c.startLocalOuting("creek-at-qualchan", listOf("B", "C", "D"))
        c.saveLocalGames(listOf(GameConfig(GameKind.WOLF, 100)))
        for (hole in 1..18) {
            c.setOwnScore(hole, 4)
            for (id in listOf("p2", "p3", "p4")) c.setLocalScore(id, hole, 5)
            c.setWolfPick(hole, WolfPick("lone"))
        }
        val line = c.state.value.display!!.gameLines.single { it.kind == GameKind.WOLF }
        assertEquals(com.openscaffoldlabs.spokanegolf.core.GameStatus.SETTLED, line.status)
        assertEquals(0, line.net.values.sum())
        // "you" score 4 on every hole, everyone else 5, so "you" beat every lone wolf and win the most.
        assertEquals("you", line.net.entries.maxByOrNull { it.value }!!.key)
        assertTrue(line.net.getValue("you") > 0)
    }

    // ---- Settings and guardrails -----------------------------------------------------------------------------------

    @Test fun serverAddressIsValidated() {
        val h = Harness()
        val c = h.controller()
        assertNotNull(c.setApiBaseUrl("ftp://nope"))
        assertEquals("", c.state.value.settings.apiBaseUrl)
        assertNull(c.setApiBaseUrl(" http://10.0.2.2:8080/ "))
        assertEquals("http://10.0.2.2:8080", c.state.value.settings.apiBaseUrl)
        assertTrue(c.state.value.isOnline)
        assertNull(c.setApiBaseUrl(""))
        assertFalse(c.state.value.isOnline)
        assertEquals("", h.settingsStore.load().apiBaseUrl)
    }

    @Test fun changingServerForgetsTheSession() {
        val h = online()
        val c = h.controller()
        assertTrue(c.signIn("dale@example.org", "correct horse battery"))
        assertTrue(c.state.value.signedIn)
        assertNull(c.setApiBaseUrl("https://other.example.org"))
        assertFalse(c.state.value.signedIn)
        assertNull(h.tokens.session())
    }

    @Test fun onlyTheFourSpokaneCoursesAreAccepted() {
        val c = Harness().controller()
        c.selectCourse("pebble-beach")
        assertEquals("downriver", c.state.value.round.courseSlug)
        assertEquals("That is not one of the four City of Spokane municipal courses.", c.state.value.notice)
        c.selectCourse("esmeralda")
        assertEquals("esmeralda", c.state.value.round.courseSlug)
        c.startLocalOuting("Downriver", emptyList()) // not an exact match
        assertNull(c.state.value.localOuting)
        c.setHomeCourse("nope")
        assertNull(c.state.value.settings.homeCourse)
        c.setHomeCourse("indian-canyon")
        assertEquals("indian-canyon", c.state.value.settings.homeCourse)
    }

    @Test fun competitionModeNeedsAConfirmToTurnOffDuringARound() {
        val c = Harness().controller()
        c.setCompetitionMode(true)
        assertTrue(c.requestCompetitionMode(false)) // no round yet: free to switch
        c.setCompetitionMode(true)
        c.setOwnScore(1, 4)
        assertFalse(c.requestCompetitionMode(false))
        assertTrue(c.state.value.settings.competitionMode)
        c.setCompetitionMode(false) // what the confirm dialog does
        assertFalse(c.state.value.settings.competitionMode)
    }

    @Test fun roundIsKeptWithinRangeAndPersisted() {
        val h = Harness()
        val c = h.controller()
        c.selectHole(0); c.selectHole(19)
        assertEquals(1, c.state.value.round.hole)
        c.setOwnScore(1, 0); c.setOwnScore(1, 21); c.setOwnScore(19, 4)
        assertTrue(c.state.value.round.scores.isEmpty())
        c.setOwnScore(5, 7); c.selectHole(5)
        val again = h.controller().state.value.round
        assertEquals(5, again.hole)
        assertEquals(7, again.scores[5])
        c.setOwnScore(5, null)
        assertTrue(c.state.value.round.scores.isEmpty())
    }

    // ---- Bag -------------------------------------------------------------------------------------------------------

    @Test fun bagEditingValidatesCarries() {
        val c = Harness().controller()
        assertNull(c.setCarry(Club.IRON7, "155"))
        assertEquals(155, c.state.value.profile.bag.first { it.club == Club.IRON7 }.carryYards)
        assertEquals(false, c.state.value.profile.bag.first { it.club == Club.IRON7 }.isEstimate)
        assertNotNull(c.setCarry(Club.IRON7, "401"))
        assertNotNull(c.setCarry(Club.IRON7, "0"))
        assertNotNull(c.setCarry(Club.PUTTER, "5"))
        assertEquals(155, c.state.value.profile.bag.first { it.club == Club.IRON7 }.carryYards)
        c.removeClub(Club.IRON7)
        assertTrue(c.state.value.profile.bag.none { it.club == Club.IRON7 })
        c.addClub(Club.IRON7)
        assertEquals(1, c.state.value.profile.bag.count { it.club == Club.IRON7 })
        c.resetBag(HandicapRange.ZERO_TO_FIVE, 280)
        assertEquals(280, c.state.value.profile.bag.first().carryYards)
    }

    @Test fun bagSyncNeedsASignIn() {
        val c = online().controller()
        assertFalse(c.syncBag())
        assertEquals("Your bag is saved on this phone. Sign in to keep it on your account.", c.state.value.notice)
    }

    // ---- Account and shared outings --------------------------------------------------------------------------------

    @Test fun signInLoadsTheServerProfileAndBag() {
        val h = online()
        val c = h.controller()
        assertTrue(c.signIn("dale@example.org", "correct horse battery"))
        val s = c.state.value
        assertEquals("Dale", s.account!!.name)
        assertEquals("indian-canyon", s.settings.homeCourse)
        assertEquals(3, s.profile.bag.size)
        assertEquals("55555555-5555-4555-8555-555555555555", h.tokens.session()!!.golferId)
    }

    @Test fun badCredentialsShowThePlainServerMessage() {
        val h = online(server { if (it.contains("/auth/login")) 401 to """{"schemaVersion":1,"error":{"code":"unauthorized","message":"That email or password is incorrect."}}""" else null })
        val c = h.controller()
        assertFalse(c.signIn("a@b.co", "wrongpassword!"))
        assertEquals("That email or password is incorrect.", c.state.value.notice)
        assertFalse(c.state.value.signedIn)
    }

    @Test fun createAndJoinNeedASignIn() {
        val h = online()
        val c = h.controller()
        c.createSharedOuting("downriver")
        assertEquals("Sign in to share scores.", c.state.value.notice)
        c.joinSharedOuting("ab")
        assertEquals("Outing codes are 6 letters and numbers, like ABC-234.", c.state.value.notice)
        assertTrue(h.server.requests.isEmpty())
    }

    @Test fun joiningShowsTheLeaderboardAndSettlementFromTheServer() {
        val h = online()
        val c = h.controller()
        c.signIn("dale@example.org", "correct horse battery")
        c.joinSharedOuting("k7m-2pq")
        val d = c.state.value.display!!
        assertTrue(d.isShared)
        assertEquals("K7M2PQ", d.code)
        assertEquals(listOf("Ana", "Ben", "Cal", "Dee"), d.players.map { it.name })
        assertEquals(listOf(1, 1, 3, 4), d.leaderboard.map { it.rank })
        assertEquals("2 skins are carrying.", d.gameLines.first { it.kind == GameKind.SKINS }.message)
        assertEquals(0, d.net.values.sum())
        assertEquals("Gross (stroke index pending)", d.basisLabel)
        assertEquals("K7M2PQ", h.sharedStore.load()!!.code)
    }

    @Test fun scoresInASharedOutingGoThroughTheOutboxWithTheAuthorsToken() {
        val h = online()
        val c = h.controller()
        c.signIn("dale@example.org", "correct horse battery")
        c.joinSharedOuting("K7M2PQ")
        h.server.requests.clear()
        c.setOwnScore(4, 5)
        assertEquals(1, c.state.value.pendingScores)
        c.flushPending()
        val put = h.server.requests.single { it.url.endsWith("/scores") }
        assertEquals("PUT", put.method)
        assertEquals("""{"hole":4,"strokes":5}""", put.body!!.toString(Charsets.UTF_8))
        assertTrue(put.headers.getValue("Authorization").startsWith("Bearer "))
        assertEquals(0, c.state.value.pendingScores)
    }

    @Test fun offlineScoresWaitAndGoUpLater() {
        val h = online()
        val c = h.controller()
        c.signIn("dale@example.org", "correct horse battery")
        c.joinSharedOuting("K7M2PQ")
        val normal = h.server.route
        h.server.route = { null }
        c.setOwnScore(7, 4)
        c.flushPending()
        assertEquals(1, c.state.value.pendingScores)
        assertEquals(4, c.state.value.round.scores[7]) // the card on screen is already right
        h.server.route = normal
        h.now += 10 * 60_000
        c.flushPending()
        assertEquals(0, c.state.value.pendingScores)
    }

    @Test fun signOutForgetsTheSessionAndTheSharedOuting() {
        val h = online()
        val c = h.controller()
        c.signIn("dale@example.org", "correct horse battery")
        c.joinSharedOuting("K7M2PQ")
        h.server.route = { null }
        c.setOwnScore(2, 4)
        c.signOut()
        assertFalse(c.state.value.signedIn)
        assertNull(c.state.value.shared)
        assertNull(h.tokens.session())
        assertEquals(0, c.state.value.pendingScores)
        assertTrue(c.state.value.notice!!.contains("discarded"))
    }

    @Test fun serverErrorsNeverCrashTheApp() {
        val h = online(server { if (it.contains("/outings")) 500 to "oops" else null })
        val c = h.controller()
        c.signIn("dale@example.org", "correct horse battery")
        c.joinSharedOuting("K7M2PQ")
        assertNull(c.state.value.shared)
        assertNotNull(c.state.value.notice)
        h.server.route = { null }
        c.refreshShared()
        c.createSharedOuting("esmeralda")
        assertEquals(c.state.value.notice, "No connection right now. Your scores are saved and will go up when you are back online.")
    }

    @Test fun savedStateComesBackAfterARestart() {
        val h = Harness()
        val c = h.controller()
        c.selectCourse("indian-canyon"); c.selectHole(9); c.setOwnScore(9, 6)
        c.startLocalOuting("indian-canyon", listOf("Ben"))
        val again = h.controller().state.value
        assertEquals("indian-canyon", again.round.courseSlug)
        assertEquals(9, again.round.hole)
        assertEquals(2, again.localOuting!!.players.size)
        assertEquals(LocalOuting.YOU, again.localOuting.players.first().id)
    }

    @Test fun aStoredSessionWithoutATokenIsNotSignedIn() {
        val h = online()
        h.accountStore.save(com.openscaffoldlabs.spokanegolf.data.Account("g", "t", "a@b.co", "A"))
        assertFalse(h.controller().state.value.signedIn)
        h.tokens.save(StoredSession("tok", "g", "t"))
        assertTrue(h.controller().state.value.signedIn)
    }
}
