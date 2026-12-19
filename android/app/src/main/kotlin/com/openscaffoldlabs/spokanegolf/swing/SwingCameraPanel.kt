package com.openscaffoldlabs.spokanegolf.swing

import android.content.Context
import android.net.Uri
import androidx.camera.core.CameraSelector
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.video.FileOutputOptions
import androidx.camera.video.Quality
import androidx.camera.video.QualitySelector
import androidx.camera.video.Recorder
import androidx.camera.video.Recording
import androidx.camera.video.VideoCapture
import androidx.camera.video.VideoRecordEvent
import androidx.camera.view.PreviewView
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.background
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.Color
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.compose.material3.Text
import com.openscaffoldlabs.spokanegolf.ui.components.YbButton
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton
import kotlinx.coroutines.delay
import java.io.File

/**
 * Records one swing clip with the back camera into the app's cache folder, with no audio track (the microphone is never
 * opened here). The working file is kept for replay until the review is closed.
 */
@Composable
fun SwingCameraPanel(onRecorded: (Uri, File) -> Unit, onClose: () -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    var videoCapture by remember { mutableStateOf<VideoCapture<Recorder>?>(null) }
    var recording by remember { mutableStateOf<Recording?>(null) }
    var message by remember { mutableStateOf<String?>(null) }
    var countdown by remember { mutableStateOf(0) }
    var closing by remember { mutableStateOf(false) }
    val previewView = remember { PreviewView(context).apply { scaleType = PreviewView.ScaleType.FIT_CENTER } }

    DisposableEffect(lifecycleOwner) {
        val future = ProcessCameraProvider.getInstance(context)
        val main = ContextCompat.getMainExecutor(context)
        val binding = CameraBinding<ProcessCameraProvider> { it.unbindAll() }
        future.addListener({
            try {
                val p = future.get()
                // The panel may be gone by now (Swing Coach closed, or Competition Mode turned on): do not bind then.
                if (!binding.onProviderReady(p)) return@addListener
                val preview = Preview.Builder().build().also { it.surfaceProvider = previewView.surfaceProvider }
                val recorder = Recorder.Builder()
                    .setQualitySelector(QualitySelector.from(Quality.HD, androidx.camera.video.FallbackStrategy.lowerQualityOrHigherThan(Quality.SD)))
                    .build()
                val capture = VideoCapture.withOutput(recorder)
                p.unbindAll()
                p.bindToLifecycle(lifecycleOwner, CameraSelector.DEFAULT_BACK_CAMERA, preview, capture)
                videoCapture = capture
            } catch (_: Exception) {
                if (!binding.isReleased) message = "The camera could not be started. Import a video instead."
            }
        }, main)
        onDispose {
            // Leaving the screen (for example Competition Mode turning on) discards the clip instead of analyzing it.
            closing = true
            recording?.stop()
            recording = null
            videoCapture = null
            binding.release()
        }
    }

    // A clip never runs past the limit, so a forgotten recording cannot fill the phone.
    LaunchedEffect(recording) {
        if (recording != null) {
            delay(MAX_CLIP_MS)
            recording?.stop()
        }
    }

    LaunchedEffect(countdown) {
        if (countdown == 0) return@LaunchedEffect
        delay(1000)
        if (countdown > 1) {
            countdown--
        } else {
            countdown = 0
            val capture = videoCapture ?: return@LaunchedEffect
            if (closing) return@LaunchedEffect
            val file = File(context.cacheDir, "swing-${System.currentTimeMillis()}.mp4")
            try {
                recording = capture.output
                    .prepareRecording(context, FileOutputOptions.Builder(file).build())
                    .start(ContextCompat.getMainExecutor(context)) { event ->
                        if (event is VideoRecordEvent.Finalize) {
                            recording = null
                            if (closing) {
                                file.delete()
                            } else if (event.hasError()) {
                                file.delete()
                                message = "The recording did not save. Try again."
                            } else {
                                onRecorded(Uri.fromFile(file), file)
                            }
                        }
                    }
            } catch (_: Exception) {
                file.delete()
                message = "Couldn’t start recording. Check camera access and storage."
            }
        }
    }

    Box(modifier.background(Color.Black)) {
        AndroidView({ previewView }, Modifier.fillMaxSize())
        if (countdown>0) Text(countdown.toString(),color=Color.White,
            style=androidx.compose.material3.MaterialTheme.typography.displayLarge,
            modifier=Modifier.align(Alignment.Center))
        Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(Color.Black.copy(alpha=.78f)).padding(16.dp),
            verticalArrangement=Arrangement.spacedBy(10.dp)) {
            Text(message ?: "Keep the whole club in frame  ·  15 s  ·  Silent",color=Color.White)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (recording == null) {
                YbButton(if (countdown > 0) "Cancel · $countdown" else "Record in 3 s", enabled = videoCapture != null,
                    onClick = { countdown = if (countdown > 0) 0 else 3 })
            } else {
                YbButton("Stop and analyze", onClick = { recording?.stop() })
            }
            androidx.compose.material3.TextButton(onClick = { closing = true; recording?.stop(); onClose() }) {
                Text("Cancel",color=Color.White)
            }
            }
        }
    }
}

private const val MAX_CLIP_MS = 15_000L

/** Removes leftover recordings, for example after the app was killed mid-analysis. */
fun clearSwingClips(context: Context) {
    context.cacheDir.listFiles { f -> f.name.startsWith("swing-") && f.name.endsWith(".mp4") }?.forEach { it.delete() }
}
