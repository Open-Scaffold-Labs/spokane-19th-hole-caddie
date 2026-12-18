package com.openscaffoldlabs.spokanegolf.ui.screens

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.CompetitionGate
import com.openscaffoldlabs.spokanegolf.core.GreenDistanceCalculator
import com.openscaffoldlabs.spokanegolf.core.HoleShotPlanner
import com.openscaffoldlabs.spokanegolf.core.Leaderboard
import com.openscaffoldlabs.spokanegolf.core.Scoring
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourse
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourses
import com.openscaffoldlabs.spokanegolf.core.WindCondition
import com.openscaffoldlabs.spokanegolf.core.survey.CourseSurveyStore
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyOverlayPlan
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyState
import com.openscaffoldlabs.spokanegolf.state.AppState
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.components.Body
import com.openscaffoldlabs.spokanegolf.ui.components.ConfirmDialog
import com.openscaffoldlabs.spokanegolf.ui.components.Heading
import com.openscaffoldlabs.spokanegolf.ui.components.Label
import com.openscaffoldlabs.spokanegolf.ui.components.LocalFoldLayout
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.Rule
import com.openscaffoldlabs.spokanegolf.ui.components.ScreenTitle
import com.openscaffoldlabs.spokanegolf.ui.components.Stepper
import com.openscaffoldlabs.spokanegolf.ui.components.YbCard
import com.openscaffoldlabs.spokanegolf.ui.components.YbChip
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton
import com.openscaffoldlabs.spokanegolf.ui.layout.FoldLayoutRules
import com.openscaffoldlabs.spokanegolf.ui.survey.SatelliteMapPolicy
import com.openscaffoldlabs.spokanegolf.ui.survey.SurveyGreenSlopeView
import com.openscaffoldlabs.spokanegolf.ui.survey.SurveySatelliteHoleMap
import com.openscaffoldlabs.spokanegolf.ui.survey.rememberSatelliteMode
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Full-bleed Play-hole HUD. Phone portrait: map edge to edge with the top stats bar, the draggable target, the right
 * rail (Green Maps, Wind, quick actions) and the bottom hole switcher. Wide two-pane: the map and HUD in the left pane,
 * a matte-paper side rail in the right pane, nothing in the center gutter.
 */
