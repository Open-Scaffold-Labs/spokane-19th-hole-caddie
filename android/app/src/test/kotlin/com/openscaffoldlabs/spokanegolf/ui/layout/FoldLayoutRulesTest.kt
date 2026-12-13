package com.openscaffoldlabs.spokanegolf.ui.layout

import com.openscaffoldlabs.spokanegolf.ui.layout.FoldLayoutRules.Layout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FoldLayoutRulesTest {
    @Test fun singlePaneJustBelowTheBreakpoint() {
        assertTrue(FoldLayoutRules.layout(759f) is Layout.SinglePane)
        assertTrue(FoldLayoutRules.layout(411f) is Layout.SinglePane)
        assertTrue(FoldLayoutRules.layout(0f) is Layout.SinglePane)
    }

    @Test fun twoPanesAtTheBreakpoint() {
        val l = FoldLayoutRules.layout(760f) as Layout.TwoPane
        assertEquals(360f, l.gutterStartDp, 0.001f)
        assertEquals(400f, l.gutterEndDp, 0.001f)
        assertFalse(l.alignedToHinge)
    }

    @Test fun gutterIsFortyDpCenteredAtWideWidths() {
        for (w in listOf(840f, 1024f, 1280f)) {
            val l = FoldLayoutRules.layout(w) as Layout.TwoPane
            assertEquals(40f, l.gutterWidthDp, 0.001f)
            assertEquals(w / 2f - 20f, l.gutterStartDp, 0.001f)
            assertEquals(w / 2f + 20f, l.gutterEndDp, 0.001f)
            assertEquals(w, l.leftWidthDp + l.gutterWidthDp + l.rightWidthDp, 0.001f)
            assertEquals(l.leftWidthDp, l.rightWidthDp, 0.001f)
        }
    }

    @Test fun thinFoldIsWidenedToTheStandardGutterAroundItsCenter() {
        val l = FoldLayoutRules.layout(900f, Hinge(440f, 450f)) as Layout.TwoPane
        assertTrue(l.alignedToHinge)
        assertEquals(445f - 20f, l.gutterStartDp, 0.001f)
        assertEquals(445f + 20f, l.gutterEndDp, 0.001f)
    }

    @Test fun wideFoldIsCoveredEntirely() {
        val l = FoldLayoutRules.layout(900f, Hinge(420f, 500f)) as Layout.TwoPane
        assertEquals(420f, l.gutterStartDp, 0.001f)
        assertEquals(500f, l.gutterEndDp, 0.001f)
        assertEquals(80f, l.gutterWidthDp, 0.001f)
        assertEquals(400f, l.rightWidthDp, 0.001f)
    }

    @Test fun offCenterFoldMovesTheGutter() {
        val l = FoldLayoutRules.layout(1000f, Hinge(590f, 610f)) as Layout.TwoPane
        assertEquals(580f, l.gutterStartDp, 0.001f)
        assertEquals(620f, l.gutterEndDp, 0.001f)
        assertEquals(380f, l.rightWidthDp, 0.001f)
    }

    @Test fun foldInANarrowWindowStaysSinglePane() {
        assertTrue(FoldLayoutRules.layout(700f, Hinge(340f, 360f)) is Layout.SinglePane)
    }

    @Test fun nonsenseHingeFallsBackToTheCenteredGutter() {
        for (h in listOf(Hinge(-5f, 10f), Hinge(500f, 400f), Hinge(100f, 2000f))) {
            val l = FoldLayoutRules.layout(800f, h) as Layout.TwoPane
            assertFalse(l.alignedToHinge)
            assertEquals(380f, l.gutterStartDp, 0.001f)
        }
    }

    @Test fun controlsNeverFitInTheGutter() {
        val l = FoldLayoutRules.layout(840f)
        assertTrue(FoldLayoutRules.intrudesOnGutter(l, 395f, 445f))
        assertTrue(FoldLayoutRules.intrudesOnGutter(l, 400f, 401f))
        assertFalse(FoldLayoutRules.intrudesOnGutter(l, 0f, 400f))
        assertFalse(FoldLayoutRules.intrudesOnGutter(l, 440f, 840f))
        assertFalse(FoldLayoutRules.intrudesOnGutter(FoldLayoutRules.layout(411f), 100f, 300f))
    }

    @Test fun constantsMatchTheStandard() {
        assertEquals(760f, FoldLayoutRules.TWO_PANE_MIN_WIDTH_DP, 0f)
        assertEquals(40f, FoldLayoutRules.GUTTER_DP, 0f)
        assertEquals(48f, FoldLayoutRules.MIN_TOUCH_TARGET_DP, 0f)
    }

    @Test fun tabBarGroupsLandOutsideTheGutter() {
        val l = FoldLayoutRules.layout(840f, Hinge(410f, 430f)) as Layout.TwoPane
        // First three tabs fill [0, gutterStart], last two fill [gutterEnd, width].
        assertFalse(FoldLayoutRules.intrudesOnGutter(l, 0f, l.leftWidthDp))
        assertFalse(FoldLayoutRules.intrudesOnGutter(l, l.gutterEndDp, l.widthDp))
    }
}
