package com.openscaffoldlabs.spokanegolf.swing

import android.content.Context
import com.openscaffoldlabs.spokanegolf.core.swing.SwingStudy
import com.openscaffoldlabs.spokanegolf.core.swing.StudioPanel
import android.graphics.Bitmap
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.openscaffoldlabs.spokanegolf.core.swing.SampleSwingSequence
import com.openscaffoldlabs.spokanegolf.core.swing.SwingAnalysis
import com.openscaffoldlabs.spokanegolf.core.swing.SwingAnalysisReport
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCameraView
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCapture
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCoachAnswer
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCoachPrompt
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCoachSessionState
import com.openscaffoldlabs.spokanegolf.core.swing.SwingComparisonPath
import com.openscaffoldlabs.spokanegolf.core.swing.SwingHistoryEntry
import com.openscaffoldlabs.spokanegolf.core.swing.SwingHistoryStore
import com.openscaffoldlabs.spokanegolf.core.swing.SwingHistorySummary
import com.openscaffoldlabs.spokanegolf.core.swing.SwingKeyframePhase
import com.openscaffoldlabs.spokanegolf.core.swing.SwingOverlayKind
import com.openscaffoldlabs.spokanegolf.core.swing.SwingOverlayMath
import com.openscaffoldlabs.spokanegolf.core.swing.SwingPlaneLine
import com.openscaffoldlabs.spokanegolf.core.swing.SwingPoseFrame
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.text.DateFormat
import java.util.Date

/**
 * Swing Coach screen state. Held by the view model, so it survives tab changes, rotation, fold and unfold. Saved
 * swings keep only pose points, readings, and a media reference — never the video itself.
 */
