package com.openscaffoldlabs.spokanegolf.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.openscaffoldlabs.spokanegolf.core.ClubRecommender
import com.openscaffoldlabs.spokanegolf.core.CompetitionGate
import com.openscaffoldlabs.spokanegolf.core.CompetitionMode
import com.openscaffoldlabs.spokanegolf.core.GreenDistanceCalculator
import com.openscaffoldlabs.spokanegolf.core.GreenDistances
import com.openscaffoldlabs.spokanegolf.core.Scoring
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourse
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourses
import com.openscaffoldlabs.spokanegolf.core.journal.ShotJournal
import com.openscaffoldlabs.spokanegolf.core.voice.DistanceReading
import com.openscaffoldlabs.spokanegolf.core.voice.OnboardingIntake
import com.openscaffoldlabs.spokanegolf.core.voice.StandingsLines
import kotlinx.coroutines.launch
import com.openscaffoldlabs.spokanegolf.voice.JournalCommit
import com.openscaffoldlabs.spokanegolf.voice.ScoreResult
import com.openscaffoldlabs.spokanegolf.voice.VoiceHost
import com.openscaffoldlabs.spokanegolf.state.AppState
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.components.Body
import com.openscaffoldlabs.spokanegolf.ui.components.Heading
import com.openscaffoldlabs.spokanegolf.ui.components.Label
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.Rule
import com.openscaffoldlabs.spokanegolf.ui.components.ScreenTitle
import com.openscaffoldlabs.spokanegolf.ui.components.Stepper
import com.openscaffoldlabs.spokanegolf.ui.components.TwoPane
import com.openscaffoldlabs.spokanegolf.ui.components.YbButton
import com.openscaffoldlabs.spokanegolf.ui.components.YbCard
import com.openscaffoldlabs.spokanegolf.ui.components.YbChip
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton
import com.openscaffoldlabs.spokanegolf.ui.components.ConfirmDialog
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import com.openscaffoldlabs.spokanegolf.ui.survey.CourseSurveySection

/**
 * The Play tab: a full-bleed satellite hole HUD (see [HolePlayHudScreen]). Location stays off on this screen: no
 * permission request, no location layer, distances come from the mapped tee line.
 */
@Composable
fun PlayScreen(viewModel: AppViewModel, state: AppState, onBack: () -> Unit = {}) {
    HolePlayHudScreen(viewModel, state, onBack)
}

/** Plays the part of the iPhone Voice Caddie's view of the round: flat state read from the app, writes sent to the app. */
internal class PlayVoiceHost : VoiceHost {
    lateinit var viewModel: AppViewModel
    lateinit var state: AppState
    lateinit var course: SpokaneCourse
    var distances: GreenDistances? = null
    var weakGps: Boolean = false

    override val competitionMode get() = state.settings.competitionMode
    override val currentHole get() = state.round.hole
    override val currentPar get() = course.hole(state.round.hole)?.par
    override val bagClubs get() = state.profile.bag.map { it.club }
    override fun distanceReading() = DistanceReading(distances, isWeakGps = weakGps)
    override fun suggestedClub() = distances?.let { ClubRecommender.recommend(state.profile.bag, it.center, competitionMode) }
    override fun standingsLines() = StandingsLines.lines(state.display?.leaderboard.orEmpty())
    override fun scoreFor(hole: Int) = state.round.scores[hole]
    override val roundGeneration get() = viewModel.controller.roundGeneration
    override fun setScore(hole: Int, strokes: Int?, roundGeneration: Long, done: (ScoreResult) -> Unit) {
        viewModel.scope.launch {
            done(viewModel.ask { changeOwnScoreIn(roundGeneration, hole, strokes) })
            viewModel.net { flushPending() }
        }
    }
    override fun selectHole(hole: Int) = viewModel.local { selectHole(hole) }
    override val journal get() = viewModel.state.value.journal
    override fun commitJournal(issuedIn: Long, edit: (ShotJournal) -> ShotJournal?, done: (JournalCommit) -> Unit) {
        viewModel.scope.launch { done(viewModel.ask { commitJournalIn(issuedIn, edit) }) }
    }
    override fun applyIntake(intake: OnboardingIntake, done: (String?) -> Unit) {
        viewModel.scope.launch { done(viewModel.ask { applyVoiceIntake(intake) }) }
    }
    override fun needsConfirmToTurnCompetitionOff() = CompetitionMode.needsConfirmToTurnOff(competitionMode, state.roundInProgress)
    override fun applyCompetitionMode(on: Boolean) = viewModel.local { setCompetitionMode(on) }
}


/** Shots and notes logged by voice for this hole, in the order they were said. Hidden until there is one. */
@Composable
internal fun LoggedShotsCard(journal: ShotJournal, hole: Int) {
    val shots = journal.activeShots(hole)
    val notes = journal.activeNotes(hole)
    if (shots.isEmpty() && notes.isEmpty()) return
    YbCard {
        Heading("Logged on hole $hole")
        shots.forEachIndexed { i, shot -> Body("${i + 1}. ${shot.summary.ifEmpty { "Shot" }}") }
        for (note in notes) Quiet("Note: $note")
        Quiet("Say \"undo\" to take back the last one. Saved on this phone only.")
    }
}

@Composable
fun CourseChips(selected: String?, onPick: (String) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (pair in SpokaneCourses.all.chunked(2)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (c in pair) YbChip(c.displayName, c.slug == selected, { onPick(c.slug) }, Modifier.weight(1f))
                if (pair.size == 1) Row(Modifier.weight(1f)) {}
            }
        }
    }
}