@Composable
internal fun HolePlayHudScreen(viewModel: AppViewModel, state: AppState, onBack: () -> Unit) {
    val course = SpokaneCourses.bySlug(state.round.courseSlug) ?: SpokaneCourses.all.first()
    val hole = state.round.hole
    val info = course.hole(hole)
    val competition = state.settings.competitionMode

    // Location stays off: distances always come from the mapped tee line.
    val distances = GreenDistanceCalculator.best(null, course, hole)
    val holeLengthYards = info?.osmLineYards ?: distances?.center ?: 350
    val driverCarry = state.profile.bag.firstOrNull { it.club == Club.DRIVER }?.carryYards

    var wind by remember { mutableStateOf(WindCondition.GENTLE_DEFAULT) }
    var target by remember(course.slug, hole, state.round.tee) {
        mutableStateOf(HoleShotPlanner.defaultTarget(holeLengthYards = holeLengthYards, driverCarryYards = driverCarry))
    }
    var useSketchMap by rememberSaveable { mutableStateOf(false) }
    var recenterTick by remember { mutableIntStateOf(0) }
    var satelliteFailed by remember(course.slug, hole) { mutableStateOf(false) }

    var showHolePicker by rememberSaveable { mutableStateOf(false) }
    var showGreenMap by rememberSaveable { mutableStateOf(false) }
    var showWindDialog by rememberSaveable { mutableStateOf(false) }
    var showScoreDialog by rememberSaveable { mutableStateOf(false) }
    var showToolsDialog by rememberSaveable { mutableStateOf(false) }
    var showVoiceNotes by rememberSaveable { mutableStateOf(false) }
    var showDistanceArcs by rememberSaveable { mutableStateOf(true) }
    var showGreenMapsButton by rememberSaveable { mutableStateOf(true) }
    var greenPins by remember { mutableStateOf(mapOf<String, Offset>()) }
    val context = LocalContext.current
    val roundGeneration = viewModel.controller.roundGeneration
    var puttsTick by remember { mutableIntStateOf(0) }
    var askNewRound by rememberSaveable { mutableStateOf(false) }
    var askClearShared by rememberSaveable { mutableStateOf(false) }

    // Survey load: Competition Mode is checked before any request, as in CourseSurveySection.
    val store = viewModel.surveys
    val golfer = state.account?.golferId
    val hasServer = state.isOnline
    var surveyState by remember(course.slug, hole, competition, golfer) {
        mutableStateOf(store.peek(course.slug, hole, competition, signedIn = golfer != null, hasServer = hasServer, sessionKey = golfer))
    }
    LaunchedEffect(course.slug, hole, competition, golfer, hasServer) {
        if (!CompetitionGate.allows(CompetitionGate.Feature.COURSE_SURVEYS, competition)) {
            surveyState = SurveyState.CompetitionLocked
            return@LaunchedEffect
        }
        if (golfer == null) {
            store.clear()
            surveyState = SurveyState.NotConfigured(hasServer)
            return@LaunchedEffect
        }
        surveyState = withContext(Dispatchers.IO) {
            store.load(course.slug, hole, competition, viewModel.controller.surveySource(), hasServer, golfer)
        }
    }

    val satMode = rememberSatelliteMode()
    val loadedSurvey = surveyState as? SurveyState.Loaded
    val surveyPlan = remember(loadedSurvey) { loadedSurvey?.let { SurveyOverlayPlan.build(it.map, it.elevation) } }
    val showSatellite = surveyPlan != null && !useSketchMap && !competition && !satelliteFailed &&
        satMode == SatelliteMapPolicy.Mode.SATELLITE

    val shotPlan = remember(holeLengthYards, wind, target, competition, state.profile.bag) {
        HoleShotPlanner.plan(
            holeLengthYards = holeLengthYards,
            wind = wind,
            target = target,
            competitionMode = competition,
            bag = state.profile.bag,
        )
    }

    val voiceHost = remember { PlayVoiceHost() }
    voiceHost.viewModel = viewModel
    voiceHost.state = state
    voiceHost.course = course
    voiceHost.distances = distances
    voiceHost.weakGps = false

    val teeLabel = state.round.tee.replaceFirstChar { it.uppercase() }

    val mapAndHud: @Composable (Boolean) -> Unit = { showRightRail ->
        Box(Modifier.fillMaxSize().testTag("play.root")) {
            if (showSatellite && surveyPlan != null) {
                SurveySatelliteHoleMap(
                    plan = surveyPlan,
                    greenCloseUp = false,
                    interactive = false,
                    recenter = recenterTick,
                    modifier = Modifier.fillMaxSize(),
                    onLoadFailed = { satelliteFailed = true },
                    showArcs = showDistanceArcs,
                )
            } else {
                StylizedHoleCanvas(holeNumber = hole, par = info?.par ?: 4, lengthYards = holeLengthYards, modifier = Modifier.fillMaxSize())
            }

            HoleTargetOverlay(plan = shotPlan, onMoveTarget = { target = it }, modifier = Modifier.fillMaxSize())

            TopHudBar(
                hole = hole,
                midGreenYards = holeLengthYards,
                par = info?.par,
                teeName = teeLabel,
                teeYards = holeLengthYards,
                handicap = null,
                onBack = onBack,
                onOpenHolePicker = { showHolePicker = true },
                modifier = Modifier.align(Alignment.TopCenter).fillMaxWidth().padding(horizontal = 10.dp, vertical = 8.dp),
            )

            if (showRightRail) {
                RightFloatingRail(
                    wind = wind,
                    competitionMode = competition,
                    showGreenMaps = showGreenMapsButton,
                    onGreenMaps = { showGreenMap = true },
                    onWind = { showWindDialog = true },
                    onZoom = {
                        recenterTick++
                        target = HoleShotPlanner.defaultTarget(holeLengthYards = holeLengthYards, driverCarryYards = driverCarry)
                    },
                    onScore = { showScoreDialog = true },
                    onTools = { showToolsDialog = true },
                    modifier = Modifier.align(Alignment.CenterEnd).padding(end = 10.dp),
                )
            }

            BottomHoleSwitcher(
                hole = hole,
                onPrev = { viewModel.local { selectHole(if (hole > 1) hole - 1 else 18) } },
                onPick = { showHolePicker = true },
                onNext = { viewModel.local { selectHole(if (hole < 18) hole + 1 else 1) } },
                modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 12.dp),
            )
        }
    }

    when (val layout = LocalFoldLayout.current) {
        is FoldLayoutRules.Layout.SinglePane -> mapAndHud(true)
        is FoldLayoutRules.Layout.TwoPane -> Row(Modifier.fillMaxSize()) {
            Box(Modifier.width(layout.leftWidthDp.dp).fillMaxHeight()) { mapAndHud(false) }
            // Center fold gutter: a hairline only, nothing to tap.
            Box(Modifier.width(layout.gutterWidthDp.dp).fillMaxHeight().background(YardageColors.Paper), contentAlignment = Alignment.Center) {
                Box(Modifier.width(1.dp).fillMaxHeight().background(YardageColors.Rule))
            }
            Column(
                Modifier.width(layout.rightWidthDp.dp).fillMaxHeight().background(YardageColors.Paper)
                    .verticalScroll(rememberScrollState()).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                ScreenTitle("Hole $hole · Caddie", course.displayName)
                YbCard {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Heading("Green Maps")
                        YbOutlineButton("Open", { showGreenMap = true })
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(56.dp, 62.dp).background(PlayHudColors.Carbon, RoundedCornerShape(10.dp)).padding(6.dp)) {
                            GreenContourPreviewGraphic(Modifier.fillMaxSize())
                        }
                        if (distances != null) {
                            Body("Front ${distances.front} · Mid ${distances.center} · Back ${distances.back} yd")
                        } else {
                            Quiet("Mid green: $holeLengthYards yd")
                        }
                    }
                }
                if (!competition) {
                    YbCard {
                        Heading("Wind · ${wind.clampedSpeedMph} mph (${wind.directionLabel})")
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            YbOutlineButton("-2 mph", { wind = WindCondition(wind.clampedSpeedMph - 2, wind.normalizedDirectionDegrees) })
                            YbOutlineButton("+2 mph", { wind = WindCondition(wind.clampedSpeedMph + 2, wind.normalizedDirectionDegrees) })
                            YbOutlineButton("Rotate", { wind = WindCondition(wind.clampedSpeedMph, wind.normalizedDirectionDegrees + 45.0) })
                        }
                    }
                }
                PlayScoreCardContent(viewModel, state, course, hole, info?.par, { askClearShared = true }, { askNewRound = true })
                PlayPuttsControl(course.slug, hole, roundGeneration, puttsTick) { puttsTick++ }
                VoiceCaddieBar(viewModel, state, voiceHost, roundActive = state.roundInProgress)
                LoggedShotsCard(state.journal, hole)
                YbCard {
                    PlayToolsDrawer(
                        useSketchMap = useSketchMap,
                        onToggleSketchMap = { useSketchMap = !useSketchMap },
                        showDistanceArcs = showDistanceArcs,
                        onToggleDistanceArcs = { showDistanceArcs = !showDistanceArcs },
                        showGreenMapsButton = showGreenMapsButton,
                        onToggleGreenMapsButton = { showGreenMapsButton = !showGreenMapsButton },
                        competitionMode = competition,
                        onOpenGreenMaps = { showGreenMap = true },
                        onVoiceNotes = { showVoiceNotes = true },
                    )
                }
                PlayToolsCardContent(viewModel, state, course, useSketchMap) { useSketchMap = it }
            }
        }
    }

    if (showHolePicker) {
        AlertDialog(
            onDismissRequest = { showHolePicker = false },
            containerColor = YardageColors.Paper,
            title = { Heading("Select hole") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (row in 0 until 3) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            for (col in 1..6) {
                                val h = row * 6 + col
                                YbChip(h.toString(), h == hole, {
                                    viewModel.local { selectHole(h) }
                                    showHolePicker = false
                                }, Modifier.weight(1f), minWidth = 40.dp)
                            }
                        }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { showHolePicker = false }) { Text("Done") } },
        )
    }

    if (showGreenMap) {
        AlertDialog(
            onDismissRequest = { showGreenMap = false },
            containerColor = YardageColors.Paper,
            text = {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    val pinKey = "${course.slug}.$hole"
                    PlayGreenDetail(
                        holeNumber = hole,
                        green = loadedSurvey?.green,
                        competitionMode = competition,
                        pin = greenPins[pinKey],
                        onPinChange = { moved -> greenPins = if (moved == null) greenPins - pinKey else greenPins + (pinKey to moved) },
                    )
                }
            },
            confirmButton = { TextButton(onClick = { showGreenMap = false }) { Text("Done") } },
        )
    }

    if (showWindDialog && !competition) {
        AlertDialog(
            onDismissRequest = { showWindDialog = false },
            containerColor = YardageColors.Paper,
            text = {
                PlayWindAdjust(
                    wind = wind,
                    onWindChange = { wind = it },
                    actualYards = shotPlan.targetToGreenRawYards,
                    playsLikeYards = shotPlan.targetToGreenPlaysLikeYards ?: shotPlan.targetToGreenRawYards,
                    clubCode = shotPlan.recommendedClubShortCode,
                    onBack = { showWindDialog = false },
                )
            },
            confirmButton = { TextButton(onClick = { showWindDialog = false }) { Text("Done") } },
        )
    }

    if (showScoreDialog) {
        AlertDialog(
            onDismissRequest = { showScoreDialog = false },
            containerColor = YardageColors.Paper,
            title = { Heading("Hole $hole score and notes") },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    PlayScoreCardContent(viewModel, state, course, hole, info?.par, { askClearShared = true }, { askNewRound = true })
                    PlayPuttsControl(course.slug, hole, roundGeneration, puttsTick) { puttsTick++ }
                    LoggedShotsCard(state.journal, hole)
                }
            },
            confirmButton = { TextButton(onClick = { showScoreDialog = false }) { Text("Done") } },
        )
    }

    if (showToolsDialog) {
        AlertDialog(
            onDismissRequest = { showToolsDialog = false },
            containerColor = YardageColors.Paper,
            text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    PlayToolsDrawer(
                        useSketchMap = useSketchMap,
                        onToggleSketchMap = { useSketchMap = !useSketchMap },
                        showDistanceArcs = showDistanceArcs,
                        onToggleDistanceArcs = { showDistanceArcs = !showDistanceArcs },
                        showGreenMapsButton = showGreenMapsButton,
                        onToggleGreenMapsButton = { showGreenMapsButton = !showGreenMapsButton },
                        competitionMode = competition,
                        onOpenGreenMaps = { showToolsDialog = false; showGreenMap = true },
                        onVoiceNotes = { showToolsDialog = false; showVoiceNotes = true },
                    )
                    PlayToolsCardContent(viewModel, state, course, useSketchMap) { useSketchMap = it }
                    VoiceCaddieBar(viewModel, state, voiceHost, roundActive = state.roundInProgress)
                }
            },
            confirmButton = { TextButton(onClick = { showToolsDialog = false }) { Text("Done") } },
        )
    }

    if (showVoiceNotes) {
        AlertDialog(
            onDismissRequest = { showVoiceNotes = false },
            containerColor = YardageColors.Paper,
            text = {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    PlayVoiceNotes(
                        courseSlug = course.slug,
                        courseName = course.displayName,
                        holeNumber = hole,
                        par = info?.par,
                        onConfirmStats = { interpretation ->
                            viewModel.local {
                                val now = System.currentTimeMillis()
                                var journal = state.journal
                                for (shot in interpretation.shots) journal = journal.appendShot(shot, now).journal
                                stageJournal(journal)
                                persistJournal()
                            }
                            interpretation.holeResult?.let { result ->
                                result.strokes?.let { strokes ->
                                    viewModel.localThenNet({ setOwnScore(hole, strokes) }, { flushPending() })
                                }
                                result.putts?.let { putts ->
                                    PlayPuttsStore.save(context, roundGeneration, course.slug, hole, putts)
                                    puttsTick++
                                }
                            }
                        },
                    )
                }
            },
            confirmButton = { TextButton(onClick = { showVoiceNotes = false }) { Text("Done") } },
        )
    }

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

