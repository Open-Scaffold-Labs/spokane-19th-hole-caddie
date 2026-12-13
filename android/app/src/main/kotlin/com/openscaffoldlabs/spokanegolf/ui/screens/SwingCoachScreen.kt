package com.openscaffoldlabs.spokanegolf.ui.screens

import android.Manifest
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.openscaffoldlabs.spokanegolf.core.swing.SampleSwingSequence
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCoachPrompt
import com.openscaffoldlabs.spokanegolf.core.swing.SwingKeyframePhase
import com.openscaffoldlabs.spokanegolf.core.swing.SwingMeasurementNotes
import com.openscaffoldlabs.spokanegolf.core.swing.SwingMetricKind
import com.openscaffoldlabs.spokanegolf.core.swing.SwingMetricStatus
import com.openscaffoldlabs.spokanegolf.core.swing.SwingOverlayKind
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.swing.SwingCameraPanel
import com.openscaffoldlabs.spokanegolf.swing.SwingCoachModel
import com.openscaffoldlabs.spokanegolf.swing.SwingOverlayCanvas
import com.openscaffoldlabs.spokanegolf.swing.clearSwingClips
import com.openscaffoldlabs.spokanegolf.ui.components.Body
import com.openscaffoldlabs.spokanegolf.ui.components.Heading
import com.openscaffoldlabs.spokanegolf.ui.components.Label
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.Rule
import com.openscaffoldlabs.spokanegolf.ui.components.ScreenTitle
import com.openscaffoldlabs.spokanegolf.ui.components.TwoPane
import com.openscaffoldlabs.spokanegolf.ui.components.YbButton
import com.openscaffoldlabs.spokanegolf.ui.components.YbCard
import com.openscaffoldlabs.spokanegolf.ui.components.YbChip
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton
import com.openscaffoldlabs.spokanegolf.ui.components.rememberPermission
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import java.io.File

/**
 * The on-device Swing Coach. One column on a phone; at 760 dp and up the frame and keyframes sit in the left pane and the
 * coach's answers and numbers in the right pane, with nothing in the 40 dp strip between them.
 */
@Composable
fun SwingCoachScreen(viewModel: AppViewModel, switcher: @Composable ColumnScope.() -> Unit) {
    val coach = viewModel.swingCoach
    val context = LocalContext.current
    val scope = viewModel.scope
    var cameraOpen by rememberSaveable { mutableStateOf(false) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) coach.startImport(scope, context, uri)
    }
    val camera = rememberPermission(Manifest.permission.CAMERA)

    TwoPane(
        left = {
            ScreenTitle("Swing Coach", "The Caddie, on this phone")
            switcher()
            YbCard {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    YbButton("Import swing video", enabled = !coach.isAnalyzing, onClick = {
                        picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.VideoOnly))
                    })
                    YbOutlineButton("Record a swing", enabled = !coach.isAnalyzing, onClick = { cameraOpen = true })
                }
                if (!coach.isSample) YbOutlineButton("Show sample", onClick = { coach.showSample() })
                Quiet("Analyzed on this phone. Your video is never uploaded.")
                if (cameraOpen) {
                    when {
                        camera.granted -> {
                            Rule()
                            SwingCameraPanel(
                                onRecorded = { uri, file: File ->
                                    cameraOpen = false
                                    coach.startImport(scope, context, uri) { file.delete() }
                                },
                                onClose = { cameraOpen = false; clearSwingClips(context) },
                            )
                        }
                        camera.denied -> {
                            Rule()
                            Body("The camera is off for this app. Allow it in your phone's settings to record a swing, or import a video instead.")
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                YbButton("Open app settings", camera::openAppSettings)
                                YbOutlineButton("Ask again", camera::request)
                            }
                        }
                        else -> {
                            Rule()
                            Body("Swing Coach uses the camera only to record your swing on this phone. No sound is recorded, and the clip is deleted as soon as it has been analyzed.")
                            YbButton("Allow camera", camera::request)
                        }
                    }
                }
            }
            if (coach.isSample) Quiet(SampleSwingSequence.label)
            if (coach.isAnalyzing) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    CircularProgressIndicator(Modifier.width(24.dp), color = YardageColors.Booked, strokeWidth = 2.dp)
                    Quiet("Analyzing on this phone...")
                }
            }
            coach.errorMessage?.let { Text(it, style = MaterialTheme.typography.bodyMedium, color = YardageColors.Now) }
            FrameView(coach)
            KeyframeChips(coach)
            MarkChips(coach)
        },
        right = { CoachColumn(coach) },
    )
}

