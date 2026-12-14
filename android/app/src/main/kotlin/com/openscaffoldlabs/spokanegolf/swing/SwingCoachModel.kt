package com.openscaffoldlabs.spokanegolf.swing

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.openscaffoldlabs.spokanegolf.core.swing.SampleSwingSequence
import com.openscaffoldlabs.spokanegolf.core.swing.SwingAnalysis
import com.openscaffoldlabs.spokanegolf.core.swing.SwingAnalysisReport
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCapture
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCoachAnswer
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCoachPrompt
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCoachSessionState
import com.openscaffoldlabs.spokanegolf.core.swing.SwingKeyframePhase
import com.openscaffoldlabs.spokanegolf.core.swing.SwingOverlayKind
import com.openscaffoldlabs.spokanegolf.core.swing.SwingPoseFrame
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Swing Coach screen state. Held by the view model, so it survives tab changes, rotation, fold and unfold. A clip's
 * poses and stills live in memory only; nothing about a golfer's video is saved or sent.
 */
class SwingCoachModel {
    var capture: SwingCapture by mutableStateOf(SampleSwingSequence.preview)
        private set
    var report: SwingAnalysisReport? by mutableStateOf(runCatching { SwingAnalysis.analyze(SampleSwingSequence.preview) }.getOrNull())
        private set
    var session: SwingCoachSessionState by mutableStateOf(SwingCoachSessionState())
        private set
    var answer: SwingCoachAnswer? by mutableStateOf(null)
        private set
    var stills: Map<SwingKeyframePhase, Bitmap> by mutableStateOf(emptyMap())
        private set
    var isAnalyzing: Boolean by mutableStateOf(false)
        private set
    var errorMessage: String? by mutableStateOf(null)
        private set

    private var job: Job? = null

    /** Bumped when an import starts or is cancelled, so a late result from an older import is dropped. */
    private var generation = 0

    val isSample: Boolean get() = capture.isSampleData

    fun frameFor(phase: SwingKeyframePhase): SwingPoseFrame? {
        val r = report ?: return null
        return capture.frames.getOrNull(r.keyframes.index(phase))
    }

    fun select(phase: SwingKeyframePhase) { session = session.select(phase) }

    fun toggle(kind: SwingOverlayKind) { session = session.toggle(kind) }

    fun ask(prompt: SwingCoachPrompt) {
        val r = report ?: return
        val result = session.ask(prompt, r)
        session = result.state
        answer = result.answer
    }

    /** Back to the sample swing. Also the way Competition Mode drops an imported clip from memory. */
    fun showSample() {
        cancelImport()
        apply(SampleSwingSequence.preview, runCatching { SwingAnalysis.analyze(SampleSwingSequence.preview) }.getOrNull(), emptyMap())
    }

    /** Starts analyzing a picked or recorded clip. Any import already running is cancelled first. */
    fun startImport(scope: CoroutineScope, context: Context, uri: Uri, onFinished: () -> Unit = {}) {
        cancelImport()
        generation += 1
        val mine = generation
        isAnalyzing = true
        errorMessage = null
        val appContext = context.applicationContext
        job = scope.launch {
            try {
                val result = withContext(Dispatchers.Default) { SwingVideoAnalyzer(appContext).analyze(uri) }
                if (mine == generation) apply(result.capture, result.report, result.stills)
            } catch (e: CancellationException) {
                throw e
            } catch (e: SwingClipException) {
                if (mine == generation) errorMessage = e.message
            } catch (e: Exception) {
                if (mine == generation) errorMessage = SwingVideoAnalyzer.UNREADABLE
            } finally {
                if (mine == generation) isAnalyzing = false
                onFinished()
            }
        }
    }

    /**
     * Test seam: marks an import as running, the way [startImport] does, without reading a video. Returns the import's
     * number, which [generation] must still match for a result to be applied.
     */
    internal fun beginImportForTest(scope: CoroutineScope): Int {
        cancelImport()
        generation += 1
        isAnalyzing = true
        job = scope.launch { kotlinx.coroutines.awaitCancellation() }
        return generation
    }

    /** Test seam: true while the import numbered [started] is still the current one, so its result would be applied. */
    internal fun importIsCurrentForTest(started: Int): Boolean = started == generation

    /** Stops any import in flight and makes sure its late result can never be applied. */
    fun cancelImport() {
        job?.cancel()
        job = null
        generation += 1
        isAnalyzing = false
    }

    private fun apply(newCapture: SwingCapture, newReport: SwingAnalysisReport?, newStills: Map<SwingKeyframePhase, Bitmap>) {
        capture = newCapture
        report = newReport
        stills = newStills
        session = SwingCoachSessionState()
        answer = null
        errorMessage = null
    }
}
