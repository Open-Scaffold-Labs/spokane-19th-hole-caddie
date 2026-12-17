package com.openscaffoldlabs.spokanegolf.ui.screens

import android.Manifest
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.unit.dp
import com.openscaffoldlabs.spokanegolf.core.DefaultBag
import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourses
import com.openscaffoldlabs.spokanegolf.core.onboarding.ManualSetupPage
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceHandicap
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupField
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupValues
import com.openscaffoldlabs.spokanegolf.core.onboarding.manualPage
import com.openscaffoldlabs.spokanegolf.core.voice.TypicalMiss
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.components.Body
import com.openscaffoldlabs.spokanegolf.ui.components.Field
import com.openscaffoldlabs.spokanegolf.ui.components.Heading
import com.openscaffoldlabs.spokanegolf.ui.components.Label
import com.openscaffoldlabs.spokanegolf.ui.components.LocalFoldLayout
import com.openscaffoldlabs.spokanegolf.ui.components.Notice
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.ScreenTitle
import com.openscaffoldlabs.spokanegolf.ui.components.Stepper
import com.openscaffoldlabs.spokanegolf.ui.components.TwoPane
import com.openscaffoldlabs.spokanegolf.ui.components.YbButton
import com.openscaffoldlabs.spokanegolf.ui.components.YbCard
import com.openscaffoldlabs.spokanegolf.ui.components.YbChip
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton
import com.openscaffoldlabs.spokanegolf.ui.components.rememberPermission
import com.openscaffoldlabs.spokanegolf.ui.layout.FoldLayoutRules

/** What to do when the golfer taps "Set up by voice", worked out from the phone's microphone permission. */
object SetupVoiceGate {
    sealed interface Decision {
        /** Open voice setup now. */
        data object Proceed : Decision

        /** The permission prompt is up; wait for the answer. */
        data object Wait : Decision

        /** Voice cannot run: go to the manual form and say why in [note]. */
        data class Fallback(val note: String) : Decision
    }

    const val DENIED_NOTE = "Microphone access is off, so setup is by hand. You can allow the microphone in Settings and set up by voice later."
    const val UNAVAILABLE_NOTE = "Speech recognition is not available on this phone, so setup is by hand."

    fun decide(requested: Boolean, granted: Boolean, denied: Boolean): Decision = when {
        !requested -> Decision.Wait
        granted -> Decision.Proceed
        denied -> Decision.Fallback(DENIED_NOTE)
        else -> Decision.Wait
    }
}

private enum class SetupStage { START, VOICE, MANUAL }

/**
 * First-run setup: a choice of "Set up by voice" or "Enter by hand", the voice conversation, and a short paged form.
 * Both paths fill one [VoiceSetupValues] draft that is saved only when the golfer finishes. Skipping keeps defaults.
 */
@Composable
fun InitialSetupScreen(viewModel: AppViewModel) {
    var stageName by rememberSaveable { mutableStateOf(SetupStage.START.name) }
    var startPage by rememberSaveable { mutableIntStateOf(0) }
    var note by rememberSaveable { mutableStateOf<String?>(null) }
    var draft by remember { mutableStateOf(VoiceSetupValues()) }
    val stage = SetupStage.entries.firstOrNull { it.name == stageName } ?: SetupStage.START

    fun toManual(values: VoiceSetupValues, page: Int, why: String?) {
        draft = values
        startPage = page
        note = why
        stageName = SetupStage.MANUAL.name
    }

    when (stage) {
        SetupStage.START -> StartPane(
            note = note,
            onVoiceFallback = { toManual(draft, 0, it) },
            onVoice = { note = null; stageName = SetupStage.VOICE.name },
            onManual = { toManual(draft, 0, null) },
            onSkip = { viewModel.local { markInitialSetupDone() } },
        )
        SetupStage.VOICE -> VoiceSetupPane(
            onFinished = { values -> viewModel.local { applyInitialSetup(values) } },
            onManual = { values, focus -> toManual(values, focus?.manualPage?.ordinal ?: ManualSetupPage.GAMES.ordinal, null) },
            onUnavailable = { toManual(draft, 0, SetupVoiceGate.UNAVAILABLE_NOTE) },
            onSkip = { viewModel.local { markInitialSetupDone() } },
        )
        SetupStage.MANUAL -> ManualSetupPane(
            initial = draft,
            startPage = startPage,
            note = note,
            onBackToStart = { values -> draft = values; note = null; stageName = SetupStage.START.name },
            onFinish = { values -> viewModel.local { applyInitialSetup(values) } },
            onSkip = { viewModel.local { markInitialSetupDone() } },
        )
    }
}

