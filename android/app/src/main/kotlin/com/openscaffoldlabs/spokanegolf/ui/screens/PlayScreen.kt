package com.openscaffoldlabs.spokanegolf.ui.screens

import android.Manifest
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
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
import androidx.compose.ui.platform.LocalContext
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
import com.openscaffoldlabs.spokanegolf.location.Fix
import com.openscaffoldlabs.spokanegolf.location.LocationPolicy
import com.openscaffoldlabs.spokanegolf.location.LocationProvider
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

/**
 * The Play tab, as on the iPhone: the hole card (distances, score, Voice Caddie) or Swing Coach, chosen with the switch at
 * the top. Swing Coach is locked while Competition Mode is on; the lock comes from core, not from this screen.
 */
@Composable
fun PlayScreen(viewModel: AppViewModel, state: AppState) {
    var swingChosen by rememberSaveable { mutableStateOf(false) }
    val competition = state.settings.competitionMode
    val locked = CompetitionGate.swingCoachLocked(competition)
    // Turning Competition Mode on drops Swing Coach and any clip held in memory, as on the iPhone.
    LaunchedEffect(locked) {
        if (locked) {
            swingChosen = false
            viewModel.swingCoach.showSample()
        }
    }
    val switcher: @Composable ColumnScope.() -> Unit = { CaddieModeSwitcher(swingChosen) { swingChosen = it } }
    when {
        swingChosen && locked -> SwingCoachLocked(
            onBack = { swingChosen = false },
            switcher = switcher,
            badge = { CompetitionBadge(viewModel, state) },
        )
        swingChosen -> SwingCoachScreen(viewModel, switcher)
        else -> HoleCardScreen(viewModel, state, switcher)
    }
}

@Composable
private fun CaddieModeSwitcher(swing: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        YbChip("Hole card", !swing, { onChange(false) }, Modifier.weight(1f))
        YbChip("Swing Coach", swing, { onChange(true) }, Modifier.weight(1f))
    }
}

/** Plays the part of the iPhone Voice Caddie's view of the round: flat state read from the app, writes sent to the app. */
private class PlayVoiceHost : VoiceHost {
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

@Composable
private fun HoleCardScreen(viewModel: AppViewModel, state: AppState, switcher: @Composable ColumnScope.() -> Unit) {
    val course = SpokaneCourses.bySlug(state.round.courseSlug) ?: SpokaneCourses.all.first()
    val hole = state.round.hole
    val info = course.hole(hole)

    // Location: asked for only here, explained first, and stopped when this tab leaves the screen.
    val context = LocalContext.current
    val provider = remember { LocationProvider(context) }
    var hasPermission by remember { mutableStateOf(provider.hasPermission()) }
    var fix by remember { mutableStateOf<Fix?>(null) }
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    val permissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        hasPermission = provider.hasPermission()
    }
    DisposableEffect(hasPermission) {
        if (hasPermission) provider.start { fix = it }
        onDispose { provider.stop() }
    }
    LaunchedEffect(Unit) {
        while (true) {
            now = System.currentTimeMillis()
            kotlinx.coroutines.delay(3_000)
        }
    }
    val reading = LocationPolicy.evaluate(fix, now)
    val onCourse = (reading as? LocationPolicy.Reading.Good)?.let { GreenDistanceCalculator.isOnCourse(it.point, course) } == true
    val gpsPoint = (reading as? LocationPolicy.Reading.Good)?.point?.takeIf { onCourse }
    val distances = GreenDistanceCalculator.best(gpsPoint, course, hole)
    var askNewRound by rememberSaveable { mutableStateOf(false) }
    var askClearShared by rememberSaveable { mutableStateOf(false) }