@Composable
private fun FrameView(coach: SwingCoachModel) {
    val phase = coach.session.selectedPhase
    SwingOverlayCanvas(
        frame = coach.frameFor(phase),
        still = coach.stills[phase],
        aspectRatio = coach.capture.aspectRatio,
        overlay = coach.report?.overlay,
        phase = phase,
        visible = coach.session.visibleOverlays,
        hipShiftLabel = coach.report?.metric(SwingMetricKind.HIP_SHIFT_TOWARD_BALL)?.formattedValue,
    )
}

@Composable
private fun KeyframeChips(coach: SwingCoachModel) {
    Label("Keyframe")
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (phase in SwingKeyframePhase.entries) {
            YbChip(phase.title, phase == coach.session.selectedPhase, { coach.select(phase) }, Modifier.weight(1f))
        }
    }
}

@Composable
private fun MarkChips(coach: SwingCoachModel) {
    Label("Marks")
    for (pair in SwingOverlayKind.entries.chunked(3)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (kind in pair) YbChip(kind.title, kind in coach.session.visibleOverlays, { coach.toggle(kind) }, Modifier.weight(1f))
            repeat(3 - pair.size) { Row(Modifier.weight(1f)) {} }
        }
    }
}

@Composable
private fun ColumnScope.CoachColumn(coach: SwingCoachModel) {
    Heading("Ask the coach", Modifier.padding(top = 8.dp))
    for (pair in SwingCoachPrompt.entries.chunked(2)) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (prompt in pair) {
                YbChip(prompt.pillTitle, coach.session.activePrompt == prompt, { coach.ask(prompt) }, Modifier.weight(1f))
            }
        }
    }
    val answer = coach.answer
    if (answer != null) {
        YbCard {
            Text(answer.headline, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
            Quiet("Showing ${answer.focusPhase.title}")
            for (line in answer.body) Body(line)
        }
    } else {
        Quiet("Tap a question. The coach jumps to the keyframe that answers it and draws the marks that explain it.")
    }
    val report = coach.report ?: return
    YbCard {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.SpaceBetween) {
            Heading("Swing score")
            Row(verticalAlignment = Alignment.Bottom) {
                Text(report.swingScore.toString(), style = MaterialTheme.typography.headlineLarge)
                Quiet(" / 100")
            }
        }
        Quiet("Angles and distances: ${SwingMeasurementNotes.estimateLabel}")
        for (metric in report.metrics) {
            Rule()
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Body(metric.kind.title)
                    Quiet("${metric.reference.label} ${metric.formattedReference}")
                }
                Text(
                    "~${metric.formattedValue}",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                    color = if (metric.status == SwingMetricStatus.IN_RANGE) YardageColors.Arrived else YardageColors.Now,
                )
            }
        }
        Quiet(SwingMeasurementNotes.benchmarkNote)
        report.cameraView?.let { Quiet("Camera: ${it.title}, detected from your address position") }
        for (note in report.notes) Quiet(note)
        if (report.isSampleData) Quiet(SampleSwingSequence.label)
    }
    if (report.findings.isNotEmpty()) {
        YbCard {
            Heading("What to work on")
            report.findings.forEachIndexed { index, finding ->
                if (index > 0) Rule()
                Text("${index + 1}. ${finding.title}, −${finding.severity}", style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                Quiet(finding.detail)
                Text("Drill: ${finding.drill.title}", style = MaterialTheme.typography.bodySmall, color = YardageColors.Booked)
            }
        }
    }
}
