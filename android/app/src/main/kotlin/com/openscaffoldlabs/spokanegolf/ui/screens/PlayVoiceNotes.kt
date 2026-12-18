package com.openscaffoldlabs.spokanegolf.ui.screens

import android.Manifest
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceContext
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceNoteInterpretation
import com.openscaffoldlabs.spokanegolf.core.voice.VoiceNoteInterpreter
import com.openscaffoldlabs.spokanegolf.ui.components.Body
import com.openscaffoldlabs.spokanegolf.ui.components.Heading
import com.openscaffoldlabs.spokanegolf.ui.components.PermissionState
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.YbButton
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton
import com.openscaffoldlabs.spokanegolf.ui.components.rememberPermission
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import com.openscaffoldlabs.spokanegolf.voice.SpokaneVoiceEngine
import com.openscaffoldlabs.spokanegolf.voice.VoiceEngineState

/**
 * Voice notes for one course and hole, kept on this phone only (nothing sent to a server). Keyed by course and
 * hole so each hole keeps its own notes.
 */
object PlayVoiceNoteStore {
    private const val PREFS = "play.voiceNotes"
    private const val SEPARATOR = "\u001E"

    private fun key(courseSlug: String, hole: Int) = "$courseSlug.$hole"

    fun load(context: Context, courseSlug: String, hole: Int): List<String> =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(key(courseSlug, hole), null)
            ?.split(SEPARATOR)?.filter { it.isNotEmpty() } ?: emptyList()

    fun save(context: Context, notes: List<String>, courseSlug: String, hole: Int) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString(key(courseSlug, hole), notes.joinToString(SEPARATOR)).apply()
    }
}

/**
 * Tools drawer > Voice Notes: hold to talk, and the words are transcribed on this phone by the same speech
 * recognition the Voice Caddie uses. The microphone opens only while the button is held: no wake word, no
 * background recording, no audio kept.
 *
 * The transcription goes through the same VoiceCaddieParser the Voice Caddie uses. When it describes shots or the
 * hole result, the golfer sees what was understood and confirms or discards it before anything is saved. The note
 * text is always kept. When nothing parses as stats, the note is saved as plain text.
 */
