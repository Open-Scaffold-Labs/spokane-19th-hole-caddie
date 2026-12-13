package com.openscaffoldlabs.spokanegolf.swing

import org.junit.Assert.assertEquals
import org.junit.Test

class LetterboxTest {
    private val eps = 1e-5f

    @Test fun aSquareFrameMapsStraightThrough() {
        val box = Letterbox(100, 100)
        assertEquals(0.25f, box.toFrameX(0.25f), eps)
        assertEquals(0.75f, box.toFrameY(0.75f), eps)
        assertEquals(listOf(0f, 0f, 192f, 192f), box.placement(192).toList())
    }

    @Test fun aPortraitFrameIsCenteredWithBarsLeftAndRight() {
        val box = Letterbox(90, 160)
        val place = box.placement(160)
        assertEquals(35f, place[0], eps)
        assertEquals(0f, place[1], eps)
        assertEquals(90f, place[2], eps)
        assertEquals(160f, place[3], eps)
        // The left edge of the picture is x = 35/160 across the square; the middle stays in the middle.
        assertEquals(0f, box.toFrameX(35f / 160f), eps)
        assertEquals(1f, box.toFrameX(125f / 160f), eps)
        assertEquals(0.5f, box.toFrameX(0.5f), eps)
        assertEquals(0.4f, box.toFrameY(0.4f), eps)
    }

    @Test fun aLandscapeFrameIsCenteredWithBarsTopAndBottom() {
        val box = Letterbox(160, 90)
        val place = box.placement(160)
        assertEquals(0f, place[0], eps)
        assertEquals(35f, place[1], eps)
        assertEquals(0f, box.toFrameY(35f / 160f), eps)
        assertEquals(1f, box.toFrameY(125f / 160f), eps)
        assertEquals(0.5f, box.toFrameY(0.5f), eps)
    }

    @Test(expected = IllegalArgumentException::class) fun anEmptyFrameIsRejected() {
        Letterbox(0, 10)
    }
}