@Composable
private fun TopHudBar(
    hole: Int,
    midGreenYards: Int,
    par: Int?,
    teeName: String,
    teeYards: Int?,
    handicap: Int?,
    onBack: () -> Unit,
    onOpenHolePicker: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Box(
            Modifier.size(48.dp).clip(CircleShape).background(PlayHudColors.Carbon)
                .clickable(onClick = onBack).testTag("play.hud.back").semantics { contentDescription = "Back to Home" },
            contentAlignment = Alignment.Center,
        ) { ChevronGlyph(pointsLeft = true, size = 18.dp) }

        Surface(
            modifier = Modifier.weight(1f),
            shape = RoundedCornerShape(16.dp),
            color = PlayHudColors.Carbon,
            border = BorderStroke(1.dp, PlayHudColors.CarbonBorder),
        ) {
            Row(Modifier.padding(horizontal = 4.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween) {
                Box(
                    Modifier.widthIn(min = 48.dp).heightIn(min = 48.dp).clip(RoundedCornerShape(12.dp))
                        .clickable(onClick = onOpenHolePicker).testTag("play.hud.holeDropdown")
                        .semantics { contentDescription = "Select hole, currently hole $hole" },
                    contentAlignment = Alignment.Center,
                ) { Text("$hole ▾", fontSize = 20.sp, fontWeight = FontWeight.Bold, color = Color.White) }
                HudStatColumn("Mid Green", "$midGreenYards", "Yds", emphasized = true)
                HudStatColumn("Par", par?.toString() ?: "—")
                // Blue tee yardage and handicap are not in the course data, so both stay dashes, as on iPhone.
                HudStatColumn("Blue", "—")
                HudStatColumn("Handicap", handicap?.toString() ?: "—")
            }
        }
    }
}

