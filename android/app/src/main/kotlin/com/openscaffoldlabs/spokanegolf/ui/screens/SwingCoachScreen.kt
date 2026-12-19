package com.openscaffoldlabs.spokanegolf.ui.screens

import android.Manifest
import android.content.Intent
import android.media.MediaPlayer
import android.net.Uri
import android.graphics.SurfaceTexture
import android.view.Surface
import android.view.TextureView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.openscaffoldlabs.spokanegolf.core.swing.*
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.swing.SwingCameraPanel
import com.openscaffoldlabs.spokanegolf.swing.SwingCoachModel
import com.openscaffoldlabs.spokanegolf.swing.SwingOverlayCanvas
import com.openscaffoldlabs.spokanegolf.swing.SwingOverlayLegend
import com.openscaffoldlabs.spokanegolf.ui.components.*
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import com.openscaffoldlabs.spokanegolf.ui.layout.FoldLayoutRules
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.*

private fun Double.fmt(pattern: String = "%.2f") = String.format(Locale.getDefault(), pattern, this)
private fun SwingKeyframePhase.label() = if (this == SwingKeyframePhase.IMPACT) "Return" else title

@Composable
fun SwingCoachScreen(viewModel: AppViewModel) {
    val coach = viewModel.swingCoach
    val context = LocalContext.current
    val scope = viewModel.scope
    var cameraOpen by rememberSaveable { mutableStateOf(false) }
    var videoOpen by rememberSaveable { mutableStateOf(false) }
    var videoError by rememberSaveable { mutableStateOf<String?>(null) }
    val camera = rememberPermission(Manifest.permission.CAMERA)

    LaunchedEffect(Unit) { coach.attachStore(context) }
    fun open(uri: Uri?) {
        if (uri == null || viewModel.state.value.settings.competitionMode) return
        videoError = null
        runCatching { context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
        coach.startImport(scope, context, uri)
    }
    val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { open(it) }
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { open(it) }
    BackHandler(enabled = cameraOpen || coach.isAnalyzing || coach.reviewing) {
        when {
            cameraOpen -> cameraOpen = false
            coach.isAnalyzing -> coach.cancelImport()
            else -> coach.showSample()
        }
    }
    val current = coach.videoUri
    if (videoOpen && current != null) {
        SwingVideoOverlayDialog(Uri.parse(current), coach,
            onClose = { videoOpen = false },
            onUnavailable = { videoOpen = false; videoError = "This video is unavailable. Choose a local copy." },
            onTrim = { start, end ->
                videoOpen = false
                coach.startImport(scope, context, Uri.parse(current), selection = start..end)
            })
    }
    fun record() {
        cameraOpen = true
        videoError = null
        if (!camera.granted && !camera.denied) camera.request()
    }

    val info = coach.study
    val reviewTitle = remember { BringIntoViewRequester() }
    val uiScope = rememberCoroutineScope()
    key(coach.reviewing, coach.currentEntry?.id, cameraOpen, coach.isAnalyzing) {
        TwoPane(
            left = {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("Swing Analysis", style = MaterialTheme.typography.headlineMedium, modifier = Modifier.weight(1f).bringIntoViewRequester(reviewTitle))
                    if (coach.reviewing && !coach.isAnalyzing && !cameraOpen) {
                        YbOutlineButton("New", { coach.showSample(); videoError = null }, Modifier.testTag("studio.new"))
                    }
                }
                when {
                    cameraOpen && camera.granted -> SwingCameraPanel(
                        onRecorded = { uri, file ->
                            if (viewModel.state.value.settings.competitionMode) {
                                file.delete()
                            } else {
                                cameraOpen = false
                                coach.startImport(scope, context, uri, temporary = file)
                            }
                        },
                        onClose = { cameraOpen = false },
                    )
                    cameraOpen -> {
                        Body("Allow camera access to record silently. Importing a video works without it.")
                        if (camera.denied) YbButton("Open settings", camera::openAppSettings)
                        else YbButton("Allow camera", camera::request)
                        YbOutlineButton("Cancel", { cameraOpen = false })
                    }
                    coach.isAnalyzing -> YbCard {
                        CircularProgressIndicator(color = YardageColors.Arrived)
                        Heading("Tracking your swing")
                        Quiet("Checking the camera angle and finding key moments.")
                        YbOutlineButton("Cancel", coach::cancelImport)
                    }
                    coach.reviewing && coach.reviewOnly -> {
                        Heading("Video review")
                        Body("Play the clip and mark the start and end of a single swing to try again.")
                        YbButton("Replay & trim", { videoOpen = true }, Modifier.fillMaxWidth())
                    }
                    coach.reviewing && info != null -> StudioReview(coach, info) {
                        videoError = null
                        videoOpen = true
                    }
                    else -> {
                        RecordPanel { record() }
                        YbButton("Import video", {
                            photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.VideoOnly))
                        }, Modifier.fillMaxWidth().heightIn(min = 60.dp).testTag("studio.import"))
                        YbOutlineButton("Browse files", { files.launch(arrayOf("video/*")) },
                            Modifier.fillMaxWidth().testTag("studio.files"))
                        TextButton(onClick = { coach.demo(); videoError = null }, modifier = Modifier.fillMaxWidth().testTag("studio.demo")) {
                            Text("Explore a sample swing")
                        }
                    }
                }
                (videoError ?: coach.errorMessage)?.let { Body(it, color = YardageColors.Now) }
                Body("On this phone only · No video uploads", color = YardageColors.Arrived)
            },
            right = {
                when {
                    cameraOpen -> {
                        Heading("Set up your shot")
                        Quiet("Frame your feet and club. Leave space above your hands and keep the phone still.")
                    }
                    coach.isAnalyzing -> Quiet("You can cancel without changing your saved swings.")
                    coach.reviewing && info != null -> {
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            for (panel in StudioPanel.entries) {
                                YbChip(panel.title, coach.panel == panel, { coach.panel = panel }, Modifier.weight(1f))
                            }
                        }
                        when (coach.panel) {
                            StudioPanel.COACH -> Lesson(coach, info, record = { record() }) {
                                uiScope.launch { reviewTitle.bringIntoView() }
                            }
                            StudioPanel.DETAILS -> Readings(coach, info)
                            StudioPanel.COMPARE -> {
                                Reference(coach)
                                Library(coach)
                            }
                        }
                    }
                    !coach.reviewOnly -> {
                        Heading("Your swings")
                        if (coach.history.isEmpty()) {
                            YbCard {
                                Label("Your first recording")
                                Body("Set the phone near hand height, facing you or looking down the target line. Keep your feet and club in view. A slight angle is fine.")
                                Quiet("Already have a video? Import it as it is. You can isolate one swing after it opens.")
                            }
                        } else Library(coach)
                        Quiet("History keeps the readings and pose points. Temporary recordings are removed when you start a new review.")
                    }
                }
            },
        )
    }
}

