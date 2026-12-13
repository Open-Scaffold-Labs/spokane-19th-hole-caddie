package com.openscaffoldlabs.spokanegolf.voice

import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.GreenDistances
import com.openscaffoldlabs.spokanegolf.core.journal.ShotJournal
import com.openscaffoldlabs.spokanegolf.core.voice.DistanceReading
import com.openscaffoldlabs.spokanegolf.core.voice.OnboardingIntake

/** A phone-less stand-in for the app, shared by the controller tests and the screenshot test. */
internal class FakeVoiceHost(override var competitionMode: Boolean = false, override var currentPar: Int? = 4) : VoiceHost {
    override var currentHole = 3
    override val bagClubs = listOf(Club.DRIVER, Club.IRON7, Club.PUTTER)
    var distances: GreenDistances? = GreenDistances(142, 150, 158, GreenDistances.Source.GPS)
    var weak = false
    var club: Club? = Club.IRON7
    var clubLookups = 0
    var standings = emptyList<String>()
    val scores = mutableMapOf<Int, Int>()
    var confirmNeeded = false

    override fun distanceReading() = DistanceReading(distances, isWeakGps = weak)
    override fun suggestedClub(): Club? { clubLookups += 1; return club }
    override fun standingsLines() = standings
    override fun scoreFor(hole: Int) = scores[hole]
    override fun setScore(hole: Int, strokes: Int?) { if (strokes == null) scores.remove(hole) else scores[hole] = strokes }
    override fun selectHole(hole: Int) { currentHole = hole }
    override var journal = ShotJournal()
    override fun saveJournal(journal: ShotJournal) { this.journal = journal }
    val intakes = mutableListOf<OnboardingIntake>()
    override fun applyIntake(intake: OnboardingIntake) { intakes += intake }
    override fun needsConfirmToTurnCompetitionOff() = confirmNeeded
    override fun applyCompetitionMode(on: Boolean) { competitionMode = on }
}
