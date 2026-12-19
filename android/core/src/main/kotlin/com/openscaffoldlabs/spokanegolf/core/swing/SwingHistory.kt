package com.openscaffoldlabs.spokanegolf.core.swing

import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.util.UUID

/** One saved swing on this phone: pose points, analysis report, and optional media reference (never video bytes). */
data class SwingHistoryEntry(
    val id: String = UUID.randomUUID().toString(),
    val savedAtEpochMs: Long,
    val report: SwingAnalysisReport,
    val capture: SwingCapture,
    val videoUri: String? = null,
    val manualView: SwingCameraView? = null,
) {
    val score: Int get() = report.swingScore
    val summary: SwingHistorySummary
        get() = SwingHistorySummary(
            id = id,
            savedAtEpochMs = savedAtEpochMs,
            score = score,
            cameraView = report.cameraView,
            hasVideoLink = !videoUri.isNullOrBlank(),
        )
}

@Serializable
data class SwingHistorySummary(
    val id: String,
    val savedAtEpochMs: Long,
    val score: Int,
    val cameraView: SwingCameraView?,
    val hasVideoLink: Boolean,
)

@Serializable
private data class SavedPoseFrameDto(
    val timestamp: Double,
    val joints: Map<SwingJoint, NormalizedPoint>,
)

@Serializable
private data class SavedCaptureDto(
    val frames: List<SavedPoseFrameDto>,
    val aspectRatio: Double,
    val isSampleData: Boolean,
    val studioScene: StudioScene? = null,
)

@Serializable
private data class SavedHistoryEntryDto(
    val id: String,
    val savedAtEpochMs: Long,
    val report: SwingAnalysisReport,
    val capture: SavedCaptureDto,
    val videoUri: String? = null,
    val manualView: SwingCameraView? = null,
) {
    fun toEntry(): SwingHistoryEntry = SwingHistoryEntry(
        id = id,
        savedAtEpochMs = savedAtEpochMs,
        report = report,
        capture = SwingCapture(
            frames = capture.frames.map { SwingPoseFrame(it.timestamp, it.joints) },
            aspectRatio = capture.aspectRatio,
            isSampleData = capture.isSampleData,
            studioScene = capture.studioScene,
        ),
        videoUri = videoUri,
        manualView = manualView,
    )

    companion object {
        fun from(entry: SwingHistoryEntry): SavedHistoryEntryDto = SavedHistoryEntryDto(
            id = entry.id,
            savedAtEpochMs = entry.savedAtEpochMs,
            report = entry.report,
            capture = SavedCaptureDto(
                frames = entry.capture.frames.map { SavedPoseFrameDto(it.timestamp, it.joints) },
                aspectRatio = entry.capture.aspectRatio,
                isSampleData = entry.capture.isSampleData,
                studioScene = entry.capture.studioScene,
            ),
            videoUri = entry.videoUri,
            manualView = entry.manualView,
        )
    }
}

/** On-device JSON store for saved swings. Keeps at most [maxEntries] newest swings, poses and readings only. */
class SwingHistoryStore(
    private val directory: File,
    val maxEntries: Int = 20,
) {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    fun list(): List<SwingHistorySummary> {
        val files = directory.listFiles { f -> f.isFile && f.name.endsWith(".json") } ?: return emptyList()
        return files.mapNotNull { file ->
            runCatching { json.decodeFromString<SavedHistoryEntryDto>(file.readText()).toEntry().summary }.getOrNull()
        }.sortedWith(compareByDescending<SwingHistorySummary> { it.savedAtEpochMs }.thenBy { it.id })
    }

    fun load(id: String): SwingHistoryEntry? {
        val file = fileFor(id)
        if (!file.exists()) return null
        return runCatching { json.decodeFromString<SavedHistoryEntryDto>(file.readText()).toEntry() }.getOrNull()
    }

    fun save(entry: SwingHistoryEntry) {
        if (!directory.exists()) directory.mkdirs()
        val target = fileFor(entry.id)
        val tmp = File(directory, "${entry.id}.tmp")
        tmp.writeText(json.encodeToString(SavedHistoryEntryDto.from(entry)))
        if (!tmp.renameTo(target)) {
            target.writeText(tmp.readText())
            tmp.delete()
        }
        val all = list()
        if (all.size > maxEntries) {
            for (old in all.drop(maxEntries)) delete(old.id)
        }
    }

    fun delete(id: String) {
        fileFor(id).delete()
    }

    fun deleteAll() {
        directory.listFiles { f -> f.isFile && f.name.endsWith(".json") }?.forEach { it.delete() }
    }

    private fun fileFor(id: String): File = File(directory, "$id.json")
}
