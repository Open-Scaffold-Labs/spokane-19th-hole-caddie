package com.openscaffoldlabs.spokanegolf.ui.screens

import android.Manifest
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.openscaffoldlabs.spokanegolf.core.voice.ParsedVoiceCommand
import com.openscaffoldlabs.spokanegolf.core.voice.ReplyHaptic
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceListeningPolicy
import com.openscaffoldlabs.spokanegolf.state.AppState
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.components.Body
import com.openscaffoldlabs.spokanegolf.ui.components.Field
import com.openscaffoldlabs.spokanegolf.ui.components.Heading
import com.openscaffoldlabs.spokanegolf.ui.components.PermissionState
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.ToggleRow
import com.openscaffoldlabs.spokanegolf.ui.components.YbButton
import com.openscaffoldlabs.spokanegolf.ui.components.YbCard
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton
import com.openscaffoldlabs.spokanegolf.ui.components.rememberPermission
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import com.openscaffoldlabs.spokanegolf.voice.AudioRoutes
import com.openscaffoldlabs.spokanegolf.voice.SpokaneSpeaker
import com.openscaffoldlabs.spokanegolf.voice.SpokaneVoiceEngine
import com.openscaffoldlabs.spokanegolf.voice.VoiceCaddieController
import com.openscaffoldlabs.spokanegolf.voice.VoiceDraft
import com.openscaffoldlabs.spokanegolf.voice.VoiceEngineState
import com.openscaffoldlabs.spokanegolf.voice.VoiceHost
import kotlinx.coroutines.delay

/** Everything the bar shows about the microphone side, so the screenshot test can set it without a real recognizer. */
data class MicUi(
    val engineState: VoiceEngineState = VoiceEngineState.Idle,
    val partial: String = "",
    val granted: Boolean = true,
    val denied: Boolean = false,
    val available: Boolean = true,
    val onDevice: Boolean = true,
)

/**
 * Where the voice goes, in plain words, for what this phone can do right now. Never claims on-device processing the
 * phone does not have: without an on-device recognizer the phone's own speech service listens, and it may use its maker's
 * server. This app never saves the audio or sends it anywhere itself.
 */
internal fun voicePrivacyLine(mic: MicUi): String = when {
    !mic.available -> "This phone has no speech recognizer, so nothing you say is heard. Type instead."
    mic.onDevice -> "Your voice is turned into text on your phone and is never saved or sent by this app."
    else -> "This phone has no on-device recognizer, so it uses the phone's own speech service. That service may send your voice to its maker's servers. This app never saves your voice or sends it anywhere itself."
}

/** The short line at the right of the bar header: where the voice is turned into text, for what this phone can do right now. */
internal fun voiceHeaderLabel(mic: MicUi): String = when {
    !mic.available -> "Typing only"
    mic.onDevice -> "On your phone"
    else -> "Phone's speech service"
}