    TwoPane(
        left = {
            ScreenTitle("Play", "${course.displayName}, hole $hole of 18")
            switcher()
            CompetitionBadge(viewModel, state)
            YbCard {
                Label("Course")
                CourseChips(course.slug) { viewModel.local { selectCourse(it) } }
                Rule()
                Label("Tees")
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (tee in course.teeNames) YbChip(tee.replaceFirstChar { it.uppercase() }, tee == state.round.tee, { viewModel.local { selectTee(tee) } }, minWidth = 72.dp)
                }
                TeeRatings(course, state.round.tee)
            }
            YbCard {
                Label("Hole")
                LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(Scoring.HOLES.toList()) { h ->
                        val scored = state.round.scores.containsKey(h)
                        YbChip(h.toString() + if (scored) "*" else "", h == hole, { viewModel.local { selectHole(h) } })
                    }
                }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    YbOutlineButton("Previous", { viewModel.local { selectHole(hole - 1) } }, enabled = hole > 1)
                    YbOutlineButton("Next", { viewModel.local { selectHole(hole + 1) } }, enabled = hole < 18)
                }
                Rule()
                Heading("Hole $hole")
                Body(if (info?.par != null) "Par ${info.par}" else "Par not published by the City for this hole")
                Quiet(if (info?.osmLineYards != null) "${info.osmLineYards} yards along the mapped line" else "No mapped line for this hole yet")
                Quiet("Stroke index: not published yet. Scores are gross.")
            }
        },
        right = {
            DistanceCard(distances, reading, hasPermission, provider.isAvailable, onCourse, info?.green != null) {
                permissionLauncher.launch(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION))
            }
            YbCard {
                CompetitionToggle(viewModel, state)
                if (CompetitionGate.allows(CompetitionGate.Feature.CLUB_ADVICE, state.settings.competitionMode)) {
                    Rule()
                    val club = distances?.let { ClubRecommender.recommend(state.profile.bag, it.center, false) }
                    Label("Club suggestion from My Bag")
                    if (club != null) {
                        val carry = state.profile.bag.firstOrNull { it.club == club }?.carryYards
                        Heading(club.displayName)
                        Quiet("Carries ${carry ?: "--"} yards in your bag. Distances are flat; wind, elevation and lie are up to you.")
                    } else {
                        Quiet("Add carry distances in My Bag to get a suggestion.")
                    }
                } else {
                    Quiet(CompetitionGate.ADVICE_HIDDEN_NOTE)
                }
            }
            val host = remember { PlayVoiceHost() }
            host.viewModel = viewModel
            host.state = state
            host.course = course
            host.distances = distances
            host.weakGps = reading is LocationPolicy.Reading.Weak
            VoiceCaddieBar(viewModel, state, host, roundActive = state.roundInProgress)
            LoggedShotsCard(state.journal, hole)
            YbCard {
                Heading("Your score, hole $hole")
                val score = state.round.scores[hole]
                Stepper(
                    value = score,
                    min = Scoring.STROKES.first,
                    max = Scoring.STROKES.last,
                    start = info?.par ?: 4,
                    onChange = { viewModel.localThenNet({ setOwnScore(hole, it) }, { flushPending() }) },
                    label = "strokes",
                )
                if (score != null) {
                    if (state.sharedScoreSent(hole) && !state.sharedCourseMismatch) {
                        Quiet("This score is shared with your group. Changing it with the stepper updates it for everyone.")
                        YbOutlineButton("Clear shared score", { askClearShared = true })
                    } else {
                        YbOutlineButton("Clear this hole", { viewModel.local { setOwnScore(hole, null) } })
                    }
                }
                Rule()
                val total = state.round.scores.values.sum()
                val toPar = state.round.scores.entries.filter { course.hole(it.key)?.par != null }.sumOf { it.value - course.hole(it.key)!!.par!! }
                Body("Through ${state.round.scores.size} holes: $total strokes (${com.openscaffoldlabs.spokanegolf.core.Leaderboard.toParText(toPar)})")
                Quiet("Saved on this phone. ${Scoring.BASIS_LABEL}.")
                if (state.shared != null && state.signedIn && state.sharedCourseMismatch) {
                    Quiet("Your shared outing is at ${state.shared.view?.outing?.courseName ?: "another course"}. Scores on this card stay on this phone and are not sent to it.")
                } else if (state.shared != null && state.signedIn) {
                    Quiet(if (state.pendingScores > 0) "${state.pendingScores} scores waiting to send to your group." else "Your scores are shared with your group.")
                }
                YbOutlineButton("Start a new round", { askNewRound = true }, danger = true)
            }
        },
    )
    if (askNewRound) {
        ConfirmDialog(
            title = "Start a new round?",
            message = "This clears the scores on your card and goes back to hole 1. A live outing keeps what it already has.",
            confirmText = "Start new round",
            onConfirm = { askNewRound = false; viewModel.local { newRound() } },
            onDismiss = { askNewRound = false },
        )
    }
    if (askClearShared) {
        ConfirmDialog(
            title = "Clear your score on hole $hole?",
            message = "It stops counting on the leaderboard and the tab right away. The clear is recorded in the outing's score history, and re-entering the hole brings the score back.",
            confirmText = "Clear score",
            onConfirm = { askClearShared = false; viewModel.net { clearSharedScore(hole) } },
            onDismiss = { askClearShared = false },
        )
    }
}

/** Shots and notes logged by voice for this hole, in the order they were said. Hidden until there is one. */
@Composable
private fun LoggedShotsCard(journal: ShotJournal, hole: Int) {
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

@Composable
private fun TeeRatings(course: SpokaneCourse, tee: String) {
    val rows = course.ratings.filter { it.tee == tee }
    if (rows.isEmpty()) return
    for (r in rows) Quiet("${r.gender.replaceFirstChar { it.uppercase() }}: rating ${r.courseRating}, slope ${r.slope}")
}

@Composable
private fun DistanceCard(
    distances: GreenDistances?,
    reading: LocationPolicy.Reading,
    hasPermission: Boolean,
    locationAvailable: Boolean,
    onCourse: Boolean,
    greenMapped: Boolean,
    onAskPermission: () -> Unit,
) {
    YbCard {
        Heading("Distance to the green")
        if (distances == null) {
            Quiet(if (greenMapped) "No distance available for this hole." else "This hole is not mapped yet, so there is no distance. Use the course yardage book.")
        } else {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                DistanceColumn("Front", distances.front, estimate = true)
                DistanceColumn("Center", distances.center, estimate = false)
                DistanceColumn("Back", distances.back, estimate = true)
            }
            Quiet("yards")
            Rule()
            Quiet(if (distances.source == GreenDistances.Source.GPS) GreenDistances.ESTIMATE_LABEL else GreenDistances.TEE_LINE_LABEL)
        }
        when {
            !locationAvailable -> Quiet("This device has no location service.")
            !hasPermission -> {
                Rule()
                Body("To measure from where you stand, the app needs your phone's location. It is used only while this screen is open, stays on this phone, and is never sent anywhere.")
                YbButton("Turn on location", onAskPermission)
            }
            reading is LocationPolicy.Reading.None -> Quiet("Looking for a location fix...")
            reading is LocationPolicy.Reading.Weak -> Quiet("The location signal is weak right now, so the distance is measured from the tee.")
            !onCourse -> Quiet("You do not look to be on this course, so the distance is measured from the tee.")
            else -> Unit
        }
    }
}

@Composable
private fun DistanceColumn(label: String, yards: Int, estimate: Boolean) {
    Column(Modifier.width(96.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Text(yards.toString(), style = MaterialTheme.typography.displaySmall, color = if (estimate) YardageColors.QuietInk else YardageColors.Booked)
        Label(if (estimate) "$label (est.)" else label)
    }
}