@Composable
private fun RecordPanel(record: () -> Unit) {
    val clip = remember { SampleSwingSequence.preview }
    val report = remember { runCatching { SwingAnalysis.analyze(clip) }.getOrNull() }
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(YardageColors.Arrived)
            .clickable(onClick = record).testTag("studio.record").padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Canvas(Modifier.fillMaxWidth().height(105.dp)) {
            val lane = size.width / 4
            if (report != null) SwingKeyframePhase.entries.forEachIndexed { index, phase ->
                val frame = clip.frames[report.keyframes.index(phase)]
                fun point(p: NormalizedPoint) = Offset(lane * (index + 0.1f + p.x.toFloat() * 0.8f), p.y.toFloat() * size.height)
                for ((a,b) in SwingJoint.skeletonBones) {
                    val p = frame[a] ?: continue
                    val q = frame[b] ?: continue
                    drawLine(Color.White, point(p), point(q), 2.5.dp.toPx(), StrokeCap.Round)
                }
                frame.head?.let { drawCircle(Color.White, 5.dp.toPx(), point(it)) }
                frame.hands?.let { drawCircle(Color.Yellow, 4.dp.toPx(), point(it)) }
            }
        }
        Text("Record a swing   ↗", color = Color.White, style = MaterialTheme.typography.titleLarge)
        Text("3-second countdown · Silent capture", color = Color.White, style = MaterialTheme.typography.bodySmall)
    }
}

private fun Modifier.level(angle: Float, aspect: Double) = graphicsLayer {
    val a = abs(angle) * PI / 180
    val scale = 1.0 / max(1.0, cos(a) + max(aspect, 1 / aspect) * sin(a))
    rotationZ = angle
    scaleX = scale.toFloat()
    scaleY = scale.toFloat()
}

