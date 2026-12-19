package com.openscaffoldlabs.spokanegolf.core.swing

import org.junit.Assert.*
import org.junit.Test

class SwingFilmTest {
    private val example get() = SwingFilm.illustration(java.io.File(
        System.getProperty("repo.root"), "android/app/src/main/assets/swing_motion.txt").readText())
    @Test fun illustrationIsCompleteAndStepsUseRecordedSamples() {
        val film=example
        assertEquals(156,film.times.size)
        assertNotNull(film.subject)
        assertEquals(1.4,film.step(83.0/60,true,film.window(2.6,false)),0.001)
        assertEquals(0.0,film.step(0.0,false,film.window(2.6,false)),0.0)
        assertEquals(2,film.phase(1.4))
        assertNotNull(film.pose(1.4)?.hands)
        assertNull(film.pose(9.0))
    }
    @Test fun rangeAndReferenceFollowMotionInsteadOfAbsoluteClipLength() {
        val f=example
        val late=SwingFilm(f.capture,listOf(7.0,8.0,8.25,9.0))
        val slice=late.window(45.0,false)
        assertEquals(6.76,slice.start,1e-5)
        assertEquals(9.38,slice.endInclusive,1e-5)
        assertEquals(45.0,late.window(45.0,true).endInclusive,1e-5)
        assertEquals(8.25,requireNotNull(f.referenceTime(1.4,late)),1e-5)
    }
    @Test fun noTrackAndLongGapsNeverInventPoses() {
        val none=SwingFilm.tracked(SwingCapture(emptyList(),1.0,false),null)
        assertTrue(none.marks.isEmpty())
        assertNull(none.pose(1.0))
        assertNull(none.referenceTime(1.0,example))
        val frames=example.capture.frames
        val gap=SwingFilm.tracked(SwingCapture(listOf(frames.first(),frames.last()),0.5625,true),null)
        assertNull(gap.pose(1.0))
    }
}