@Composable
private fun HudStatColumn(label: String, value: String, suffix: String? = null, emphasized: Boolean = false) {
    Column(Modifier.padding(horizontal = 4.dp)) {
        Text(label, fontSize = 10.sp, color = PlayHudColors.MutedLight, maxLines = 1)
        Row(verticalAlignment = Alignment.Bottom) {
            Text(value, fontSize = if (emphasized) 19.sp else 16.sp, fontWeight = FontWeight.Bold, color = Color.White, maxLines = 1)
            if (suffix != null) Text(" $suffix", fontSize = 10.sp, color = PlayHudColors.MutedLight, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
private fun RailCard(tag: String, description: String, onClick: () -> Unit, height: Int, content: @Composable () -> Unit) {
    Box(
        Modifier.width(70.dp).height(height.dp).clip(RoundedCornerShape(16.dp)).background(PlayHudColors.Carbon)
            .clickable(onClick = onClick).testTag(tag).semantics { contentDescription = description },
        contentAlignment = Alignment.Center,
    ) { content() }
}

@Composable
private fun RightFloatingRail(
    wind: WindCondition,
    competitionMode: Boolean,
    showGreenMaps: Boolean,
    onGreenMaps: () -> Unit,
    onWind: () -> Unit,
    onZoom: () -> Unit,
    onScore: () -> Unit,
    onTools: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        if (showGreenMaps) RailCard("play.hud.greenMaps", "Green Maps", onGreenMaps, 96) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                GreenContourPreviewGraphic(Modifier.size(40.dp, 46.dp))
                Spacer(Modifier.height(4.dp))
                Text("Green\nMaps", fontSize = 11.sp, lineHeight = 13.sp, fontWeight = FontWeight.SemiBold,
                    color = PlayHudColors.HudBlue, textAlign = TextAlign.Center)
            }
        }
        // Wind is gone entirely in Competition Mode.
        if (!competitionMode) {
            RailCard("play.hud.wind", "Wind, ${wind.clampedSpeedMph} miles per hour, ${wind.directionLabel}", onWind, 86) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text("Wind", fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                        ChevronCircleGlyph(size = 11.dp)
                    }
                    ArrowGlyph(Modifier.size(22.dp).rotate(wind.normalizedDirectionDegrees.toFloat()))
                    Text("${wind.clampedSpeedMph} mph", fontSize = 12.sp, fontWeight = FontWeight.Bold, color = Color.White)
                }
            }
        }
        Column(Modifier.width(70.dp).clip(RoundedCornerShape(16.dp)).background(PlayHudColors.Carbon),
            horizontalAlignment = Alignment.CenterHorizontally) {
            RailAction("play.hud.zoom", "Recenter the hole and target", onZoom) {
                SearchGlyph(Modifier.size(22.dp))
            }
            HorizontalDivider(Modifier.width(44.dp), color = PlayHudColors.CarbonBorder)
            RailAction("play.hud.score", "Hole score and shot notes", onScore) {
                ScoreNoteGlyph(Modifier.size(22.dp))
            }
            HorizontalDivider(Modifier.width(44.dp), color = PlayHudColors.CarbonBorder)
            RailAction("play.hud.tools", "Hole tools and settings", onTools) {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text("Tools", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                    ChevronCircleGlyph(size = 12.dp)
                }
            }
        }
    }
}