@Composable
private fun StudioReview(coach: SwingCoachModel, info: SwingStudy, replay: () -> Unit) {
    val phase = coach.session.selectedPhase
    if (coach.isSample && coach.currentEntry == null) Body("Sample swing · Practice preview", color = YardageColors.Booked)
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        Label(info.viewLabel)
        val roll = info.roll
        Quiet(if (roll != null && abs(roll) >= 0.5 && !coach.showOriginal) "Leveled ${abs(roll).roundToInt()}°" else "${info.frames} poses")
    }
    Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp))
        .background(if (coach.stills.isEmpty()) YardageColors.Sheet else YardageColors.Ink)) {
        SwingOverlayCanvas(
            frame = coach.frameFor(phase), still = coach.stills[phase], aspectRatio = coach.capture.aspectRatio,
            overlay = coach.report?.overlay, phase = phase, visible = coach.visibleMarks, hipShiftLabel = null,
            modifier = Modifier.heightIn(max = 350.dp).level(coach.rotation, coach.capture.aspectRatio),
            keyframes = coach.report?.keyframes, swingPlaneOverride = coach.resolvedSwingPlane, comparison = coach.permittedPath,
        )
    }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        for (moment in SwingKeyframePhase.entries) {
            val selected = moment == phase
            val color = if (selected) YardageColors.Sheet else YardageColors.Ink
            Column(Modifier.weight(1f).clip(RoundedCornerShape(9.dp))
                .background(if (selected) YardageColors.Booked else YardageColors.Sheet)
                .clickable { coach.select(moment) }.heightIn(min = 54.dp).testTag("studio.phase.${moment.name}"),
                verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                Text(moment.label(), fontWeight = FontWeight.Bold, color = color, style = MaterialTheme.typography.bodySmall)
                coach.frameFor(moment)?.let {
                    Text("${it.timestamp.fmt()} s", color = color, style = MaterialTheme.typography.bodySmall)
                }
            }
        }
    }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        if (coach.videoUri != null) YbOutlineButton(if (coach.canTrim) "Replay & trim" else "Play original", replay, Modifier.weight(1f))
        if (coach.stills.isNotEmpty() || info.roll != null) YbOutlineButton(if (coach.showOriginal) "Analysis" else "Original",
            { coach.showOriginal = !coach.showOriginal }, Modifier.weight(1f))
    }
    if (!coach.showOriginal) {
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val tools = listOf(SwingOverlayKind.SKELETON, SwingOverlayKind.HAND_PATH, SwingOverlayKind.ADDRESS_LINE, SwingOverlayKind.SWING_PLANE)
            for (kind in tools) {
                if (kind == SwingOverlayKind.SWING_PLANE &&
                    (!info.canCompare || info.view != SwingCameraView.DOWN_THE_LINE || coach.resolvedSwingPlane == null)) continue
                YbChip(kind.title, kind in coach.visibleMarks, { coach.toggle(kind) })
            }
        }
    }
    if (SwingOverlayKind.HAND_PATH in coach.visibleMarks) {
        SwingOverlayLegend(true, SwingOverlayKind.SWING_PLANE in coach.visibleMarks, coach.permittedPath?.label,
            onClearComparison = coach::clearComparison)
    }
}

@Composable
private fun Lesson(coach: SwingCoachModel, info: SwingStudy, record: () -> Unit, showEvidence: () -> Unit) {
    val focus = info.focus
    YbCard(Modifier.testTag("studio.focus")) {
        Text("FOCUS FOR THIS SWING", style = MaterialTheme.typography.labelLarge, color = YardageColors.Arrived)
        Heading(focus.title)
        Body(focus.evidence)
        val up = info.backswing
        val down = info.downswing
        val ratio = info.rhythm
        if (up != null && down != null && ratio != null) {
            Label("Your rhythm   ${ratio.fmt("%.1f")} to 1")
            Row(Modifier.fillMaxWidth().height(8.dp).clip(RoundedCornerShape(4.dp))) {
                Box(Modifier.weight(up.toFloat()).fillMaxHeight().background(YardageColors.Booked))
                Box(Modifier.weight(down.toFloat()).fillMaxHeight().background(YardageColors.Arrived))
            }
            Quiet("Back ${up.fmt()} s  ·  Return ${down.fmt()} s in this clip")
        }
        YbOutlineButton("See the top of the swing", {
            coach.showOriginal = false
            coach.select(SwingKeyframePhase.TOP)
            showEvidence()
        }, Modifier.testTag("studio.evidence"))
        Rule()
        Label("Try it on the range")
        Body(focus.drill)
        if (info.complete) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                repeat(3) { i ->
                    Box(Modifier.weight(1f).height(6.dp).background(if (i < coach.practiceCount) YardageColors.Arrived else YardageColors.Rule))
                }
            }
            YbOutlineButton(if (coach.practiceCount == 3) "Reset practice" else "Log rep  ${coach.practiceCount + 1} of 3",
                { coach.practiceCount = (coach.practiceCount + 1) % 4 }, Modifier.testTag("studio.rep"))
            if (coach.practiceCount == 3) YbButton("Record another swing", record)
        }
    }
}

