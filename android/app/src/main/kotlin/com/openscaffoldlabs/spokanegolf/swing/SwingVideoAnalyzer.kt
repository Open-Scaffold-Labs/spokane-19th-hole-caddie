package com.openscaffoldlabs.spokanegolf.swing

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Matrix
import android.media.MediaMetadataRetriever
import android.net.Uri
import com.openscaffoldlabs.spokanegolf.core.swing.StudioScene
import kotlin.math.roundToInt
import com.openscaffoldlabs.spokanegolf.core.swing.MoveNetLandmarkMapping
import com.openscaffoldlabs.spokanegolf.core.swing.SwingAnalysis
import com.openscaffoldlabs.spokanegolf.core.swing.SwingAnalysisError
import com.openscaffoldlabs.spokanegolf.core.swing.SwingAnalysisReport
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCapture
import com.openscaffoldlabs.spokanegolf.core.swing.SwingKeyframePhase
import com.openscaffoldlabs.spokanegolf.core.swing.SwingPoseFrame
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.io.IOException

/** A finished analysis of one clip. The clip itself is never kept: only these in-memory results. */
class SwingAnalysisResult(
    val capture: SwingCapture,
    val report: SwingAnalysisReport,
    /** One picture per keyframe, drawn under the marks. Held in memory only, never written anywhere. */
    val stills: Map<SwingKeyframePhase, Bitmap>,
)

/** How a clip failed, in words a golfer can act on. */
class SwingClipException(override val message: String) : Exception(message)

/**
 * Reads a swing clip frame by frame on this phone and finds the body points with the bundled pose model. Frame pulling
 * uses MediaMetadataRetriever; nothing is uploaded and no copy of the clip is made.
 */
class SwingVideoAnalyzer(private val context: Context) {
    /** Picks the frame times: 30 a second for short clips, spread evenly up to [MAX_FRAMES] for long ones. */
    object Sampling {
        const val MAX_FRAMES = 120
        const val PREFERRED_FPS = 30.0

        fun frameCount(durationSeconds: Double): Int =
            minOf(MAX_FRAMES, maxOf(1, (durationSeconds * PREFERRED_FPS).toInt()))

        fun timesSeconds(durationSeconds: Double): List<Double> {
            val count = frameCount(durationSeconds)
            val step = durationSeconds / count
            return List(count) { it * step }
        }
    }