@Composable
private fun RailAction(tag: String, description: String, onClick: () -> Unit, content: @Composable () -> Unit) {
    Box(
        Modifier.fillMaxWidth().height(50.dp).clickable(onClick = onClick).testTag(tag).semantics { contentDescription = description },
        contentAlignment = Alignment.Center,
    ) { content() }
}

@Composable
private fun BottomHoleSwitcher(hole: Int, onPrev: () -> Unit, onPick: () -> Unit, onNext: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier.clip(RoundedCornerShape(16.dp)).background(PlayHudColors.Carbon).testTag("play.hud.holeSwitcher"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(52.dp).clickable(onClick = onPrev).testTag("play.hud.prevHole").semantics { contentDescription = "Previous hole" },
            contentAlignment = Alignment.Center) { ChevronGlyph(pointsLeft = true, size = 16.dp) }
        Box(Modifier.widthIn(min = 110.dp).height(52.dp).clickable(onClick = onPick).testTag("play.hud.currentHole"),
            contentAlignment = Alignment.Center) { Text("Hole $hole", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = Color.White) }
        Box(Modifier.size(52.dp).clickable(onClick = onNext).testTag("play.hud.nextHole").semantics { contentDescription = "Next hole" },
            contentAlignment = Alignment.Center) { ChevronGlyph(pointsLeft = false, size = 16.dp) }
    }
}

