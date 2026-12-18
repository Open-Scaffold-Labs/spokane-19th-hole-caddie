package com.openscaffoldlabs.spokanegolf.swing

import com.openscaffoldlabs.spokanegolf.core.swing.SwingCoachPrompt
import com.openscaffoldlabs.spokanegolf.core.swing.SwingKeyframePhase
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SwingCoachModelTest {
    @Test fun startsOnTheSampleSwingWithAReportAndFourKeyframes() {
        val model = SwingCoachModel()
        assertTrue(model.isSample)
        assertNotNull(model.report)
        for (phase in SwingKeyframePhase.entries) assertNotNull(phase.title, model.frameFor(phase))
        assertTrue(model.stills.isEmpty())
    }

    @Test fun askingAQuestionJumpsToItsKeyframeAndTogglingAgainClearsIt() {
        val model = SwingCoachModel()
        model.ask(SwingCoachPrompt.BIGGEST_FAULT)
        assertNotNull(model.answer)
        assertEquals(SwingCoachPrompt.BIGGEST_FAULT, model.session.activePrompt)
        model.ask(SwingCoachPrompt.BIGGEST_FAULT)
        assertNull(model.answer)
        assertNull(model.session.activePrompt)
    }

    @Test fun showSampleDropsAnswersAndCancelsAnyImport() {
        val model = SwingCoachModel()
        model.select(SwingKeyframePhase.IMPACT)
        model.ask(SwingCoachPrompt.OVERVIEW)
        model.showSample()
        assertNull(model.answer)
        assertEquals(SwingKeyframePhase.ADDRESS, model.session.selectedPhase)
        assertFalse(model.isAnalyzing)
        assertNull(model.errorMessage)
    }

    @Test fun compareEntryAlignsEarlierSwingAndRespectsCameraViewForSwingPlane() {
        val dir = java.io.File.createTempFile("swing-hist-", "").apply { delete(); mkdirs() }
        try {
            val store = com.openscaffoldlabs.spokanegolf.core.swing.SwingHistoryStore(dir)
            val earlierCap = com.openscaffoldlabs.spokanegolf.core.swing.SampleSwingSequence.capture(
                com.openscaffoldlabs.spokanegolf.core.swing.SampleSwingSequence.Style.EARLY_EXTENSION,
            )
            val earlierRep = com.openscaffoldlabs.spokanegolf.core.swing.SwingAnalysis.analyze(
                earlierCap,
                com.openscaffoldlabs.spokanegolf.core.swing.SwingCameraView.DOWN_THE_LINE,
            )
            val earlier = com.openscaffoldlabs.spokanegolf.core.swing.SwingHistoryEntry(
                savedAtEpochMs = 1_700_000_000_000L,
                report = earlierRep,
                capture = earlierCap,
            )
            store.save(earlier)

            val model = SwingCoachModel(store)
            model.refreshHistory()
            assertNotNull(model.resolvedSwingPlane)
            model.setCameraView(com.openscaffoldlabs.spokanegolf.core.swing.SwingCameraView.FACE_ON)
            assertNull(model.resolvedSwingPlane)
            model.setCameraView(com.openscaffoldlabs.spokanegolf.core.swing.SwingCameraView.DOWN_THE_LINE)
            assertNotNull(model.resolvedSwingPlane)

            model.compareEntry(earlier.id)
            assertEquals(earlier.id, model.comparedEntry?.id)
            assertNotNull(model.comparisonPath)
            model.compareEntry(earlier.id)
            assertNull(model.comparedEntry)
        } finally {
            dir.deleteRecursively()
        }
    }
}
