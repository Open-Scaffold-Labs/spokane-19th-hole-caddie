package com.openscaffoldlabs.spokanegolf.ui.survey

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.openscaffoldlabs.spokanegolf.core.CompetitionGate
import com.openscaffoldlabs.spokanegolf.core.api.SurveyElevation
import com.openscaffoldlabs.spokanegolf.core.api.SurveyHoleMap
import com.openscaffoldlabs.spokanegolf.core.api.SurveyTime
import com.openscaffoldlabs.spokanegolf.core.survey.CourseSurveyStore
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyOverlayPlan
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyState
import com.openscaffoldlabs.spokanegolf.state.AppState
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.components.Label
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.YbButton
import com.openscaffoldlabs.spokanegolf.ui.components.YbCard
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * The survey block on the Play tab: the realistic hole and the surveyed green when the server has them, or one quiet
 * line saying why not (Competition Mode, not signed in, no survey for the hole, budget spent, server trouble).
 *
 * Competition Mode is checked here and again in [CourseSurveyStore.load], before any network call, so nothing is
 * requested and nothing survey-related is drawn while it is on.
 */
@Composable
fun CourseSurveySection(viewModel: AppViewModel, state: AppState, courseSlug: String, hole: Int) {
    val store = viewModel.surveys
    val competition = state.settings.competitionMode
    val golfer = state.account?.golferId
    val hasServer = state.isOnline
    var surveyState by remember(courseSlug, hole, competition, golfer) {
        mutableStateOf(store.peek(courseSlug, hole, competition, signedIn = golfer != null, hasServer = hasServer, sessionKey = golfer))
    }
    LaunchedEffect(courseSlug, hole, competition, golfer, hasServer) {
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
            store.load(courseSlug, hole, competition, viewModel.controller.surveySource(), hasServer, golfer)
        }
    }
    SurveySectionContent(surveyState, competitionMode = competition, mode = rememberSatelliteMode())
}

/** Stateless so it can be tested with any state and either map mode. */
@Composable
fun SurveySectionContent(state: SurveyState, competitionMode: Boolean, mode: SatelliteMapPolicy.Mode) {
    if (competitionMode || state == SurveyState.CompetitionLocked) {
        SurveyNote(CourseSurveyStore.COMPETITION_NOTE, "survey.competitionNote")
        return
    }
    when (state) {
        is SurveyState.Loaded -> LoadedSurvey(state, mode)
        is SurveyState.Loading -> SurveyNote("Loading the surveyed hole...", "survey.loading")
        is SurveyState.NotConfigured -> SurveyNote(CourseSurveyStore.notConfiguredNote(state.hasServer), "survey.notConfiguredNote")
        is SurveyState.Unavailable -> SurveyNote(CourseSurveyStore.note(state.reason), "survey.unavailableNote")
        SurveyState.CompetitionLocked -> Unit
    }
}

@Composable
private fun SurveyNote(text: String, tag: String) {
    YbCard {
        Label("Survey map")
        Quiet(text, Modifier.testTag(tag))
    }
}

@Composable
private fun LoadedSurvey(state: SurveyState.Loaded, mapMode: SatelliteMapPolicy.Mode) {
    val plan = remember(state) { SurveyOverlayPlan.build(state.map, state.elevation) }
    if (plan == null) {
        SurveyNote(CourseSurveyStore.note(SurveyState.Reason.NO_DATA), "survey.unavailableNote")
        return
    }
    // A satellite map that never draws (a bad key, no network for imagery) falls back to the sketch for this hole.
    var satelliteFailed by remember(state) { mutableStateOf(false) }
    val satellite = mapMode == SatelliteMapPolicy.Mode.SATELLITE && !satelliteFailed
    var fullScreen by rememberSaveable { mutableStateOf(false) }

    YbCard(Modifier.testTag("survey.holeCard")) {
        Label(if (satellite) "The hole, satellite" else "The hole, surveyed")
        SurveyText.summary(state.map, state.elevation)?.let { Quiet(it, Modifier.testTag("survey.summary")) }
        val shape = Modifier.fillMaxWidth().aspectRatio(0.62f).clip(RoundedCornerShape(4.dp))
        if (satellite) {
            SurveySatelliteHoleMap(plan, greenCloseUp = false, interactive = false, modifier = shape, onLoadFailed = { satelliteFailed = true })
            YbOutlineButton("Full screen", { fullScreen = true }, Modifier.testTag("survey.fullScreen"))
        } else {
            SurveySketchView(plan, greenCloseUp = false, modifier = shape)
            Quiet(SatelliteMapPolicy.sketchNote(com.openscaffoldlabs.spokanegolf.BuildConfig.MAPS_API_KEY).takeIf { mapMode == SatelliteMapPolicy.Mode.SKETCH }
                ?: "The satellite map did not load, so this is the paper sketch of the surveyed hole.")
        }
        SurveyAttribution(state.map.attribution + state.elevation?.attribution.orEmpty(), state.map.cached, state.map.fetchedAt)
    }
    state.green?.let { green ->
        YbCard(Modifier.testTag("survey.greenCard")) {
            Label("The green, surveyed")
            val closeUp = Modifier.fillMaxWidth().aspectRatio(1.25f).clip(RoundedCornerShape(4.dp))
            if (satellite) SurveySatelliteHoleMap(plan, greenCloseUp = true, interactive = false, modifier = closeUp, onLoadFailed = { satelliteFailed = true })
            else SurveySketchView(plan, greenCloseUp = true, modifier = closeUp)
            SurveyGreenSlopeView(green)
            SurveyAttribution(green.attribution, green.cached, green.fetchedAt)
        }
    }
    if (fullScreen && satellite) SurveyFullScreen(plan, onClose = { fullScreen = false })
}