@Composable
private fun PlayScoreCardContent(
    viewModel: AppViewModel,
    state: AppState,
    course: SpokaneCourse,
    hole: Int,
    par: Int?,
    onAskClearShared: () -> Unit,
    onAskNewRound: () -> Unit,
) {
    YbCard {
        Heading("Your score, hole $hole")
        val score = state.round.scores[hole]
        Stepper(
            value = score,
            min = Scoring.STROKES.first,
            max = Scoring.STROKES.last,
            start = par ?: 4,
            onChange = { viewModel.localThenNet({ setOwnScore(hole, it) }, { flushPending() }) },
            label = "strokes",
        )
        if (score != null) {
            if (state.sharedScoreSent(hole) && !state.sharedCourseMismatch) {
                Quiet("This score is shared with your group. Changing it with the stepper updates it for everyone.")
                YbOutlineButton("Clear shared score", onAskClearShared)
            } else {
                YbOutlineButton("Clear this hole", { viewModel.local { setOwnScore(hole, null) } })
            }
        }
        Rule()
        val total = state.round.scores.values.sum()
        val toPar = state.round.scores.entries.filter { course.hole(it.key)?.par != null }.sumOf { it.value - course.hole(it.key)!!.par!! }
        Body("Through ${state.round.scores.size} holes: $total strokes (${Leaderboard.toParText(toPar)})")
        Quiet("Saved on this phone. ${Scoring.BASIS_LABEL}.")
        YbOutlineButton("Start a new round", onAskNewRound, danger = true)
    }
}