@Composable
fun PlayVoiceNotes(
    courseSlug: String,
    courseName: String,
    holeNumber: Int,
    par: Int?,
    onConfirmStats: (VoiceNoteInterpretation) -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val permission = rememberPermission(Manifest.permission.RECORD_AUDIO)
    val engine = remember { SpokaneVoiceEngine(context) { PermissionState.isGranted(context, Manifest.permission.RECORD_AUDIO) } }
    var notes by remember(courseSlug, holeNumber) { mutableStateOf(PlayVoiceNoteStore.load(context, courseSlug, holeNumber)) }
    var holding by remember { mutableStateOf(false) }
    var status by remember { mutableStateOf("Hold the button and speak your note.") }
    var pending by remember { mutableStateOf<VoiceNoteInterpretation?>(null) }
    var typed by remember { mutableStateOf("") }

    fun keepNote(text: String) {
        notes = notes + text
        PlayVoiceNoteStore.save(context, notes, courseSlug, holeNumber)
    }

    fun receive(text: String) {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return
        val interpretation = VoiceNoteInterpreter.interpret(trimmed, VoiceContext(currentHole = holeNumber, par = par))
        if (interpretation.hasStats) {
            pending = interpretation
            status = "Check what was understood, then confirm or discard."
        } else {
            keepNote(trimmed)
            status = "Saved as a note to $courseName hole $holeNumber."
        }
    }

    DisposableEffect(engine) {
        engine.onFinalTranscript = { receive(it) }
        onDispose {
            // Leaving always closes the microphone.
            engine.stopEverything()
        }
    }

    Column(modifier.fillMaxWidth().testTag("play.voiceNotes"), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Heading("Voice Notes · Hole $holeNumber")
        Quiet("Transcribed on this phone. Audio is not saved and never leaves the phone.")

        Box(
            Modifier.fillMaxWidth().heightIn(min = 52.dp)
                .background(if (holding) YardageColors.Ink else YardageColors.Sheet, RoundedCornerShape(10.dp))
                .border(1.5.dp, YardageColors.Ink, RoundedCornerShape(10.dp))
                .pointerInput(permission.granted) {
                    awaitEachGesture {
                        awaitFirstDown()
                        if (!permission.granted) {
                            permission.request()
                            waitForUpOrCancellation()
                            return@awaitEachGesture
                        }
                        holding = true
                        status = "Listening…"
                        engine.startPushToTalk()
                        waitForUpOrCancellation()
                        holding = false
                        engine.stopPushToTalk()
                        val state = engine.state
                        if (state is VoiceEngineState.Unavailable) status = state.message
                    }
                }
                .testTag("play.voiceNotes.record")
                .semantics { contentDescription = "Hold to record a voice note" },
            contentAlignment = Alignment.Center,
        ) {
            Text(
                if (holding) "Listening… release to finish" else "Hold to record",
                fontWeight = FontWeight.SemiBold, fontSize = 17.sp,
                color = if (holding) YardageColors.Sheet else YardageColors.Ink,
            )
        }
        if (!permission.granted) Quiet("Allow the microphone to speak a note, or type it below.")
        if (holding && engine.partialTranscript.isNotEmpty()) {
            Body(engine.partialTranscript, Modifier.testTag("play.voiceNotes.partial"))
        }

        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(
                value = typed,
                onValueChange = { typed = it },
                placeholder = { Text("Or type the note") },
                singleLine = true,
                modifier = Modifier.weight(1f).heightIn(min = 44.dp).testTag("play.voiceNotes.typed"),
            )
            YbOutlineButton("Use", {
                val text = typed.trim()
                if (text.isNotEmpty()) {
                    typed = ""
                    receive(text)
                }
            }, Modifier.testTag("play.voiceNotes.useTyped"))
        }

        pending?.let { interpretation ->
            Column(
                Modifier.fillMaxWidth().border(1.dp, YardageColors.Ink, RoundedCornerShape(10.dp)).padding(12.dp)
                    .testTag("play.voiceNotes.confirmation"),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Body("Heard: “${interpretation.transcript}”")
                Quiet("Understood")
                for (line in interpretation.summaryLines) Body("• $line")
                Quiet("The note text is saved too.")
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    YbButton("Confirm and save", {
                        onConfirmStats(interpretation)
                        keepNote(interpretation.transcript)
                        pending = null
                        status = "Saved stats and note to $courseName hole $holeNumber."
                    }, Modifier.testTag("play.voiceNotes.confirm"))
                    YbOutlineButton("Discard", {
                        pending = null
                        status = "Discarded. Nothing was saved."
                    }, Modifier.testTag("play.voiceNotes.discard"))
                }
            }
        }

        Quiet(status, Modifier.testTag("play.voiceNotes.status"))

        if (notes.isEmpty()) {
            Body("No voice notes for $courseName hole $holeNumber yet.", color = YardageColors.QuietInk)
        } else {
            notes.forEachIndexed { index, note ->
                Row(Modifier.fillMaxWidth().testTag("play.voiceNotes.note"), verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Body(note, Modifier.weight(1f))
                    Box(
                        Modifier.size(44.dp).semantics { contentDescription = "Delete voice note" }
                            .clickable {
                                notes = notes.filterIndexed { i, _ -> i != index }
                                PlayVoiceNoteStore.save(context, notes, courseSlug, holeNumber)
                            },
                        contentAlignment = Alignment.Center,
                    ) { Text("✕", color = YardageColors.QuietInk, fontSize = 16.sp) }
                }
            }
        }
        Spacer(Modifier.size(4.dp))
    }
}

