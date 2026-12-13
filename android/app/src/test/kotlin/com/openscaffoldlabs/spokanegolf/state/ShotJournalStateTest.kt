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

class VoiceSetupBagTest {
    private fun custom(c: AppController) {
        c.setCarry(Club.IRON7, "150")
        c.setCarry(Club.SAND_WEDGE, "70")
    }

    @Test fun f3_aHeardDriverKeepsClubDistancesTheGolferSetThemselves() {
        val c = Harness().controller()
        c.resetBag(HandicapRange.ELEVEN_TO_FIFTEEN, 230)
        custom(c)
        val note = c.applyVoiceIntake(OnboardingIntake(handicapRange = HandicapRange.ELEVEN_TO_FIFTEEN, driverYards = 260))
        val bag = c.state.value.profile.bag
        assertEquals(260, bag.first { it.club == Club.DRIVER }.carryYards)
        assertEquals(150, bag.first { it.club == Club.IRON7 }.carryYards)
        assertEquals(70, bag.first { it.club == Club.SAND_WEDGE }.carryYards)
        assertEquals(false, bag.first { it.club == Club.IRON7 }.isEstimate)
        assertEquals(true, bag.first { it.club == Club.IRON8 }.isEstimate)
        assertEquals(true, bag.first { it.club == Club.WOOD3 }.carryYards!! > 200)
        assertEquals("Driver set to 260 yards, other estimates updated. Your own distances for 2 clubs were kept.", note)
    }

    @Test fun f3_aNewRangeKeepsOwnClubsEvenOnesTheNewRangeDoesNotList() {
        val c = Harness().controller()
        c.resetBag(HandicapRange.ZERO_TO_FIVE, 270) // lists the 4 iron
        c.setCarry(Club.IRON4, "190")
        c.setCarry(Club.IRON7, "150")
        val note = c.applyVoiceIntake(OnboardingIntake(handicapRange = HandicapRange.SIXTEEN_TO_TWENTY))
        val bag = c.state.value.profile.bag
        assertEquals(190, bag.first { it.club == Club.IRON4 }.carryYards)
        assertEquals(150, bag.first { it.club == Club.IRON7 }.carryYards)
        assertEquals(270, bag.first { it.club == Club.DRIVER }.carryYards)
        assertEquals(Club.PUTTER, bag.last().club)
        assertEquals("Estimated distances updated for your new range. Your own distances for 3 clubs were kept.", note)
    }

    @Test fun g3_aDriverHeardWithNoRangeAppliesTheDriverOnTheDefaultRangeAndSaysSo() {
        val c = Harness().controller()
        assertNull(c.state.value.profile.handicapRange)
        val note = c.applyVoiceIntake(OnboardingIntake(driverYards = 250))
        assertEquals(250, c.state.value.profile.bag.first { it.club == Club.DRIVER }.carryYards)
        assertEquals("Driver set to 250 yards, other estimates updated for the 11 to 15 range until you set your handicap.", note)
    }

    @Test fun f3_nothingHeardAboutTheBagLeavesItAndSaysNothing() {
        val c = Harness().controller()
        val before = c.state.value.profile.bag
        assertNull(c.applyVoiceIntake(OnboardingIntake(typicalMiss = TypicalMiss.LEFT)))
        assertEquals(before, c.state.value.profile.bag)
    }

    @Test fun s23_aVoiceScoreFromBeforeANewRoundOrCourseSwitchIsDropped() {
        val c = Harness().controller()
        val issuedIn = c.roundGeneration
        c.changeOwnScoreIn(issuedIn, 3, 5).also { assertTrue(it.applied) }
        c.newRound()
        val late = c.changeOwnScoreIn(issuedIn, 4, 6)
        assertTrue(!late.applied)
        assertEquals(com.openscaffoldlabs.spokanegolf.voice.VoiceCaddieController.ROUND_CHANGED, late.reason)
        assertTrue(c.state.value.round.scores.isEmpty())

        val beforeSwitch = c.roundGeneration
        c.selectCourse(SpokaneCourses.all.first { it.slug != c.state.value.round.courseSlug }.slug)
        assertTrue(!c.changeOwnScoreIn(beforeSwitch, 2, 4).applied)
        assertTrue(c.state.value.round.scores.isEmpty())
        assertTrue(c.changeOwnScoreIn(c.roundGeneration, 2, 4).applied)
    }

    @Test fun b_aJournalWriteFromBeforeARoundChangeIsRefusedAndNothingIsSaved() {
        val h = Harness()
        val c = h.controller()
        val issuedIn = c.roundGeneration
        assertEquals(com.openscaffoldlabs.spokanegolf.voice.JournalCommit.SAVED, c.commitJournalIn(issuedIn) { it.appendShot(ShotDraft(2, Club.IRON6, yardsToPinBefore = 165), 1L).journal })
        assertEquals(1, h.journalStore.load().activeShots().size)
        c.newRound()
        val late = c.commitJournalIn(issuedIn) { it.appendNote(2, "old round", 3L).journal }
        assertEquals(com.openscaffoldlabs.spokanegolf.voice.JournalCommit.STALE, late)
        assertTrue(c.state.value.journal.isEmpty)
        assertTrue(h.journalStore.load().isEmpty)
        assertEquals(com.openscaffoldlabs.spokanegolf.voice.JournalCommit.NOTHING, c.commitJournalIn(c.roundGeneration) { null })
    }
}
