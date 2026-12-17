package com.openscaffoldlabs.spokanegolf.ui.screens

import android.Manifest
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupField
import com.openscaffoldlabs.spokanegolf.core.onboarding.VoiceSetupValues
import com.openscaffoldlabs.spokanegolf.ui.components.Body
import com.openscaffoldlabs.spokanegolf.ui.components.Field
import com.openscaffoldlabs.spokanegolf.ui.components.Heading
import com.openscaffoldlabs.spokanegolf.ui.components.Label
import com.openscaffoldlabs.spokanegolf.ui.components.LocalFoldLayout
import com.openscaffoldlabs.spokanegolf.ui.components.PermissionState
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.ScreenTitle
import com.openscaffoldlabs.spokanegolf.ui.components.ToggleRow
import com.openscaffoldlabs.spokanegolf.ui.components.TwoPane
import com.openscaffoldlabs.spokanegolf.ui.components.YbButton
import com.openscaffoldlabs.spokanegolf.ui.components.YbCard
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton
import com.openscaffoldlabs.spokanegolf.ui.layout.FoldLayoutRules
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import com.openscaffoldlabs.spokanegolf.voice.AndroidSetupVoiceIo
import com.openscaffoldlabs.spokanegolf.voice.SpokaneVoiceEngine
import com.openscaffoldlabs.spokanegolf.voice.VoiceEngineState
import com.openscaffoldlabs.spokanegolf.voice.VoiceSetupController
import com.openscaffoldlabs.spokanegolf.voice.VoiceSetupOutcome
import kotlinx.coroutines.delay

/**
 * The voice setup conversation. The left pane holds every control; in two panes the right pane is a read-only recap, so
 * nothing interactive sits on the fold. Tapping a captured row, or "Switch to typing", continues by hand.
 */
@Composable
fun VoiceSetupPane(
    onFinished: (VoiceSetupValues) -> Unit,
    onManual: (VoiceSetupValues, VoiceSetupField?) -> Unit,
    onUnavailable: () -> Unit,
    onSkip: () -> Unit,
) {
    val context = LocalContext.current
    val engine = remember { SpokaneVoiceEngine(context) { PermissionState.isGranted(context, Manifest.permission.RECORD_AUDIO) } }
    val io = remember { AndroidSetupVoiceIo(context, engine) }
    val controller = remember { VoiceSetupController(io) }
    engine.onFinalTranscript = { controller.heard(it) }

    LaunchedEffect(Unit) {
        if (!engine.isAvailable) {
            onUnavailable()
            return@LaunchedEffect
        }
        // Give the speech engine a moment to wake so the first question is spoken, not just shown.
        io.warmUp()
        var waited = 0
        while (!io.speechSettled && waited < 2000) {
            delay(100)
            waited += 100
        }
        controller.begin()
    }
    // The microphone closes the moment the app leaves the foreground.
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) {
        controller.pause()
        engine.stopEverything()
    }
    DisposableEffect(Unit) {
        onDispose {
            engine.destroy()
            io.shutdown()
        }
    }
    LaunchedEffect(controller.outcome) {
        when (val outcome = controller.outcome) {
            is VoiceSetupOutcome.Finished -> { engine.stopEverything(); onFinished(outcome.values) }
            is VoiceSetupOutcome.Manual -> { engine.stopEverything(); onManual(outcome.values, outcome.focus) }
            null -> Unit
        }
    }

    val listening = engine.state == VoiceEngineState.Listening
    val problem = controller.problem ?: (engine.state as? VoiceEngineState.Unavailable)?.message
    var typed by rememberSaveable { mutableStateOf("") }
    val values = controller.values

    TwoPane(
        left = {
            ScreenTitle("Set up by voice", controller.progressText)
            YbCard {
                Heading(
                    if (controller.isReviewing) "Here is what I have. Say save, or say change and a field name." else controller.question,
                    Modifier.semantics { testTag = "setup.voice.question" },
                )
                Quiet(
                    when {
                        problem != null -> problem
                        controller.isSpeaking -> "Speaking"
                        listening -> "Listening"
                        else -> "Tap Answer when you are ready"
                    },
                    Modifier.semantics { testTag = "setup.voice.status" },
                )
                if (listening && engine.partialTranscript.isNotEmpty()) {
                    Body(engine.partialTranscript, Modifier.semantics { testTag = "setup.voice.transcript" }, YardageColors.Booked)
                } else if (controller.heardLine.isNotEmpty()) {
                    Quiet("Heard: “${controller.heardLine}”", Modifier.semantics { testTag = "setup.voice.heard" })
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    YbButton(
                        if (listening) "Done talking" else "Answer",
                        { controller.toggleListening() },
                        Modifier.semantics { testTag = "setup.voice.listen" },
                        enabled = problem == null && !controller.isSpeaking,
                    )
                    YbOutlineButton("Repeat", { controller.repeatPrompt() }, Modifier.semantics { testTag = "setup.voice.repeat" })
                }
                ToggleRow(
                    "Speak the questions", !controller.muted, { controller.muted = !it },
                    Modifier.semantics { testTag = "setup.voice.mute" },
                )
                if (problem != null) {
                    YbOutlineButton("Enter by hand", { controller.switchToTyping() }, Modifier.semantics { testTag = "setup.voice.manualFallback" })
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Top) {
                Field(typed, { typed = it }, "Or type your answer", Modifier.weight(1f).semantics { testTag = "setup.voice.text" })
                YbOutlineButton(
                    "Send", { controller.heard(typed); typed = "" },
                    Modifier.padding(top = 4.dp).semantics { testTag = "setup.voice.send" },
                    enabled = typed.isNotBlank(),
                )
            }
            if (controller.isReviewing) {
                YbButton("Save and finish", { controller.confirm() }, Modifier.fillMaxWidth().semantics { testTag = "setup.voice.save" })
                Quiet("Tap any row below to change it by hand. Nothing leaves this phone.")
            }
            YbCard {
                Heading("What I have so far")
                for (field in VoiceSetupField.entries) {
                    CapturedRow(field.label, values.displayValue(field), values.isAnswered(field), "setup.voice.row.${field.name}") {
                        controller.editByHand(field)
                    }
                }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                YbOutlineButton("Back", { controller.back() }, Modifier.semantics { testTag = "setup.voice.back" }, enabled = controller.canGoBack)
                YbOutlineButton("Skip", { controller.skip() }, Modifier.semantics { testTag = "setup.voice.skip" }, enabled = controller.canSkip)
                Spacer(Modifier.weight(1f))
                YbOutlineButton("Switch to typing", { controller.switchToTyping() }, Modifier.semantics { testTag = "setup.voice.typing" })
            }
            YbOutlineButton("Skip setup for now", onSkip, Modifier.fillMaxWidth().semantics { testTag = "setup.skip" })
        },
        right = { if (LocalFoldLayout.current is FoldLayoutRules.Layout.TwoPane) RecapCard(values) },
    )
}

/** One captured value, tappable to change it by hand. At least 48dp tall. */
@Composable
private fun CapturedRow(label: String, value: String, answered: Boolean, tag: String, onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = FoldLayoutRules.MIN_TOUCH_TARGET_DP.dp)
            .semantics { testTag = tag }
            .background(YardageColors.Sheet, RoundedCornerShape(8.dp))
            .border(1.dp, YardageColors.Rule, RoundedCornerShape(8.dp))
            .clickable(role = Role.Button, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Label(label, Modifier.width(104.dp))
        Body(value, Modifier.weight(1f), if (answered) YardageColors.Ink else YardageColors.QuietInk)
        Text("Edit", color = YardageColors.Booked)
    }
}
