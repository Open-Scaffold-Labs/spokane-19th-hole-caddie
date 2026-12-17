package com.openscaffoldlabs.spokanegolf.core.survey

import com.openscaffoldlabs.spokanegolf.core.survey.SurveyLabelLayout.Box
import com.openscaffoldlabs.spokanegolf.core.survey.SurveyLabelLayout.Request
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SurveyLabelLayoutTest {
    private fun assertNoOverlaps(placed: List<SurveyLabelLayout.Placement>) {
        for (i in placed.indices) for (j in i + 1 until placed.size) {
            assertFalse(placed[i].id + " overlaps " + placed[j].id, placed[i].box.intersects(placed[j].box))
        }
    }

    @Test fun aLoneLabelGoesJustAboveItsAnchorWithALeader() {
        val placed = SurveyLabelLayout.place(listOf(Request("green", 200f, 200f, 60f, 18f, 0)), 400f, 400f)
        val p = placed.single()
        assertTrue(p.leader)
        assertEquals(200f - 14f, p.box.bottom, 0.001f)
        assertEquals(170f, p.box.left, 0.001f)
    }

    @Test fun labelsOnTheSameSpotNeverOverlap() {
        val requests = (0 until 6).map { Request("bunker-$it", 200f, 200f, 70f, 18f, 4) }
        val placed = SurveyLabelLayout.place(requests, 400f, 400f)
        assertTrue("several fit around one anchor", placed.size >= 4)
        assertNoOverlaps(placed)
    }

    @Test fun aRingOfBunkersAroundTheGreenStaysReadable() {
        // Twelve labels round a small green: everything placed is clear of everything else and inside the view.
        val requests = (0 until 12).map { i ->
            val a = i * Math.PI * 2 / 12
            Request("bunker-$i", (180 + 30 * Math.cos(a)).toFloat(), (120 + 30 * Math.sin(a)).toFloat(), 64f, 16f, 4)
        } + Request("green", 180f, 110f, 48f, 16f, 0)
        val placed = SurveyLabelLayout.place(requests, 360f, 240f)
        assertNoOverlaps(placed)
        assertTrue(placed.all { it.box.inside(360f, 240f) })
        assertTrue("the most important label always wins its spot", placed.any { it.id == "green" })
    }

    @Test fun higherPriorityLabelsArePlacedFirst() {
        // Room for exactly one label: the lower priority number gets it, whatever the input order.
        val requests = listOf(Request("arc", 30f, 30f, 60f, 60f, 5), Request("green", 30f, 30f, 60f, 60f, 0))
        val placed = SurveyLabelLayout.place(requests, 60f, 60f)
        assertEquals(listOf("green"), placed.map { it.id })
    }

    @Test fun labelsStayInsideTheView() {
        val placed = SurveyLabelLayout.place(listOf(Request("tee", 2f, 398f, 40f, 16f, 1), Request("edge", 398f, 2f, 40f, 16f, 1)), 400f, 400f)
        assertEquals(2, placed.size)
        assertTrue(placed.all { it.box.inside(400f, 400f) })
    }

    @Test fun keepOutAreasAreNeverCovered() {
        // The bottom-left corner holds the map's own attribution.
        val logo = Box(0f, 360f, 120f, 400f)
        val placed = SurveyLabelLayout.place(listOf(Request("tee", 40f, 370f, 50f, 16f, 1)), 400f, 400f, keepOut = listOf(logo))
        assertFalse(placed.single().box.intersects(logo))
    }

    @Test fun aLabelWithNoRoomIsDroppedNotStacked() {
        val placed = SurveyLabelLayout.place(listOf(Request("a", 10f, 10f, 20f, 20f, 0), Request("b", 10f, 10f, 20f, 20f, 1)), 20f, 20f)
        assertEquals(listOf("a"), placed.map { it.id })
    }

    @Test fun anchorsOffTheMapAreSkipped() {
        val placed = SurveyLabelLayout.place(listOf(Request("nan", Float.NaN, 10f, 20f, 10f, 0)), 100f, 100f)
        assertTrue(placed.isEmpty())
    }

    @Test fun boxIntersectionHonoursTheGap() {
        val a = Box(0f, 0f, 10f, 10f)
        val b = Box(11f, 0f, 20f, 10f)
        assertFalse(a.intersects(b))
        assertTrue(a.intersects(b, gap = 2f))
    }
}