@Composable
private fun StartPane(
    note: String?,
    onVoice: () -> Unit,
    onVoiceFallback: (String) -> Unit,
    onManual: () -> Unit,
    onSkip: () -> Unit,
) {
    val permission = rememberPermission(Manifest.permission.RECORD_AUDIO)
    var requested by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(requested, permission.granted, permission.denied) {
        when (val decision = SetupVoiceGate.decide(requested, permission.granted, permission.denied)) {
            SetupVoiceGate.Decision.Proceed -> { requested = false; onVoice() }
            is SetupVoiceGate.Decision.Fallback -> { requested = false; onVoiceFallback(decision.note) }
            SetupVoiceGate.Decision.Wait -> Unit
        }
    }
    TwoPane(
        left = {
            ScreenTitle("Spokane 19th Hole & Caddie", "Municipal golf, your way")
            Body("A caddie in your pocket for Downriver, Esmeralda, Indian Canyon and The Creek at Qualchan.")
            if (note != null) Notice(note, isProblem = true)
            YbButton(
                "Set up by voice",
                { if (permission.granted) onVoice() else { requested = true; permission.request() } },
                Modifier.fillMaxWidth().semantics { testTag = "setup.voice.start" },
            )
            YbOutlineButton("Enter by hand", onManual, Modifier.fillMaxWidth().semantics { testTag = "setup.manual.start" })
            YbOutlineButton("Skip for now", onSkip, Modifier.fillMaxWidth().semantics { testTag = "setup.skip" })
        },
        right = {
            YbCard {
                Heading("Two ways to start")
                Body("By voice, I ask each question out loud and listen for your answer. You can switch to typing at any time, repeat a question, skip one, or go back.")
                Body("By hand takes five short steps, about a minute.")
                Quiet("Your name and Pass ID stay on this phone and are never sent anywhere. Voice runs on your phone when it can.")
            }
        },
    )
}

// ---- Manual form ---------------------------------------------------------------------------------------------------

private val PAGE_TITLES = mapOf(
    ManualSetupPage.ABOUT_YOU to "Name and Pass ID",
    ManualSetupPage.HANDICAP to "Handicap",
    ManualSetupPage.HOME_COURSE to "Home course",
    ManualSetupPage.BAG_AND_MISS to "Driver and typical miss",
    ManualSetupPage.GAMES to "Favorite games",
)

@Composable
private fun ManualSetupPane(
    initial: VoiceSetupValues,
    startPage: Int,
    note: String?,
    onBackToStart: (VoiceSetupValues) -> Unit,
    onFinish: (VoiceSetupValues) -> Unit,
    onSkip: () -> Unit,
) {
    var values by remember { mutableStateOf(initial) }
    var pageIndex by rememberSaveable { mutableIntStateOf(startPage.coerceIn(0, ManualSetupPage.entries.lastIndex)) }
    val page = ManualSetupPage.entries[pageIndex]
    val last = pageIndex == ManualSetupPage.entries.lastIndex
    TwoPane(
        left = {
            ScreenTitle(PAGE_TITLES.getValue(page), "Step ${pageIndex + 1} of ${ManualSetupPage.entries.size}")
            if (note != null && pageIndex == startPage) Notice(note, isProblem = true)
            YbCard {
                when (page) {
                    ManualSetupPage.ABOUT_YOU -> AboutYouPage(values) { values = it }
                    ManualSetupPage.HANDICAP -> HandicapPage(values) { values = it }
                    ManualSetupPage.HOME_COURSE -> CoursePage(values) { values = it }
                    ManualSetupPage.BAG_AND_MISS -> BagAndMissPage(values) { values = it }
                    ManualSetupPage.GAMES -> GamesPage(values) { values = it }
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                YbOutlineButton(
                    "Back",
                    { if (pageIndex == 0) onBackToStart(values) else pageIndex -= 1 },
                    Modifier.semantics { testTag = "setup.back" },
                )
                Spacer(Modifier.weight(1f))
                if (last) {
                    YbButton("Finish", { onFinish(values) }, Modifier.semantics { testTag = "setup.finish" })
                } else {
                    YbButton("Next", { pageIndex += 1 }, Modifier.semantics { testTag = "setup.next" })
                }
            }
            YbOutlineButton("Skip for now", onSkip, Modifier.fillMaxWidth().semantics { testTag = "setup.skip" })
        },
        right = { if (LocalFoldLayout.current is FoldLayoutRules.Layout.TwoPane) RecapCard(values) },
    )
}

@Composable
private fun AboutYouPage(values: VoiceSetupValues, change: (VoiceSetupValues) -> Unit) {
    Field(
        values.name.orEmpty(), { change(values.copy(name = it.take(40).ifEmpty { null })) }, "Your name",
        Modifier.semantics { testTag = "setup.name" },
    )
    Field(
        values.coursePassID.orEmpty(),
        { typed ->
            val pass = typed.take(24).ifEmpty { null }
            change(values.copy(coursePassID = pass, skipped = if (pass == null) values.skipped + VoiceSetupField.PASS_ID else values.skipped - VoiceSetupField.PASS_ID))
        },
        "Spokane Course Pass ID (optional)", Modifier.semantics { testTag = "setup.passID" },
    )
    Quiet("Stored on this phone only. The app does not check the ID online.")
}

@Composable
private fun HandicapPage(values: VoiceSetupValues, change: (VoiceSetupValues) -> Unit) {
    Body("Roughly where is your handicap?")
    val selected = values.handicap?.range
    for (group in HandicapRange.entries.chunked(2)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (range in group) {
                YbChip(
                    range.displayName, range == selected,
                    {
                        change(
                            if (range == selected) values.cleared(VoiceSetupField.HANDICAP)
                            else values.cleared(VoiceSetupField.HANDICAP).copy(handicap = VoiceHandicap(null, range)),
                        )
                    },
                    Modifier.weight(1f).semantics { testTag = "setup.handicap.${range.name}" },
                )
            }
            if (group.size == 1) Spacer(Modifier.weight(1f))
        }
    }
}