/** Hold to talk, "Hey Spokane" for an active round, a text box, and the confirmation chip. Wires the engine to the screen. */
@Composable
fun VoiceCaddieBar(viewModel: AppViewModel, state: AppState, host: VoiceHost, roundActive: Boolean, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val permission = rememberPermission(Manifest.permission.RECORD_AUDIO)
    val settings by rememberUpdatedState(state.settings)
    val engine = remember { SpokaneVoiceEngine(context) { PermissionState.isGranted(context, Manifest.permission.RECORD_AUDIO) } }
    val speaker = remember { SpokaneSpeaker(context) { engine.setSpeaking(it) } }
    val controller = remember {
        VoiceCaddieController(host) { text ->
            val allowed = settings.speakOnPhoneSpeaker || AudioRoutes.privateOutputConnected(context)
            allowed && speaker.speak(text)
        }
    }
    engine.onFinalTranscript = { controller.submit(it) }

    fun refreshWake() {
        val phase = if (lifecycleOwner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) VoiceListeningPolicy.Phase.ACTIVE else VoiceListeningPolicy.Phase.INACTIVE
        val on = permission.granted && VoiceListeningPolicy.shouldListenForWakePhrase(settings.heySpokaneEnabled, roundActive, phase)
        engine.setWakeWordEnabled(on)
    }

    // The microphone closes the moment the app leaves the foreground, and the recognizer is destroyed with it.
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) {
        engine.stopEverything()
        speaker.stop()
    }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { refreshWake() }
    LaunchedEffect(settings.heySpokaneEnabled, roundActive, permission.granted) { refreshWake() }
    LaunchedEffect(Unit) { speaker.warmUp() }
    // A reply already being spoken when Competition Mode turns on is cut off.
    LaunchedEffect(state.settings.competitionMode) { if (state.settings.competitionMode) speaker.stop() }
    DisposableEffect(Unit) {
        onDispose {
            engine.destroy()
            speaker.shutdown()
        }
    }

    val haptic = LocalHapticFeedback.current
    LaunchedEffect(controller.hapticTick) {
        if (controller.hapticTick > 0) {
            haptic.performHapticFeedback(if (controller.hapticKind == ReplyHaptic.LONG_TAP) HapticFeedbackType.LongPress else HapticFeedbackType.TextHandleMove)
        }
    }
    val draft = controller.draft
    LaunchedEffect(draft?.id) {
        if (draft != null && draft.autoCommits) {
            delay(VoiceCaddieController.AUTO_COMMIT_SECONDS * 1000L)
            controller.autoCommit(draft.id)
        }
    }

    VoiceCaddieBarContent(
        controller = controller,
        competitionMode = state.settings.competitionMode,
        mic = MicUi(
            engineState = engine.state, partial = engine.partialTranscript, granted = permission.granted, denied = permission.denied,
            available = engine.isAvailable, onDevice = engine.isOnDevice,
        ),
        heyEnabled = state.settings.heySpokaneEnabled,
        roundActive = roundActive,
        speakOnSpeaker = state.settings.speakOnPhoneSpeaker,
        onTalkStart = { if (permission.granted) engine.startPushToTalk() else permission.request() },
        onTalkEnd = { engine.stopPushToTalk() },
        onAllowMic = permission::request,
        onOpenSettings = permission::openAppSettings,
        onHeyChange = { viewModel.local { setHeySpokane(it) } },
        onSpeakerChange = { viewModel.local { setSpeakOnPhoneSpeaker(it) } },
        introSeen = state.settings.voiceIntroSeen,
        onIntroDone = { viewModel.local { markVoiceIntroSeen() } },
        modifier = modifier,
    )
}

@Composable
fun VoiceCaddieBarContent(
    controller: VoiceCaddieController,
    competitionMode: Boolean,
    mic: MicUi,
    heyEnabled: Boolean,
    roundActive: Boolean,
    speakOnSpeaker: Boolean,
    onTalkStart: () -> Unit,
    onTalkEnd: () -> Unit,
    onAllowMic: () -> Unit,
    onOpenSettings: () -> Unit,
    onHeyChange: (Boolean) -> Unit,
    onSpeakerChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    introSeen: Boolean = true,
    onIntroDone: () -> Unit = {},
) {
    YbCard(modifier) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            Heading("Voice Caddie")
            Quiet(voiceHeaderLabel(mic))
        }
        // The Competition Mode badge shows once, in the Play header, and never inside a card.
        if (!introSeen) FirstRunIntro(mic, onIntroDone)
        MicNotice(mic, onAllowMic, onOpenSettings)
        TalkButton(mic, onTalkStart, onTalkEnd)
        (mic.engineState as? VoiceEngineState.Unavailable)?.let { Text(it.message, style = MaterialTheme.typography.bodySmall, color = YardageColors.Now) }
        if (mic.partial.isNotEmpty()) Quiet("Hearing: \"${mic.partial}\"")
        ToggleRow(
            label = "Hey Spokane",
            detail = if (roundActive) "Say \"Hey Spokane\" then your score. Listens only while this screen is open." else "Available once you have scored a hole or started a scorecard.",
            checked = heyEnabled && roundActive,
            onChange = { if (roundActive) onHeyChange(it) },
        )
        ToggleRow(
            label = "Speak replies on the phone speaker",
            detail = "Off: replies are spoken only through earbuds or a headset.",
            checked = speakOnSpeaker,
            onChange = onSpeakerChange,
        )
        TextEntry(controller)
        controller.draft?.let { Chip(it, controller) }
        if (controller.draft == null) ReplyLine(controller, competitionMode)
    }
}