@Composable
private fun PlayToolsCardContent(
    viewModel: AppViewModel,
    state: AppState,
    course: SpokaneCourse,
    useSketchMap: Boolean,
    onSetSketchMap: (Boolean) -> Unit,
) {
    YbCard {
        CompetitionToggle(viewModel, state)
        Rule()
        Label("Map view")
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            YbChip("Satellite", !useSketchMap, { onSetSketchMap(false) }, minWidth = 92.dp)
            YbChip("Sketch", useSketchMap, { onSetSketchMap(true) }, minWidth = 92.dp)
        }
        Rule()
        Label("Tees")
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (tee in course.teeNames) {
                YbChip(tee.replaceFirstChar { it.uppercase() }, tee == state.round.tee, { viewModel.local { selectTee(tee) } }, minWidth = 72.dp)
            }
        }
        Rule()
        Label("Course")
        CourseChips(course.slug) { viewModel.local { selectCourse(it) } }
    }
}

/** Putts on this hole, for putts that were not spoken. Same minus / plus controls as strokes (48 dp targets). */
@Composable
private fun PlayPuttsControl(courseSlug: String, hole: Int, roundGeneration: Long, tick: Int, onChanged: () -> Unit) {
    val context = LocalContext.current
    val putts = remember(courseSlug, hole, roundGeneration, tick) { PlayPuttsStore.load(context, roundGeneration, courseSlug, hole) }
    YbCard {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(Modifier.weight(1f)) {
                Text(
                    putts?.let { "$it " + if (it == 1) "putt" else "putts" } ?: "Putts not recorded",
                    fontWeight = FontWeight.SemiBold, fontSize = 17.sp, color = YardageColors.Ink,
                    modifier = Modifier.testTag("play.putts.value"),
                )
                Quiet("Putts on hole $hole")
            }
            Box(
                Modifier.size(48.dp).border(1.dp, YardageColors.Booked, RoundedCornerShape(8.dp))
                    .clickable {
                        PlayPuttsStore.adjusted(putts, -1)?.let { PlayPuttsStore.save(context, roundGeneration, courseSlug, hole, it) }
                        onChanged()
                    }
                    .testTag("play.putts.minus").semantics { contentDescription = "Fewer putts" },
                contentAlignment = Alignment.Center,
            ) { Text("−", fontSize = 22.sp, fontWeight = FontWeight.Bold, color = YardageColors.Booked) }
            Box(
                Modifier.size(48.dp).background(YardageColors.Booked, RoundedCornerShape(8.dp))
                    .clickable {
                        PlayPuttsStore.adjusted(putts, 1)?.let { PlayPuttsStore.save(context, roundGeneration, courseSlug, hole, it) }
                        onChanged()
                    }
                    .testTag("play.putts.plus").semantics { contentDescription = "More putts" },
                contentAlignment = Alignment.Center,
            ) { Text("+", fontSize = 22.sp, fontWeight = FontWeight.Bold, color = Color.White) }
        }
    }
}

// Drawn glyphs matching the iPhone Play HUD icons (chevrons, arrow, magnifier, score-and-note).

