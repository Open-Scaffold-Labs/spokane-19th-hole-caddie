package com.openscaffoldlabs.spokanegolf.ui.screens

import android.Manifest
import android.net.Uri
import android.widget.VideoView
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.openscaffoldlabs.spokanegolf.core.swing.SampleSwingSequence
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCoachPrompt
import com.openscaffoldlabs.spokanegolf.core.swing.SwingKeyframePhase
import com.openscaffoldlabs.spokanegolf.core.swing.SwingMeasurementNotes
import com.openscaffoldlabs.spokanegolf.core.swing.SwingMetricKind
import com.openscaffoldlabs.spokanegolf.core.swing.SwingMetricStatus
import com.openscaffoldlabs.spokanegolf.core.swing.SwingOverlayKind
import com.openscaffoldlabs.spokanegolf.core.swing.SwingOverlayMath
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.swing.SwingCameraPanel
import com.openscaffoldlabs.spokanegolf.swing.SwingCoachModel
import com.openscaffoldlabs.spokanegolf.swing.SwingOverlayCanvas
import com.openscaffoldlabs.spokanegolf.swing.SwingOverlayLegend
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
import kotlinx.coroutines.delay
import java.io.File
import java.text.DateFormat
import java.util.Date

/**
 * The on-device Swing Coach. One column on a phone; at 760 dp and up the frame and keyframes sit in the left pane and the
 * coach's answers and numbers in the right pane, with nothing in the 40 dp strip between them.
 */
@Composable
fun SwingCoachScreen(viewModel: AppViewModel) {
    val coach = viewModel.swingCoach
    val context = LocalContext.current
    val scope = viewModel.scope
    var cameraOpen by rememberSaveable { mutableStateOf(false) }
    var videoOpen by rememberSaveable { mutableStateOf(false) }
    var videoError by rememberSaveable { mutableStateOf<String?>(null) }

    LaunchedEffect(Unit) { coach.attachStore(context) }

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) {
            videoError = null
            coach.startImport(scope, context, uri)
        }
    }
    val camera = rememberPermission(Manifest.permission.CAMERA)

    if (videoOpen) {
        val uriString = coach.videoUri
        if (uriString != null) {
            SwingVideoOverlayDialog(
                uri = Uri.parse(uriString),
                coach = coach,
                onClose = { videoOpen = false },
                onUnavailable = {
                    videoOpen = false
                    videoError = "The original video is unavailable on this phone. Showing keyframe stills instead."
                },
            )
        } else {
            videoOpen = false
        }
    }

    TwoPane(
        left = {
            ScreenTitle("Swing Coach", "Down-the-line or face-on view")
            YbCard {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    YbButton("Import swing video", enabled = !coach.isAnalyzing, onClick = {
                        picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.VideoOnly))
                    })
                    YbOutlineButton("Record a swing", enabled = !coach.isAnalyzing, onClick = { cameraOpen = true })
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (!coach.isSample && coach.videoUri != null) {
                        YbOutlineButton("Play video", onClick = {
                            videoError = null
                            videoOpen = true
                        })
                    }
                    if (!coach.isSample) YbOutlineButton("Show sample", onClick = { coach.showSample() })
                }
                videoError?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = YardageColors.Now) }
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
    val previewTime = coach.playbackPreviewTime
    val previewReport = coach.report
    if (previewTime != null && previewReport != null) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Quiet("Playback overlay preview · sample swing")
            SwingOverlayCanvas(
                frame = SwingOverlayMath.poseFrame(coach.capture, previewTime),
                still = null,
                aspectRatio = coach.capture.aspectRatio,
                overlay = previewReport.overlay,
                phase = SwingKeyframePhase.IMPACT,
                visible = coach.session.visibleOverlays,
                hipShiftLabel = null,
                keyframes = previewReport.keyframes,
                splitHandPathOverride = SwingOverlayMath.handPathUpTo(
                    previewReport.overlay.handPath, previewReport.keyframes, coach.capture.frames, previewTime,
                ),
                swingPlaneOverride = coach.resolvedSwingPlane,
                comparison = coach.comparisonPath,
            )
            SwingOverlayLegend(
                showHandPath = true,
                showSwingPlane = SwingOverlayKind.SWING_PLANE in coach.session.visibleOverlays && coach.resolvedSwingPlane != null,
                comparisonLabel = coach.comparisonPath?.label,
            )
        }
        return
    }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SwingOverlayCanvas(
            frame = coach.frameFor(phase),
            still = coach.stills[phase],
            aspectRatio = coach.capture.aspectRatio,
            overlay = coach.report?.overlay,
            phase = phase,
            visible = coach.session.visibleOverlays,
            hipShiftLabel = coach.report?.metric(SwingMetricKind.HIP_SHIFT_TOWARD_BALL)?.formattedValue,
            keyframes = coach.report?.keyframes,
            swingPlaneOverride = coach.resolvedSwingPlane,
            comparison = coach.comparisonPath,
        )
        SwingOverlayLegend(
            showHandPath = SwingOverlayKind.HAND_PATH in coach.session.visibleOverlays,
            showSwingPlane = SwingOverlayKind.SWING_PLANE in coach.session.visibleOverlays && coach.resolvedSwingPlane != null,
            comparisonLabel = coach.comparisonPath?.label,
            onClearComparison = { coach.clearComparison() },
        )
    }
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
            for (kind in pair) {
                val planeUnavailable = kind == SwingOverlayKind.SWING_PLANE && coach.resolvedSwingPlane == null
                val selected = kind in coach.session.visibleOverlays && !planeUnavailable
                YbChip(
                    text = kind.title,
                    selected = selected,
                    onClick = { if (!planeUnavailable) coach.toggle(kind) },
                    modifier = Modifier.weight(1f),
                )
            }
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
    }
    val report = coach.report ?: return
    YbCard {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.Bottom) {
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
    SwingHistorySection(coach)
}

