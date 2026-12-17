package com.openscaffoldlabs.spokanegolf.state

import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.DefaultBag
import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.api.ApiJson
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceHandicap
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupField
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupValues
import com.openscaffoldlabs.spokanegolf.core.voice.TypicalMiss
import com.openscaffoldlabs.spokanegolf.data.LocalProfile
import com.openscaffoldlabs.spokanegolf.data.Settings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class InitialSetupTest {
    private val full = VoiceSetupValues(
        name = "Dale", coursePassID = "1234", handicap = VoiceHandicap.fromTenths(124), homeCourse = "downriver",
        driverYards = 250, typicalMiss = TypicalMiss.RIGHT, favoriteGames = listOf(GameKind.NASSAU, GameKind.SKINS),
    )

    @Test fun aBrandNewPhoneNeedsSetupAndAFinishedOneDoesNot() {
        assertTrue(AppState().needsInitialSetup)
        assertFalse(AppState(settings = Settings(initialSetupDone = true)).needsInitialSetup)
    }

    @Test fun aPhoneThatAlreadyHasAProfileIsNeverSentToSetup() {
        assertFalse(AppState(profile = LocalProfile(name = "Sam")).needsInitialSetup)
        assertFalse(AppState(profile = LocalProfile(coursePassID = "A1B2")).needsInitialSetup)
        assertFalse(AppState(profile = LocalProfile(handicapRange = HandicapRange.SIX_TO_TEN)).needsInitialSetup)
    }

    @Test fun savedFilesFromBeforeSetupExistedStillLoad() {
        val settings = ApiJson.json.decodeFromString(Settings.serializer(), """{"homeCourse":"downriver","competitionMode":true}""")
        assertFalse(settings.initialSetupDone)
        val profile = ApiJson.json.decodeFromString(LocalProfile.serializer(), """{"name":"Sam","handicapRange":"sixToTen"}""")
        assertEquals(emptyList<GameKind>(), profile.favoriteGames)
        assertFalse(AppState(settings = settings, profile = profile).needsInitialSetup)
    }

    @Test fun finishingSetupSavesEveryCapturedFieldAndMarksItDone() {
        val h = Harness()
        val c = h.controller()
        c.applyInitialSetup(full)
        val state = c.state.value
        assertEquals("Dale", state.profile.name)
        assertEquals("1234", state.profile.coursePassID)
        assertEquals(HandicapRange.ELEVEN_TO_FIFTEEN, state.profile.handicapRange)
        assertEquals("downriver", state.settings.homeCourse)
        assertEquals(TypicalMiss.RIGHT, state.profile.typicalMiss)
        assertEquals(listOf(GameKind.NASSAU, GameKind.SKINS), state.profile.favoriteGames)
        val driver = state.profile.bag.first { it.club == Club.DRIVER }
        assertEquals(250, driver.carryYards)
        assertFalse(driver.isEstimate)
        assertTrue(state.settings.initialSetupDone)
        assertFalse(state.needsInitialSetup)
        // And it reached the stores, so it survives a restart.
        assertEquals("Dale", h.profileStore.load().name)
        assertTrue(h.settingsStore.load().initialSetupDone)
    }

    @Test fun skippingEveryQuestionKeepsTheDefaultsButFinishesSetup() {
        val c = Harness().controller()
        c.applyInitialSetup(VoiceSetupValues().skipping(VoiceSetupField.PASS_ID))
        val state = c.state.value
        assertEquals("", state.profile.name)
        assertNull(state.profile.coursePassID)
        assertNull(state.profile.handicapRange)
        assertNull(state.settings.homeCourse)
        assertEquals(DefaultBag.standard, state.profile.bag)
        assertTrue(state.settings.initialSetupDone)
    }

    @Test fun aCarryTheGolferSetThemselvesSurvivesLaterSetup() {
        val c = Harness().controller()
        assertNull(c.setCarry(Club.DRIVER, "230"))
        c.applyInitialSetup(VoiceSetupValues(handicap = VoiceHandicap.fromTenths(80)))
        val driver = c.state.value.profile.bag.first { it.club == Club.DRIVER }
        assertEquals(230, driver.carryYards)
        assertFalse(driver.isEstimate)
        assertEquals(HandicapRange.SIX_TO_TEN, c.state.value.profile.handicapRange)
    }

    @Test fun anEmptyGameListMeansNoFavorites() {
        val c = Harness().controller()
        c.applyInitialSetup(VoiceSetupValues(favoriteGames = emptyList()))
        assertEquals(emptyList<GameKind>(), c.state.value.profile.favoriteGames)
    }

    @Test fun onlyAFourCityCourseSlugIsSaved() {
        val c = Harness().controller()
        c.applyInitialSetup(VoiceSetupValues(homeCourse = "augusta-national"))
        assertNull(c.state.value.settings.homeCourse)
    }

    @Test fun markingDoneTwiceChangesNothingTheSecondTime() {
        val c = Harness().controller()
        c.markInitialSetupDone()
        val before = c.state.value.settings
        c.markInitialSetupDone()
        assertEquals(before, c.state.value.settings)
    }
}