/** First-run explanation, shown once: how to wake the caddie, what it can log, and where the voice goes. */
@Composable
private fun FirstRunIntro(mic: MicUi, onDone: () -> Unit) {
    Heading("Meet your Voice Caddie")
    Body("Say \"Hey Spokane\" during a round, or hold the button, then talk the way you would to a playing partner.")
    Quiet("Try: \"hole 4, five\", \"seven iron, 150 out, short right\", \"note, pulled it left\", \"change club to eight iron\", \"undo\".")
    Quiet("Setup by voice: \"I'm a 14 handicap, I play Downriver, I hit my driver 240, I miss right.\"")
    Body("${voicePrivacyLine(mic)} The microphone is used only while this screen is open. \"Hey Spokane\" is off until you turn it on below.")
    YbButton("Got it", onDone)
}

@Composable
private fun MicNotice(mic: MicUi, onAllow: () -> Unit, onOpenSettings: () -> Unit) {
    if (!mic.available) {
        Quiet("This phone has no speech recognizer, so hold to talk is off. Type below instead.")
        return
    }
    when {
        mic.granted -> if (!mic.onDevice) {
            Quiet("This phone has no on-device recognizer. It asks the phone's own speech service to work offline, which not every phone can do.")
        }
        mic.denied -> {
            Body("The microphone is off for this app. Allow it in your phone's settings to talk to your caddie, or type below instead.")
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                YbButton("Open app settings", onOpenSettings)
                YbOutlineButton("Ask again", onAllow)
            }
        }
        else -> {
            Body("Hold to talk uses the microphone only while this screen is open. ${voicePrivacyLine(mic)}")
            YbButton("Allow microphone", onAllow)
        }
    }
}

@Composable
private fun TalkButton(mic: MicUi, onStart: () -> Unit, onEnd: () -> Unit) {
    val listening = mic.engineState == VoiceEngineState.Listening
    val label = if (listening) "Listening..." else "Hold to talk"
    Box(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 56.dp)
            .background(if (listening) YardageColors.Now else YardageColors.Booked, RoundedCornerShape(8.dp))
            .pointerInput(Unit) {
                detectTapGestures(onPress = {
                    onStart()
                    tryAwaitRelease()
                    onEnd()
                })
            }
            .semantics {
                role = Role.Button
                contentDescription = "Hold to talk. Press and hold, say your score, then let go. Double tap to start or stop."
                onClick(label = if (listening) "Stop listening" else "Start listening") {
                    if (listening) onEnd() else onStart()
                    true
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        Text(label, style = MaterialTheme.typography.titleMedium, color = androidx.compose.ui.graphics.Color.White, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
private fun TextEntry(controller: VoiceCaddieController) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f)) {
            Field(controller.typedText, { controller.typedText = it }, "Or type: hole 4, five")
        }
        YbOutlineButton("Send", onClick = controller::submitTyped, enabled = controller.typedText.isNotBlank())
    }
}

@Composable
private fun Chip(draft: VoiceDraft, controller: VoiceCaddieController) {
    val waiting = draft.outcome.needsQuestion != null
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min)) {
        Box(Modifier.width(3.dp).fillMaxHeight().background(YardageColors.Booked))
        Spacer(Modifier.width(10.dp))
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(draft.summary, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Quiet("${draft.sourceLabel}: \"${draft.transcript}\"")
            draft.outcome.needsQuestion?.let { Text(it.text, style = MaterialTheme.typography.bodyMedium, color = YardageColors.Now, fontWeight = FontWeight.SemiBold) }
            for (w in draft.outcome.warnings) Text(w, style = MaterialTheme.typography.bodySmall, color = YardageColors.Now)
            Quiet(controller.statusLine)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                YbButton("Log", controller::commitDraft, enabled = !waiting)
                YbOutlineButton("Edit", controller::editDraft)
                YbOutlineButton("Undo", controller::undo)
            }
        }
    }
}

@Composable
private fun ReplyLine(controller: VoiceCaddieController, competitionMode: Boolean) {
    val reply = controller.visibleReply(competitionMode)
    if (reply != null && reply.text.isNotEmpty()) Body(reply.text) else Quiet(controller.statusLine)
    if (controller.canUndoLast) YbOutlineButton("Undo last", controller::undo)
}

