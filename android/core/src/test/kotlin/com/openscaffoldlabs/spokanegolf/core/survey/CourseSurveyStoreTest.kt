package com.openscaffoldlabs.spokanegolf.core.survey

import com.openscaffoldlabs.spokanegolf.core.CompetitionGate
import com.openscaffoldlabs.spokanegolf.core.api.ApiException
import com.openscaffoldlabs.spokanegolf.core.api.SurveyElevation
import com.openscaffoldlabs.spokanegolf.core.api.SurveyGreen
import com.openscaffoldlabs.spokanegolf.core.api.SurveyGreenGrid
import com.openscaffoldlabs.spokanegolf.core.api.SurveyHoleMap
import com.openscaffoldlabs.spokanegolf.core.api.SurveySource
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class CourseSurveyStoreTest {
    /** A scripted server that counts every call that would have gone out. */
    private class FakeSource : SurveySource {
        val calls = mutableListOf<String>()
        var map: () -> SurveyHoleMap = { SurveyFixtures.hole() }
        var green: () -> SurveyGreen = {
            SurveyGreen(SurveyGreenGrid(1, 1, SurveyGreenGrid.CellSize(1.0, 1.0), heightsCm = listOf(listOf(0)), greenMask = listOf("1")))
        }
        var elevation: () -> SurveyElevation = { SurveyFixtures.elevation() }
        override fun surveyHoleMap(courseSlug: String, hole: Int): SurveyHoleMap { calls += "map $courseSlug $hole"; return map() }
        override fun surveyGreen(courseSlug: String, hole: Int): SurveyGreen { calls += "green $courseSlug $hole"; return green() }
        override fun surveyElevation(courseSlug: String, hole: Int): SurveyElevation { calls += "elevation $courseSlug $hole"; return elevation() }
    }

    private fun notFound() = ApiException.Server(404, "surveys_no_data", "No survey for this hole.")

    @Test fun competitionModeLocksBeforeAnyNetworkCall() {
        val source = FakeSource()
        val store = CourseSurveyStore()
        for (course in listOf("downriver", "esmeralda", "indian-canyon", "creek-at-qualchan")) for (hole in 1..18) {
            assertEquals(SurveyState.CompetitionLocked, store.load(course, hole, competitionMode = true, source = source, hasServer = true, sessionKey = "g1"))
        }
        assertEquals("not one request in Competition Mode", emptyList<String>(), source.calls)
        assertEquals(SurveyState.CompetitionLocked, store.peek("downriver", 1, competitionMode = true, signedIn = true, hasServer = true, sessionKey = "g1"))
        assertFalse(CompetitionGate.allows(CompetitionGate.Feature.COURSE_SURVEYS, true))
    }

    @Test fun aLoadedHoleIsHiddenTheMomentCompetitionModeTurnsOn() {
        val source = FakeSource()
        val store = CourseSurveyStore()
        assertTrue(store.load("downriver", 7, false, source, true, "g1") is SurveyState.Loaded)
        assertEquals(SurveyState.CompetitionLocked, store.load("downriver", 7, true, source, true, "g1"))
        assertEquals(SurveyState.CompetitionLocked, store.peek("downriver", 7, true, true, true, "g1"))
        assertEquals(3, source.calls.size)
    }

    @Test fun loadsMapGreenAndElevationOnceAndCachesThem() {
        val source = FakeSource()
        val store = CourseSurveyStore()
        val first = store.load("indian-canyon", 4, false, source, true, "g1") as SurveyState.Loaded
        assertEquals(listOf("map indian-canyon 4", "green indian-canyon 4", "elevation indian-canyon 4"), source.calls)
        val again = store.load("indian-canyon", 4, false, source, true, "g1")
        assertSame(first, again)
        assertEquals(3, source.calls.size)
        assertSame(first, store.peek("indian-canyon", 4, false, true, true, "g1"))
    }

    @Test fun elevationNotFoundOnlyDropsTheHeightTags() {
        val source = FakeSource().apply { elevation = { throw notFound() } }
        val state = CourseSurveyStore().load("downriver", 9, false, source, true, "g1") as SurveyState.Loaded
        assertNull(state.elevation)
        assertTrue(state.green != null)
        assertTrue(SurveyOverlayPlan.build(state.map, state.elevation) != null)
    }

    @Test fun anyElevationOrGreenFailureStillShowsTheMap() {
        val source = FakeSource().apply {
            green = { throw ApiException.Offline() }
            elevation = { throw ApiException.InvalidResponse() }
        }
        val state = CourseSurveyStore().load("esmeralda", 2, false, source, true, "g1") as SurveyState.Loaded
        assertNull(state.green)
        assertNull(state.elevation)
    }

    @Test fun mapFailuresBecomeQuietReasons() {
        val cases = listOf(
            notFound() to SurveyState.Reason.NO_DATA,
            ApiException.Server(503, "surveys_budget_exhausted", "x") to SurveyState.Reason.BUDGET_EXHAUSTED,
            ApiException.Server(503, "surveys_disabled", "x") to SurveyState.Reason.DISABLED,
            ApiException.Server(500, "surveys_misconfigured", "x") to SurveyState.Reason.MISCONFIGURED,
            ApiException.Server(500, "internal", "x") to SurveyState.Reason.OTHER,
            ApiException.Offline() to SurveyState.Reason.OFFLINE,
            ApiException.NotSignedIn() to SurveyState.Reason.DISABLED,
            ApiException.InvalidResponse() to SurveyState.Reason.OTHER,
        )
        for ((error, reason) in cases) {
            val source = FakeSource().apply { map = { throw error } }
            assertEquals(SurveyState.Unavailable(reason), CourseSurveyStore().load("downriver", 1, false, source, true, "g1"))
            assertEquals("no green or elevation call after the map fails", 1, source.calls.size)
        }
    }

    @Test fun noDataIsRememberedButOfflineIsRetried() {
        val source = FakeSource().apply { map = { throw notFound() } }
        val store = CourseSurveyStore()
        store.load("downriver", 3, false, source, true, "g1")
        store.load("downriver", 3, false, source, true, "g1")
        assertEquals(1, source.calls.size)
        val offline = FakeSource().apply { map = { throw ApiException.Offline() } }
        store.load("esmeralda", 3, false, offline, true, "g1")
        store.load("esmeralda", 3, false, offline, true, "g1")
        assertEquals(2, offline.calls.size)
    }

    @Test fun signedOutOrNoServerAsksForNothing() {
        val store = CourseSurveyStore()
        assertEquals(SurveyState.NotConfigured(true), store.load("downriver", 1, false, null, hasServer = true, sessionKey = null))
        assertEquals(SurveyState.NotConfigured(false), store.load("downriver", 1, false, null, hasServer = false, sessionKey = null))
        assertEquals(SurveyState.NotConfigured(true), store.peek("downriver", 1, false, signedIn = false, hasServer = true, sessionKey = null))
    }

    @Test fun onlyTheFourSpokaneCoursesAndEighteenHolesAreEverAskedFor() {
        val source = FakeSource()
        val store = CourseSurveyStore()
        for ((course, hole) in listOf("not-a-course" to 1, "" to 1, "downriver" to 0, "downriver" to 19, "Downriver" to 1)) {
            assertEquals(SurveyState.Unavailable(SurveyState.Reason.NO_DATA), store.load(course, hole, false, source, true, "g1"))
        }
        assertEquals(emptyList<String>(), source.calls)
    }

    @Test fun aDifferentSignInReloads() {
        val source = FakeSource()
        val store = CourseSurveyStore()
        store.load("downriver", 7, false, source, true, "g1")
        assertEquals(SurveyState.Loading, store.peek("downriver", 7, false, true, true, "g2"))
        store.load("downriver", 7, false, source, true, "g2")
        assertEquals(6, source.calls.size)
        store.clear()
        assertEquals(SurveyState.Loading, store.peek("downriver", 7, false, true, true, "g2"))
    }

    @Test fun everyReasonHasAPlainNoteWithoutServerJargon() {
        for (reason in SurveyState.Reason.entries) {
            val note = CourseSurveyStore.note(reason)
            assertTrue(note.isNotBlank())
            assertFalse(note.contains("surveys_"))
        }
        assertFalse("a bad server key is not called turned off", CourseSurveyStore.note(SurveyState.Reason.MISCONFIGURED).contains("turned off"))
    }
}