class SwingCoachModel(
    private var historyStore: SwingHistoryStore? = null,
) {
    var filmPosition: Double? = null
    var reviewing by mutableStateOf(false)
    var panel by mutableStateOf(StudioPanel.COACH)
    var leftHanded by mutableStateOf(false)
    var showOriginal by mutableStateOf(false)
    var practiceCount by mutableStateOf(0)
    var reviewOnly by mutableStateOf(false)
        private set
    private var recording: File? = null
    val isRecordingClip get() = recording != null
    var canTrim by mutableStateOf(false)
        private set
    val study: SwingStudy? get() = if (reviewOnly) null else report?.let { SwingStudy(capture, it, cameraViewChoice, leftHanded) }
    val referenceStudy: SwingStudy? get() = comparedEntry?.let { SwingStudy(it.capture, it.report, it.manualView, leftHanded) }
    val permittedPath: SwingComparisonPath? get() {
        val ref = referenceStudy ?: return null
        return study?.register(comparisonPath ?: return null, ref)
    }
    val rotation: Float get() = if (showOriginal) 0f else -(study?.roll ?: 0.0).toFloat()
    val visibleMarks: Set<SwingOverlayKind> get() {
        if (showOriginal && stills.isNotEmpty()) return emptySet()
        val allowed = mutableSetOf(SwingOverlayKind.SKELETON, SwingOverlayKind.HAND_PATH, SwingOverlayKind.ADDRESS_LINE)
        val info = study
        if (info?.canCompare == true && info.view == SwingCameraView.DOWN_THE_LINE) allowed.add(SwingOverlayKind.SWING_PLANE)
        return session.visibleOverlays.intersect(allowed)
    }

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

    var history: List<SwingHistorySummary> by mutableStateOf(emptyList())
        private set
    var currentEntry: SwingHistoryEntry? by mutableStateOf(null)
        private set
    var comparedEntry: SwingHistoryEntry? by mutableStateOf(null)
        private set
    var videoUri: String? by mutableStateOf(null)
        private set
    var cameraViewChoice: SwingCameraView? by mutableStateOf(null)
        private set

    private var job: Job? = null
    private var generation = 0

    val isSample: Boolean get() = capture.isSampleData

    val resolvedSwingPlane: SwingPlaneLine?
        get() {
            val r = report ?: return null
            return r.overlay.swingPlane ?: SwingOverlayMath.swingPlane(r.cameraView, frameFor(SwingKeyframePhase.ADDRESS))
        }

    val comparableHistory: List<SwingHistorySummary>
        get() = history.filter { it.id != currentEntry?.id }

    val comparisonPath: SwingComparisonPath?
        get() {
            val r = report ?: return null
            val ref = comparedEntry ?: return null
            val currentSplit = SwingOverlayMath.splitHandPath(r.overlay.handPath, r.keyframes)
            val refSplit = SwingOverlayMath.splitHandPath(ref.report.overlay.handPath, ref.report.keyframes)
            val formatted = DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT).format(Date(ref.savedAtEpochMs))
            return SwingOverlayMath.alignedComparison(currentSplit, refSplit, "$formatted")
        }

    /** Seconds into the sample clip for the screenshot-only playback overlay preview; null otherwise. */
    var playbackPreviewTime: Double? by mutableStateOf(null)
        private set
    private var screenshotStore: SwingHistoryStore? = null

    /**
     * Screenshot hook (debug builds only, via the launch intent extra "swing_screenshot" = "compare" or "playback").
     * "compare" seeds two built-in sample swings into a separate folder and opens the later one compared with the
     * earlier one; "playback" draws the playback overlay part-way through the downswing on the sample swing.
     */
    fun applyScreenshotHook(context: Context, mode: String?) {
        if (mode == null) return
        reviewing = true
        attachStore(context)
        if (mode == "compare") {
            val store = SwingHistoryStore(File(context.applicationContext.filesDir, "swing_history_screenshots"))
            store.deleteAll()
            val earlierCap = SampleSwingSequence.capture(SampleSwingSequence.Style.CLEAN)
            val laterCap = SampleSwingSequence.capture(SampleSwingSequence.Style.EARLY_EXTENSION)
            val earlierRep = runCatching { SwingAnalysis.analyze(earlierCap) }.getOrNull() ?: return
            val laterRep = runCatching { SwingAnalysis.analyze(laterCap) }.getOrNull() ?: return
            val now = System.currentTimeMillis()
            val earlier = SwingHistoryEntry(savedAtEpochMs = now - 7L * 86_400_000L, report = earlierRep, capture = earlierCap)
            val later = SwingHistoryEntry(savedAtEpochMs = now, report = laterRep, capture = laterCap)
            store.save(earlier)
            store.save(later)
            screenshotStore = store
            history = store.list()
            apply(laterCap, laterRep, emptyMap(), uri = null)
            currentEntry = later
            comparedEntry = store.load(earlier.id)
        }
        if (mode == "playback") {
            val r = report ?: return
            val kf = r.keyframes
            val top = capture.frames.getOrNull(kf.top)?.timestamp ?: return
            val impact = capture.frames.getOrNull(kf.impact)?.timestamp ?: return
            playbackPreviewTime = top + (impact - top) * 0.55
        }
    }

    fun attachStore(context: Context) {
        if (historyStore == null) {
            historyStore = SwingHistoryStore(File(context.applicationContext.filesDir, "swing_history"))
        }
        refreshHistory()
    }

    fun refreshHistory() {
        if (screenshotStore != null) return
        history = historyStore?.list().orEmpty()
    }

    fun frameFor(phase: SwingKeyframePhase): SwingPoseFrame? {
        val r = report ?: return null
        return capture.frames.getOrNull(r.keyframes.index(phase))
    }

    fun select(phase: SwingKeyframePhase) { session = session.select(phase) }

    fun toggle(kind: SwingOverlayKind) { session = session.toggle(kind) }

    fun setCameraView(view: SwingCameraView?) {
        if (view == cameraViewChoice || isAnalyzing) return
        val newReport = runCatching { SwingAnalysis.analyze(capture, view) }.getOrNull() ?: return
        cameraViewChoice = view
        report = newReport
        clearComparison()
        session = SwingCoachSessionState(selectedPhase = session.selectedPhase)
        answer = null
        currentEntry?.let { existing ->
            val updated = existing.copy(report = newReport, manualView = view)
            currentEntry = updated
            historyStore?.let { store ->
                runCatching { store.save(updated) }
                refreshHistory()
            }
        }
    }

    fun ask(prompt: SwingCoachPrompt) {
        val r = report ?: return
        val result = session.ask(prompt, r)
        session = result.state
        answer = result.answer
    }

    fun openEntry(id: String) {
        cancelImport()
        val entry = historyStore?.load(id)
        if (entry == null) {
            errorMessage = "That saved swing could not be opened."
            history = history.filterNot { it.id == id }
            return
        }
        releaseClip()
        apply(entry.capture, entry.report, emptyMap(), uri = entry.videoUri)
        cameraViewChoice = entry.manualView
        reviewing = true
        currentEntry = entry
    }

    fun compareEntry(id: String) {
        if (comparedEntry?.id == id) {
            comparedEntry = null
            return
        }
        if (id == currentEntry?.id) {
            comparedEntry = null
            return
        }
        val entry = (screenshotStore ?: historyStore)?.load(id)
        comparedEntry = entry
        if (entry != null && SwingOverlayKind.HAND_PATH !in session.visibleOverlays) {
            session = session.toggle(SwingOverlayKind.HAND_PATH)
        }
    }

    fun clearComparison() {
        comparedEntry = null
    }

    fun deleteEntry(id: String) {
        historyStore?.delete(id)
        history = history.filterNot { it.id == id }
        if (comparedEntry?.id == id) comparedEntry = null
        if (currentEntry?.id == id) showSample()
    }

    /** Remove the temporary recording, leaving user-selected originals alone. */
    private fun releaseClip() {
        recording?.delete()
        recording = null
        videoUri = null
        canTrim = false
        reviewOnly = false
    }

    fun demo() {
        showSample()
        reviewing = true
    }

    fun showSample() {
        cancelImport()
        releaseClip()
        playbackPreviewTime = null
        reviewing = false
        apply(SampleSwingSequence.preview, runCatching { SwingAnalysis.analyze(SampleSwingSequence.preview) }.getOrNull(), emptyMap(), uri = null)
    }

    /** Starts analyzing a picked or recorded clip. Any import already running is cancelled first. */
    fun startImport(
        scope: CoroutineScope, context: Context, uri: Uri, temporary: File? = null,
        selection: ClosedFloatingPointRange<Double>? = null, onFinished: () -> Unit = {},
    ) {
        attachStore(context)
        cancelImport()
        if (selection == null) {
            releaseClip()
            recording = temporary
        }
        canTrim = true
        videoUri = uri.toString()
        generation += 1
        val mine = generation
        isAnalyzing = true
        errorMessage = null
        val appContext = context.applicationContext
        job = scope.launch {
            try {
                val result = withContext(Dispatchers.Default) { SwingVideoAnalyzer(appContext).analyze(uri, selection) }
                if (mine == generation) {
                    apply(result.capture, result.report, result.stills, uri = uri.toString())
                    reviewing = true
                    val entry = SwingHistoryEntry(
                        savedAtEpochMs = System.currentTimeMillis(),
                        report = result.report,
                        capture = result.capture,
                        videoUri = if (recording == null) uri.toString() else null,
                    )
                    currentEntry = entry
                    historyStore?.let { store ->
                        val saved = withContext(Dispatchers.IO) { runCatching { store.save(entry) }.isSuccess }
                        if (mine == generation) {
                            if (!saved) errorMessage = "The readings could not be saved. You can still review this swing."
                            refreshHistory()
                        }
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: SwingClipException) {
                if (mine == generation) fallback(e.message)
            } catch (_: Exception) {
                if (mine == generation) fallback("This clip could not be analyzed.")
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

    private fun fallback(message: String?) {
        filmPosition = null
        errorMessage = message ?: "The clip could not be analyzed."
        reviewOnly = true
        reviewing = true
        report = null
        currentEntry = null
        comparedEntry = null
        stills = emptyMap()
    }

    fun cancelImport() {
        if (isAnalyzing) {
            releaseClip()
            reviewing = false
        }
        job?.cancel()
        job = null
        generation += 1
        isAnalyzing = false
    }

    private fun apply(newCapture: SwingCapture, newReport: SwingAnalysisReport?, newStills: Map<SwingKeyframePhase, Bitmap>, uri: String?) {
        reviewOnly = false
        showOriginal = false
        practiceCount = 0
        panel = StudioPanel.COACH
        filmPosition = null
        capture = newCapture
        report = newReport
        stills = newStills
        cameraViewChoice = null
        session = SwingCoachSessionState()
        answer = null
        errorMessage = null
        currentEntry = null
        comparedEntry = null
        videoUri = uri
    }
}