@Composable
private fun CoursePage(values: VoiceSetupValues, change: (VoiceSetupValues) -> Unit) {
    Body("Which City course do you play most?")
    for (course in SpokaneCourses.all) {
        YbChip(
            course.displayName, values.homeCourse == course.slug,
            { change(values.cleared(VoiceSetupField.HOME_COURSE).copy(homeCourse = course.slug)) },
            Modifier.fillMaxWidth().semantics { testTag = "setup.course.${course.slug}" },
        )
    }
    YbChip(
        "No home course", values.homeCourse == null,
        { change(values.skipping(VoiceSetupField.HOME_COURSE)) },
        Modifier.fillMaxWidth().semantics { testTag = "setup.course.none" },
    )
}

@Composable
private fun BagAndMissPage(values: VoiceSetupValues, change: (VoiceSetupValues) -> Unit) {
    Label("How far do you carry your driver?")
    Stepper(
        values.driverYards,
        { change(values.cleared(VoiceSetupField.DRIVER).copy(driverYards = it)) },
        min = DefaultBag.DRIVER_RANGE.first, max = DefaultBag.DRIVER_RANGE.last, start = 235, label = "yd",
        modifier = Modifier.semantics { testTag = "setup.driver" },
    )
    if (values.driverYards != null) YbOutlineButton("Estimate it for me", { change(values.skipping(VoiceSetupField.DRIVER)) })
    Quiet("We build your bag from this. You can set any club later in My Bag.")
    Label("Your typical miss")
    for (group in TypicalMiss.entries.chunked(2)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (miss in group) {
                YbChip(
                    miss.displayName, values.typicalMiss == miss,
                    { change(values.cleared(VoiceSetupField.MISS).copy(typicalMiss = miss)) },
                    Modifier.weight(1f).semantics { testTag = "setup.miss.${miss.name}" },
                )
            }
            if (group.size == 1) Spacer(Modifier.weight(1f))
        }
    }
}

@Composable
private fun GamesPage(values: VoiceSetupValues, change: (VoiceSetupValues) -> Unit) {
    Body("Pick the games you like to play. You can change your mind any time.")
    val chosen = values.favoriteGames.orEmpty()
    for (kind in GameKind.entries) {
        YbChip(
            kind.displayName, kind in chosen,
            {
                val next = GameKind.entries.filter { (it in chosen) != (it == kind) }
                change(values.cleared(VoiceSetupField.GAMES).copy(favoriteGames = next))
            },
            Modifier.fillMaxWidth().semantics { testTag = "setup.game.${kind.name}" },
        )
        Quiet(kind.blurb)
    }
}

/** A read-only list of what has been captured. Nothing here is tappable, so it can sit on the far side of the fold. */
@Composable
internal fun RecapCard(values: VoiceSetupValues) {
    YbCard(Modifier.semantics { testTag = "setup.recap" }) {
        Heading("Your setup")
        Quiet("Read only")
        for (field in VoiceSetupField.entries) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Label(field.label, Modifier.weight(0.4f))
                Body(values.displayValue(field), Modifier.weight(0.6f))
            }
        }
    }
}