@Composable
private fun SwingHistorySection(coach: SwingCoachModel) {
    YbCard {
        Heading("Swing history")
        if (coach.history.isEmpty()) {
            Quiet("No saved swings yet. Import a swing video to compare hand paths across sessions.")
        } else {
            val fmt = remember { DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT) }
            coach.history.forEachIndexed { index, row ->
                if (index > 0) Rule()
                val isCurrent = coach.currentEntry?.id == row.id
                val isComparing = coach.comparedEntry?.id == row.id
                Row(
                    Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Column(
                        Modifier
                            .weight(1f)
                            .defaultMinSize(minHeight = 48.dp)
                            .clickable { coach.openEntry(row.id) }
                            .padding(vertical = 4.dp),
                        verticalArrangement = Arrangement.Center,
                    ) {
                        Text(
                            fmt.format(Date(row.savedAtEpochMs)),
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = if (isCurrent) FontWeight.SemiBold else FontWeight.Normal,
                            color = YardageColors.Ink,
                        )
                        Quiet("${row.cameraView?.title ?: "Swing"} · Score ${row.score}")
                    }
                    if (!isCurrent) {
                        YbChip(
                    text = if (isComparing) "Comparing" else "Compare",
                            selected = isComparing,
                            onClick = { coach.compareEntry(row.id) },
                        )
                    }
                }
            }
        }
        Quiet("Saved on this phone only. Pose points and readings are kept here, never the video.")
    }
}