    suspend fun analyze(uri: Uri, selection: ClosedFloatingPointRange<Double>? = null): SwingAnalysisResult {
        val retriever = MediaMetadataRetriever()
        try {
            try {
                retriever.setDataSource(context, uri)
            } catch (_: IOException) {
                throw SwingClipException(UNREADABLE)
            } catch (_: RuntimeException) {
                throw SwingClipException(UNREADABLE)
            }
            val durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
            if (durationMs == null || durationMs <= 0) throw SwingClipException(NOT_A_VIDEO)
            val rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            val declaredW = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()
            val declaredH = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()
            val durationSeconds = durationMs / 1000.0
            val start = selection?.start ?: 0.0
            val end = minOf(durationSeconds, selection?.endInclusive ?: durationSeconds)
            if (end <= start || start < 0.0) throw SwingClipException(NOT_A_VIDEO)
            suspend fun read(from: Double, until: Double, pose: MoveNetPose): SwingCapture {
                val times = Sampling.timesSeconds(until - from)
                val frames = ArrayList<SwingPoseFrame>(times.size)
                val votes = mutableListOf<Double>()
                var aspect = 1.0
                for ((index, offset) in times.withIndex()) {
                    currentCoroutineContext().ensureActive()
                    val t = from + offset
                    val raw = retriever.getFrameAtTime((t * 1_000_000).toLong(), MediaMetadataRetriever.OPTION_CLOSEST) ?: continue
                    val upright = uprightFrame(raw, rotation, declaredW, declaredH, MODEL_SIDE_PX)
                    try {
                        aspect = upright.width.toDouble() / upright.height
                        if (index % maxOf(1, times.size / 6) == 0) sceneVote(upright)?.let { votes.add(it) }
                        pose.estimate(upright)?.let { MoveNetLandmarkMapping.fromXyConfidence(t, it) }?.let { frames += it }
                    } finally {
                        upright.recycle()
                    }
                }
                return SwingCapture(frames, aspect, false, StudioScene.from(votes))
            }
            // Re-sample a long clip around the selected motion. Keep times in source playback seconds.
            val (capture, report) = MoveNetPose.load(context).use { pose ->
                val coarse = read(start, end, pose)
                val first = try { SwingAnalysis.analyze(coarse) } catch (e: SwingAnalysisError) {
                    throw SwingClipException(e.message ?: UNREADABLE)
                }
                if (end - start <= 4.0) return@use coarse to first
                val k = first.keyframes
                val lo = maxOf(start, coarse.frames[k.address].timestamp - 0.5)
                val hi = minOf(end, coarse.frames[k.finish].timestamp + 0.5)
                val dense = read(lo, hi, pose)
                try { dense to SwingAnalysis.analyze(dense) } catch (_: SwingAnalysisError) { coarse to first }
            }
            val stills = HashMap<SwingKeyframePhase, Bitmap>()
            for (phase in SwingKeyframePhase.entries) {
                currentCoroutineContext().ensureActive()
                val time = capture.frames.getOrNull(report.keyframes.index(phase))?.timestamp ?: continue
                val raw = retriever.getFrameAtTime((time * 1_000_000).toLong(), MediaMetadataRetriever.OPTION_CLOSEST) ?: continue
                stills[phase] = uprightFrame(raw, rotation, declaredW, declaredH, STILL_SIDE_PX)
            }
            return SwingAnalysisResult(capture, report, stills)
        } finally {
            runCatching { retriever.release() }
        }
    }

    private fun sceneVote(bitmap: Bitmap): Double? {
        val scale = 160.0 / maxOf(bitmap.width, bitmap.height)
        val w = maxOf(1, (bitmap.width * scale).roundToInt())
        val h = maxOf(1, (bitmap.height * scale).roundToInt())
        val image = Bitmap.createScaledBitmap(bitmap, w, h, true)
        val pixels = IntArray(w*h)
        image.getPixels(pixels, 0, w, 0, 0, w, h)
        if (image !== bitmap) image.recycle()
        for (i in pixels.indices) {
            val p = pixels[i]
            pixels[i] = (77 * (p shr 16 and 255) + 150 * (p shr 8 and 255) + 29 * (p and 255)) shr 8
        }
        return StudioScene.vote(pixels, w, h)
    }

    companion object {
        const val UNREADABLE = "This clip could not be read. Try another video."
        const val NOT_A_VIDEO = "That item is not a video. Pick a swing clip."
        private const val MODEL_SIDE_PX = 480
        private const val STILL_SIDE_PX = 720

        /**
         * Scales a frame so its long side is at most [maxSide], and turns it upright if the phone handed it over sideways
         * (a portrait clip stored as a landscape picture with a rotation tag).
         */
        internal fun uprightFrame(source: Bitmap, rotation: Int, declaredW: Int?, declaredH: Int?, maxSide: Int): Bitmap {
            val quarterTurn = rotation == 90 || rotation == 270
            val expectedPortrait = if (declaredW != null && declaredH != null) (if (quarterTurn) declaredW > declaredH else declaredH > declaredW) else null
            val isPortrait = source.height > source.width
            val needsTurn = quarterTurn && expectedPortrait != null && expectedPortrait != isPortrait
            val scale = minOf(1f, maxSide.toFloat() / maxOf(source.width, source.height))
            if (!needsTurn && scale >= 1f) return source
            val matrix = Matrix().apply {
                if (needsTurn) postRotate(rotation.toFloat())
                if (scale < 1f) postScale(scale, scale)
            }
            val out = Bitmap.createBitmap(source, 0, 0, source.width, source.height, matrix, true)
            if (out !== source) source.recycle()
            return out
        }
    }
}
