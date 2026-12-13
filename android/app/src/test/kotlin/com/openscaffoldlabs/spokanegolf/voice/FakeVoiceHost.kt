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
    /** When true, score writes wait in [pendingWrites] until a test completes them, like the app's background lane. */
    var deferScores = false
    val pendingWrites = ArrayDeque<() -> Unit>()

    /** When true, clearing a score is refused, like a score already sent to a shared outing. */
    var refuseClears = false

    override var roundGeneration = 0L
    override fun setScore(hole: Int, strokes: Int?, roundGeneration: Long, done: (ScoreResult) -> Unit) {
        val write = {
            val previous = scores[hole]
            if (roundGeneration != this.roundGeneration) {
                done(ScoreResult(false, null, VoiceCaddieController.ROUND_CHANGED))
            } else if (strokes == null && refuseClears) {
                done(ScoreResult(false, previous, SHARED_REFUSAL))
            } else {
                if (strokes == null) scores.remove(hole) else scores[hole] = strokes
                done(ScoreResult(true, previous))
            }
        }
        if (deferScores) pendingWrites.addLast(write) else write()
    }

    fun completeNextWrite() = pendingWrites.removeFirst()()
    override fun selectHole(hole: Int) { currentHole = hole }
    override var journal = ShotJournal()

    /** When true, journal commits wait in [pendingCommits] until a test runs them, so a round change can land first. */
    var deferJournal = false
    val pendingCommits = ArrayDeque<() -> Unit>()
    override fun commitJournal(issuedIn: Long, edit: (ShotJournal) -> ShotJournal?, done: (JournalCommit) -> Unit) {
        // Stands in for the app's local lane: the check, the edit and the save run together.
        val run = {
            if (issuedIn != roundGeneration) done(JournalCommit.STALE)
            else {
                val next = edit(journal)
                if (next == null) done(JournalCommit.NOTHING) else { journal = next; done(JournalCommit.SAVED) }
            }
        }
        if (deferJournal) pendingCommits.addLast(run) else run()
    }
    fun completeNextCommit() = pendingCommits.removeFirst()()
    val intakes = mutableListOf<OnboardingIntake>()
    override fun applyIntake(intake: OnboardingIntake, done: (String?) -> Unit) { intakes += intake; done(null) }
    override fun needsConfirmToTurnCompetitionOff() = confirmNeeded
    override fun applyCompetitionMode(on: Boolean) { competitionMode = on }

    companion object {
        const val SHARED_REFUSAL = "A shared score cannot be removed once it is sent, but you can change it."
    }
}