/**
 * Full-screen interactive satellite hole: pinch to zoom, pan and rotate; Re-center flies back to the framed hole; Close
 * (or Back) returns to the hole card. Both buttons are at least 48 dp and sit in the top corners, clear of the centre
 * fold gutter on an open foldable.
 */
@Composable
fun SurveyFullScreen(plan: SurveyOverlayPlan, onClose: () -> Unit) {
    var recenter by remember { mutableIntStateOf(0) }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(YardageColors.Paper).testTag("survey.fullScreenView")) {
            SurveySatelliteHoleMap(plan, greenCloseUp = false, interactive = true, modifier = Modifier.fillMaxSize(), recenter = recenter, topKeepOutDp = 96f)
            Row(
                Modifier.fillMaxWidth().safeDrawingPadding().padding(12.dp).align(Alignment.TopCenter),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                YbButton("Close", onClose, Modifier.testTag("survey.close"))
                YbOutlineButton("Re-center", { recenter += 1 }, Modifier.background(YardageColors.Sheet, RoundedCornerShape(8.dp)).testTag("survey.recenter"))
            }
        }
    }
}

/** Where the survey data came from, shown wherever it renders (the survey terms and the ODbL require it). */
@Composable
private fun SurveyAttribution(lines: List<String>, cached: Boolean, fetchedAt: String) {
    Column(Modifier.testTag("survey.attribution"), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        for (line in lines.distinct()) Quiet(line)
        Quiet(SurveyText.freshness(cached, fetchedAt))
    }
}

object SurveyText {
    /** "Par 5 · 506 yds · green 30 ft above the tee". */
    fun summary(map: SurveyHoleMap, elevation: SurveyElevation?): String? {
        val parts = mutableListOf<String>()
        map.hole?.par?.let { parts += "Par $it" }
        map.hole?.yards?.let { parts += "$it yds" }
        elevation?.netChangeFt?.let { net ->
            val feet = net.roundToInt()
            parts += if (feet == 0) "green level with the tee" else "green ${abs(feet)} ft ${if (feet > 0) "above" else "below"} the tee"
        }
        return parts.takeIf { it.isNotEmpty() }?.joinToString(" \u00B7 ")
    }

    fun freshness(cached: Boolean, fetchedAt: String): String {
        val instant = SurveyTime.parse(fetchedAt)
        val stamp = instant?.let { DateTimeFormatter.ofPattern("MMM d, h:mm a", Locale.US).withZone(ZoneId.systemDefault()).format(it) }
        return when {
            stamp == null -> "Held for today only."
            cached -> "Served from the shared survey cache, $stamp."
            else -> "Fetched just now, $stamp. Held for today only."
        }
    }

    fun mapDescription(plan: SurveyOverlayPlan, greenCloseUp: Boolean, satellite: Boolean): String {
        val kind = if (satellite) "Satellite" else "Sketch"
        if (greenCloseUp) return "$kind close-up of the green with its outline and nearby bunkers"
        var text = "$kind view of the whole hole, tee at the bottom and green at the top, with the fairway, green and hazards outlined"
        plan.labels.firstOrNull { it.id == "height-0" }?.let { text += ". Green " + it.text + " from the tee" }
        return text
    }
}
