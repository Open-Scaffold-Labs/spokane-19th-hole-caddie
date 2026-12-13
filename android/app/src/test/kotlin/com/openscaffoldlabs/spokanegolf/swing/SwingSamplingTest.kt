package com.openscaffoldlabs.spokanegolf.swing

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SwingSamplingTest {
    @Test fun aShortClipIsReadThirtyTimesASecond() {
        assertEquals(60, SwingVideoAnalyzer.Sampling.frameCount(2.0))
        assertEquals(120, SwingVideoAnalyzer.Sampling.frameCount(4.0))
    }

    @Test fun aLongClipIsCappedAtOneHundredTwentyFramesSpreadEvenly() {
        assertEquals(120, SwingVideoAnalyzer.Sampling.frameCount(30.0))
        val times = SwingVideoAnalyzer.Sampling.timesSeconds(12.0)
        assertEquals(120, times.size)
        assertEquals(0.0, times.first(), 1e-9)
        assertTrue(times.last() < 12.0)
        assertEquals(0.1, times[1] - times[0], 1e-9)
    }

    @Test fun aTinyClipStillGetsOneFrame() {
        assertEquals(1, SwingVideoAnalyzer.Sampling.frameCount(0.01))
        assertEquals(listOf(0.0), SwingVideoAnalyzer.Sampling.timesSeconds(0.01))
    }
}