@Composable
private fun Readings(coach: SwingCoachModel, info: SwingStudy) {
    YbCard {
        Heading("Camera and tracking")
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (option in listOf(null, SwingCameraView.DOWN_THE_LINE, SwingCameraView.FACE_ON)) {
                YbChip(option?.title ?: "Auto", coach.cameraViewChoice == option, { coach.setCameraView(option) }, Modifier.weight(1f))
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Body("Left-handed swing", Modifier.weight(1f))
            Switch(checked = coach.leftHanded, onCheckedChange = { coach.leftHanded = it })
        }
        if (!info.canCompare) Quiet("Tracking or camera angle limits this view. The app has hidden the swing plane and angle comparisons.")
        Quiet(if (info.roll == null) "No reliable vertical reference. Using the original image axes." else
            "Background lines set the level. The image and marks rotate together.")
        Rule()
        Heading("In this video")
        info.backswing?.let { Reading("Address to top", "${it.fmt()} s") }
        info.downswing?.let { Reading("Top to return", "${it.fmt()} s") }
        info.trunkDegrees?.let { Reading("Torso tilt at address", "${it.roundToInt()}°") }
        info.elbowDegrees?.let { Reading("Lead elbow at top", "${it.roundToInt()}°") }
        info.handRise?.let { Reading("Hand rise in torso lengths", it.fmt("%.1f")) }
        Text("Angles are projected in the video. Times follow playback speed. Return marks the hands near their low point. Ball contact is unverified.",
            style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
private fun Reading(label: String, value: String) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Body(label, Modifier.weight(1f))
        Label(value)
    }
}

@Composable
private fun Reference(coach: SwingCoachModel) {
    val ref = coach.comparedEntry
    if (ref == null) {
        Quiet("Choose an earlier swing. Both drawings will follow the same phase.")
        return
    }
    val phase = coach.session.selectedPhase
    Heading("Earlier swing")
    SwingOverlayCanvas(ref.capture.frames.getOrNull(ref.report.keyframes.index(phase)), null, ref.capture.aspectRatio,
        ref.report.overlay, phase, setOf(SwingOverlayKind.SKELETON, SwingOverlayKind.HAND_PATH), null,
        modifier = Modifier.heightIn(max = 270.dp), keyframes = ref.report.keyframes)
    val now = coach.study?.rhythm
    val then = coach.referenceStudy?.rhythm
    if (now != null && then != null) {
        Quiet("Back to return ratio   ${now.fmt("%.1f")} now  ·  ${then.fmt("%.1f")} earlier")
    }
    Quiet(if (coach.permittedPath == null) "These views may differ. Compare the same phase separately. No movement change can be confirmed."
    else "The earlier hand path is adjusted for framing and camera angle, then aligned at address. Use the overlay as a visual guide.")
    YbOutlineButton("Clear comparison", coach::clearComparison)
}

@Composable
private fun Library(coach: SwingCoachModel) {
    var deleting by remember { mutableStateOf<String?>(null) }
    val fmt = remember { DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT) }
    YbCard {
        if (coach.history.isEmpty()) Quiet("No saved swings yet. Import or record one to start your history.")
        coach.history.forEachIndexed { index, row ->
            if (index > 0) Rule()
            val date = fmt.format(Date(row.savedAtEpochMs))
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f).clickable { coach.openEntry(row.id) }.heightIn(min = 54.dp)) {
                    Label(date)
                    Quiet(if (row.id == coach.currentEntry?.id) "Current swing" else "Open review")
                }
                if (coach.reviewing && row.id != coach.currentEntry?.id) {
                    YbChip("Compare", row.id == coach.comparedEntry?.id, { coach.compareEntry(row.id) })
                }
            }
            if (deleting == row.id) {
                Body("Delete this swing from this phone?")
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    YbOutlineButton("Delete", { coach.deleteEntry(row.id); deleting = null }, danger = true)
                    YbOutlineButton("Cancel", { deleting = null })
                }
            } else {
                TextButton(onClick = { deleting = row.id }) { Text("Delete swing", color = YardageColors.Now) }
            }
        }
        Quiet("Saved on this phone only. The latest 20 swings are kept without video.")
    }
}

