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
}