@Composable
private fun ChevronGlyph(pointsLeft: Boolean, size: androidx.compose.ui.unit.Dp, color: Color = Color.White) {
    Canvas(Modifier.size(size)) {
        val w = this.size.width; val h = this.size.height
        val stroke = w * 0.16f
        val path = Path().apply {
            if (pointsLeft) { moveTo(w * 0.66f, h * 0.12f); lineTo(w * 0.30f, h * 0.5f); lineTo(w * 0.66f, h * 0.88f) }
            else { moveTo(w * 0.34f, h * 0.12f); lineTo(w * 0.70f, h * 0.5f); lineTo(w * 0.34f, h * 0.88f) }
        }
        drawPath(path, color, style = Stroke(width = stroke, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

@Composable
private fun ChevronCircleGlyph(size: androidx.compose.ui.unit.Dp) {
    Canvas(Modifier.size(size)) {
        val w = this.size.width; val h = this.size.height
        drawCircle(PlayHudColors.HudBlue, radius = w / 2)
        val path = Path().apply { moveTo(w * 0.42f, h * 0.30f); lineTo(w * 0.60f, h * 0.5f); lineTo(w * 0.42f, h * 0.70f) }
        drawPath(path, Color.White, style = Stroke(width = w * 0.11f, cap = StrokeCap.Round, join = StrokeJoin.Round))
    }
}

@Composable
private fun ArrowGlyph(modifier: Modifier) {
    Canvas(modifier) {
        val w = size.width; val h = size.height
        val stroke = w * 0.12f
        drawLine(Color.White, Offset(w * 0.5f, h * 0.9f), Offset(w * 0.5f, h * 0.14f), stroke, StrokeCap.Round)
        drawLine(Color.White, Offset(w * 0.5f, h * 0.12f), Offset(w * 0.2f, h * 0.42f), stroke, StrokeCap.Round)
        drawLine(Color.White, Offset(w * 0.5f, h * 0.12f), Offset(w * 0.8f, h * 0.42f), stroke, StrokeCap.Round)
    }
}

@Composable
private fun SearchGlyph(modifier: Modifier) {
    Canvas(modifier) {
        val w = size.width
        val stroke = w * 0.11f
        drawCircle(Color.White, radius = w * 0.30f, center = Offset(w * 0.43f, w * 0.43f), style = Stroke(stroke))
        drawLine(Color.White, Offset(w * 0.65f, w * 0.65f), Offset(w * 0.9f, w * 0.9f), stroke * 1.2f, StrokeCap.Round)
    }
}

@Composable
private fun ScoreNoteGlyph(modifier: Modifier) {
    Canvas(modifier) {
        val w = size.width; val h = size.height
        val stroke = w * 0.09f
        drawRoundRect(Color.White, topLeft = Offset(w * 0.14f, h * 0.06f), size = Size(w * 0.58f, h * 0.84f),
            cornerRadius = CornerRadius(w * 0.08f), style = Stroke(stroke))
        for (i in 0..2) {
            val y = h * (0.28f + 0.18f * i)
            drawLine(Color.White, Offset(w * 0.26f, y), Offset(w * 0.58f - (if (i == 2) w * 0.12f else 0f), y), stroke * 0.8f, StrokeCap.Round)
        }
        // Plus badge at the lower right, like the iPhone score-and-note icon.
        val cx = w * 0.78f; val cy = h * 0.76f; val r = w * 0.2f
        drawCircle(PlayHudColors.Carbon, radius = r * 1.25f, center = Offset(cx, cy))
        drawCircle(Color.White, radius = r, center = Offset(cx, cy), style = Stroke(stroke * 0.9f))
        drawLine(Color.White, Offset(cx - r * 0.5f, cy), Offset(cx + r * 0.5f, cy), stroke * 0.8f, StrokeCap.Round)
        drawLine(Color.White, Offset(cx, cy - r * 0.5f), Offset(cx, cy + r * 0.5f), stroke * 0.8f, StrokeCap.Round)
    }
}