@Composable
private fun SwingVideoOverlayDialog(
    uri: Uri,
    coach: SwingCoachModel,
    onClose: () -> Unit,
    onUnavailable: () -> Unit,
    onTrim: (Double, Double) -> Unit,
) {
    var duration by remember { mutableDoubleStateOf(0.0) }
    var position by rememberSaveable { mutableDoubleStateOf(coach.frameFor(coach.session.selectedPhase)?.timestamp ?: 0.0) }
    var start by rememberSaveable { mutableDoubleStateOf(0.0) }
    var end by rememberSaveable { mutableStateOf<Double?>(null) }
    var rate by rememberSaveable { mutableStateOf(1f) }
    var prepared by remember { mutableStateOf(false) }
    var playing by remember { mutableStateOf(false) }
    var videoAspect by remember { mutableDoubleStateOf(coach.capture.aspectRatio) }
    val player = remember(uri) { MediaPlayer() }
    val context = LocalContext.current
    val report = coach.report
    fun seek(seconds: Double) {
        if (!prepared) return
        playing = false
        player.pause()
        position = seconds.coerceIn(0.0, duration)
        player.seekTo((position*1000).roundToLong(), MediaPlayer.SEEK_CLOSEST)
    }

    DisposableEffect(player) {
        var alive = true
        player.setOnPreparedListener {
            if (alive) {
                duration = it.duration / 1000.0
                if (report == null && it.videoHeight > 0) videoAspect = it.videoWidth.toDouble() / it.videoHeight
                it.setVolume(0f, 0f)
                prepared = true
                if (rate != 1f) runCatching { it.playbackParams = it.playbackParams.setSpeed(rate) }.onFailure { rate = 1f }
                it.seekTo((position * 1000).roundToLong(), MediaPlayer.SEEK_CLOSEST)
                it.start()
                playing = true
            }
        }
        player.setOnCompletionListener { playing = false; position = duration }
        player.setOnErrorListener { _, _, _ -> if (alive) onUnavailable(); true }
        onDispose {
            alive = false
            prepared = false
            player.setOnPreparedListener(null)
            player.setOnCompletionListener(null)
            player.setOnErrorListener(null)
            player.release()
        }
    }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) {
        if (prepared && playing) { player.pause(); playing = false }
    }
    LaunchedEffect(playing, prepared) {
        while (playing && prepared) {
            position = (player.currentPosition / 1000.0).coerceAtLeast(0.0)
            delay(32)
        }
    }
    val aspect = videoAspect.coerceIn(0.1, 10.0)
    val book = LocalFoldLayout.current as? FoldLayoutRules.Layout.TwoPane
    var opened by remember(player) { mutableStateOf(false) }
    val title: @Composable () -> Unit = {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text("Replay", style = MaterialTheme.typography.titleLarge, modifier = Modifier.weight(1f))
            YbOutlineButton("Done", onClose)
        }
    }
    val drawVideo: @Composable (Modifier) -> Unit = { bounds ->
        Box(bounds.background(YardageColors.Ink), contentAlignment = Alignment.Center) {
            Box(Modifier.aspectRatio(aspect.toFloat()).level(coach.rotation, aspect)) {
                AndroidView(
                    modifier = Modifier.fillMaxSize(),
                    factory = { ctx ->
                        TextureView(ctx).apply {
                            surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                                override fun onSurfaceTextureAvailable(texture: SurfaceTexture, width: Int, height: Int) {
                                    try {
                                        val target = Surface(texture)
                                        try { player.setSurface(target) } finally { target.release() }
                                        if (!opened) {
                                            opened = true
                                            player.setDataSource(context, uri)
                                            player.prepareAsync()
                                        }
                                    } catch (_: Exception) { onUnavailable() }
                                }
                                override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean {
                                    runCatching { player.setSurface(null) }
                                    return true
                                }
                                override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) = Unit
                                override fun onSurfaceTextureUpdated(texture: SurfaceTexture) = Unit
                            }
                        }
                    })
                val frames = coach.capture.frames
                if (report != null && frames.isNotEmpty() && position in frames.first().timestamp..frames.last().timestamp) {
                    val phase = SwingKeyframePhase.entries.lastOrNull { phase ->
                        val time = frames.getOrNull(report.keyframes.index(phase))?.timestamp
                        time != null && time <= position
                    } ?: SwingKeyframePhase.ADDRESS
                    SwingOverlayCanvas(
                        frame = SwingOverlayMath.poseFrame(coach.capture, position), still = null,
                        aspectRatio = aspect, overlay = report.overlay, phase = phase, visible = coach.visibleMarks,
                        hipShiftLabel = null, modifier = Modifier.fillMaxSize(), keyframes = report.keyframes,
                        splitHandPathOverride = SwingOverlayMath.handPathUpTo(report.overlay.handPath, report.keyframes, frames, position),
                        swingPlaneOverride = coach.resolvedSwingPlane, comparison = coach.permittedPath, isOverVideo = true,
                    )
                }
            }
        }
    }
    // Keep one TextureView and one MediaPlayer while moving the controls around a fold.
    val currentVideo by rememberUpdatedState(drawVideo)
    val movie = remember { movableContentOf<Modifier> { bounds -> currentVideo(bounds) } }
    val controls: @Composable () -> Unit = {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            YbButton(if (playing) "Pause" else "Play", {
                if (playing) player.pause() else {
                    if (position >= duration - 0.05) seek(0.0)
                    player.start()
                }
                playing = !playing
            }, enabled = prepared)
            Slider(value = position.coerceIn(0.0, maxOf(duration, 0.01)).toFloat(),
                onValueChange = { seek(it.toDouble()) }, valueRange = 0f..maxOf(duration, 0.01).toFloat(),
                enabled = prepared, modifier = Modifier.weight(1f))
            YbOutlineButton("${rate}×", {
                val next = if (rate <= 0.25f) 1f else rate / 2
                val paused = !playing
                runCatching { player.playbackParams = player.playbackParams.setSpeed(next) }.onSuccess { rate = next }
                if (paused) player.pause()
            }, enabled = prepared)
        }
        if (report != null) {
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                val prior = coach.capture.frames.lastOrNull { it.timestamp < position - 0.002 }
                val next = coach.capture.frames.firstOrNull { it.timestamp > position + 0.002 }
                TextButton({ prior?.let { seek(it.timestamp) } }, enabled = prepared && prior != null) { Text("‹ Pose") }
                TextButton({ next?.let { seek(it.timestamp) } }, enabled = prepared && next != null) { Text("Pose ›") }
                SwingKeyframePhase.entries.forEach { phase ->
                    YbChip(phase.label(), false, { coach.frameFor(phase)?.let { seek(it.timestamp) } })
                }
            }
        }
        if (coach.canTrim) {
            val limit = end ?: duration
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                TextButton({ start = position }, enabled = prepared) { Text("Set start") }
                Text("${start.fmt()} – ${limit.fmt()} s", style = MaterialTheme.typography.bodySmall)
                TextButton({ end = position }, enabled = prepared) { Text("Set end") }
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                TextButton({ start = 0.0; end = null }) { Text("Reset") }
                YbButton("Analyze selection", { onTrim(start, limit) }, enabled = prepared && limit - start >= 0.4)
            }
        }
    }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        BoxWithConstraints(Modifier.fillMaxSize().background(YardageColors.Sheet).systemBarsPadding()) {
            if (book != null || (maxWidth >= 540.dp && maxWidth > maxHeight)) {
                val gap = book?.gutterWidthDp?.dp ?: 8.dp
                val left = book?.leftWidthDp?.dp ?: (maxWidth * 0.49f)
                Row(Modifier.fillMaxSize()) {
                    movie(Modifier.width(left).fillMaxHeight().padding(8.dp))
                    Spacer(Modifier.width(gap))
                    Column(Modifier.weight(1f).fillMaxHeight().verticalScroll(rememberScrollState()).padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        title()
                        controls()
                    }
                }
            } else {
                Column(Modifier.fillMaxSize().padding(12.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    title()
                    movie(Modifier.weight(1f).fillMaxWidth())
                    controls()
                }
            }
        }
    }
}