@Composable
private fun SwingVideoOverlayDialog(
    uri: Uri,
    coach: SwingCoachModel,
    onClose: () -> Unit,
    onUnavailable: () -> Unit,
) {
    var currentTimeSec by remember { mutableDoubleStateOf(0.0) }
    var durationSec by remember { mutableDoubleStateOf(coach.capture.frames.lastOrNull()?.timestamp ?: 1.0) }
    var isPlaying by remember { mutableStateOf(true) }
    var videoViewRef by remember { mutableStateOf<VideoView?>(null) }

    LaunchedEffect(isPlaying, videoViewRef) {
        while (true) {
            val vv = videoViewRef
            if (vv != null) {
                if (vv.duration > 0) durationSec = vv.duration / 1000.0
                currentTimeSec = (vv.currentPosition / 1000.0).coerceAtLeast(0.0)
                if (isPlaying && !vv.isPlaying && durationSec > 0 && currentTimeSec >= durationSec - 0.08) {
                    isPlaying = false
                }
            }
            delay(16L)
        }
    }

    DisposableEffect(Unit) {
        onDispose { videoViewRef?.stopPlayback() }
    }

    Dialog(
        onDismissRequest = onClose,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Column(
            Modifier
                .fillMaxSize()
                .background(YardageColors.Sheet)
                .padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Heading("Swing playback")
                YbOutlineButton("Done", onClick = onClose)
            }

            Box(
                Modifier
                    .fillMaxWidth()
                    .weight(1f),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    Modifier
                        .aspectRatio(coach.capture.aspectRatio.toFloat().coerceIn(0.3f, 3f))
                        .clip(RoundedCornerShape(8.dp))
                        .border(1.dp, YardageColors.Rule, RoundedCornerShape(8.dp)),
                ) {
                    AndroidView(
                        modifier = Modifier.fillMaxSize(),
                        factory = { ctx ->
                            VideoView(ctx).apply {
                                setVideoURI(uri)
                                setOnPreparedListener { mp ->
                                    if (mp.duration > 0) durationSec = mp.duration / 1000.0
                                    start()
                                    isPlaying = true
                                }
                                setOnCompletionListener { isPlaying = false }
                                setOnErrorListener { _, _, _ ->
                                    onUnavailable()
                                    true
                                }
                                videoViewRef = this
                            }
                        },
                    )
                    val report = coach.report
                    if (report != null) {
                        val liveFrame = SwingOverlayMath.poseFrame(coach.capture, currentTimeSec)
                        val livePath = SwingOverlayMath.handPathUpTo(
                            report.overlay.handPath,
                            report.keyframes,
                            coach.capture.frames,
                            currentTimeSec,
                        )
                        val activePhase = SwingKeyframePhase.entries.lastOrNull { p ->
                            val idx = report.keyframes.index(p)
                            idx in coach.capture.frames.indices && currentTimeSec >= coach.capture.frames[idx].timestamp
                        } ?: SwingKeyframePhase.ADDRESS

                        SwingOverlayCanvas(
                            frame = liveFrame,
                            still = null,
                            aspectRatio = coach.capture.aspectRatio,
                            overlay = report.overlay,
                            phase = activePhase,
                            visible = coach.session.visibleOverlays,
                            hipShiftLabel = report.metric(SwingMetricKind.HIP_SHIFT_TOWARD_BALL)?.formattedValue,
                            keyframes = report.keyframes,
                            splitHandPathOverride = livePath,
                            swingPlaneOverride = coach.resolvedSwingPlane,
                            comparison = coach.comparisonPath,
                            isOverVideo = true,
                        )
                    }
                }
            }

            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                YbButton(if (isPlaying) "Pause" else "Play", onClick = {
                    val vv = videoViewRef ?: return@YbButton
                    if (isPlaying) {
                        vv.pause()
                        isPlaying = false
                    } else {
                        if (durationSec > 0 && currentTimeSec >= durationSec - 0.08) vv.seekTo(0)
                        vv.start()
                        isPlaying = true
                    }
                })
                Slider(
                    value = currentTimeSec.toFloat().coerceIn(0f, durationSec.toFloat().coerceAtLeast(0.01f)),
                    onValueChange = { pos ->
                        currentTimeSec = pos.toDouble()
                        videoViewRef?.seekTo((pos * 1000).toInt())
                    },
                    valueRange = 0f..durationSec.toFloat().coerceAtLeast(0.01f),
                    colors = SliderDefaults.colors(thumbColor = YardageColors.Booked, activeTrackColor = YardageColors.Booked),
                    modifier = Modifier.weight(1f),
                )
            }

            val report = coach.report
            if (report != null) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    for (phase in SwingKeyframePhase.entries) {
                        YbChip(
                    text = phase.title,
                            selected = false,
                            onClick = {
                                val idx = report.keyframes.index(phase)
                                val sec = coach.capture.frames.getOrNull(idx)?.timestamp ?: 0.0
                                videoViewRef?.pause()
                                isPlaying = false
                                currentTimeSec = sec
                                videoViewRef?.seekTo((sec * 1000).toInt())
                            },
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }

            SwingOverlayLegend(
                showHandPath = SwingOverlayKind.HAND_PATH in coach.session.visibleOverlays,
                showSwingPlane = SwingOverlayKind.SWING_PLANE in coach.session.visibleOverlays && coach.resolvedSwingPlane != null,
                comparisonLabel = coach.comparisonPath?.label,
            )
        }
    }
}
