package com.openscaffoldlabs.spokanegolf.state

import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourses
import com.openscaffoldlabs.spokanegolf.core.journal.ShotJournal
import com.openscaffoldlabs.spokanegolf.core.voice.OnboardingIntake
import com.openscaffoldlabs.spokanegolf.core.voice.ShotDraft
import com.openscaffoldlabs.spokanegolf.core.voice.TypicalMiss
import com.openscaffoldlabs.spokanegolf.data.JsonFileStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ShotJournalStateTest {
    @get:Rule val folder = TemporaryFolder()

    private fun journalWithOneShot() = ShotJournal().appendShot(ShotDraft(2, Club.IRON6, yardsToPinBefore = 165), 1L).journal

    @Test fun stagedJournalIsVisibleAtOnceAndSavedWhenPersisted() {
        val h = Harness()
        val c = h.controller()
        c.stageJournal(journalWithOneShot())
        assertEquals(1, c.state.value.journal.activeShots().size)
        assertTrue("nothing is written until persist runs", h.journalStore.load().isEmpty)
        c.persistJournal()
        assertEquals(1, h.journalStore.load().activeShots().size)
    }

    @Test fun theJournalComesBackAfterTheAppRestarts() {
        val file = java.io.File(folder.root, "shot-journal.json")
        val store = { JsonFileStore(file, ShotJournal.serializer()) { ShotJournal() } }
        val first = journalWithOneShot().appendNote(2, "windy", 2L).journal
        store().save(first)
        val h = Harness().also { it.journalStore.save(store().load()) }
        val c = h.controller()
        assertEquals(first, c.state.value.journal)
        assertEquals(listOf("windy"), c.state.value.journal.activeNotes(2))
    }

    @Test fun startingANewRoundClearsTheJournalOnScreenAndOnDisk() {
        val h = Harness()
        val c = h.controller()
        c.stageJournal(journalWithOneShot())
        c.persistJournal()
        c.newRound()
        assertTrue(c.state.value.journal.isEmpty)
        assertTrue(h.journalStore.load().isEmpty)
    }

    @Test fun switchingCourseStartsAFreshRoundAndClearsTheJournal() {
        val h = Harness()
        val c = h.controller()
        c.stageJournal(journalWithOneShot())
        c.persistJournal()
        c.selectCourse(SpokaneCourses.all.first { it.slug != c.state.value.round.courseSlug }.slug)
        assertTrue(c.state.value.journal.isEmpty)
        assertTrue(h.journalStore.load().isEmpty)
    }

    @Test fun voiceSetupSetsRangeCourseMissAndRebuildsTheBagAroundTheDriver() {
        val h = Harness()
        val c = h.controller()
        c.applyVoiceIntake(
            OnboardingIntake(handicap = 14, handicapRange = HandicapRange.ELEVEN_TO_FIFTEEN, course = SpokaneCourses.bySlug("esmeralda"), driverYards = 240, typicalMiss = TypicalMiss.RIGHT),
        )
        val profile = c.state.value.profile
        assertEquals(HandicapRange.ELEVEN_TO_FIFTEEN, profile.handicapRange)
        assertEquals(TypicalMiss.RIGHT, profile.typicalMiss)
        assertEquals(240, profile.bag.first { it.club == Club.DRIVER }.carryYards)
        assertEquals(false, profile.bag.first { it.club == Club.DRIVER }.isEstimate)
        assertEquals("esmeralda", c.state.value.settings.homeCourse)
        assertEquals("saved on the phone", HandicapRange.ELEVEN_TO_FIFTEEN, h.profileStore.load().handicapRange)
    }

    @Test fun voiceSetupChangesOnlyWhatWasHeard() {
        val h = Harness()
        val c = h.controller()
        val bagBefore = c.state.value.profile.bag
        c.applyVoiceIntake(OnboardingIntake(typicalMiss = TypicalMiss.LEFT))
        assertEquals(bagBefore, c.state.value.profile.bag)
        assertNull(c.state.value.profile.handicapRange)
        assertNull(c.state.value.settings.homeCourse)
        assertEquals(TypicalMiss.LEFT, c.state.value.profile.typicalMiss)
    }

    @Test fun theFirstRunVoiceIntroIsMarkedSeenOnce() {
        val h = Harness()
        val c = h.controller()
        assertEquals(false, c.state.value.settings.voiceIntroSeen)
        c.markVoiceIntroSeen()
        assertEquals(true, c.state.value.settings.voiceIntroSeen)
        assertEquals(true, h.settingsStore.load().voiceIntroSeen)
    }
}
