package com.openscaffoldlabs.spokanegolf.swing

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CameraBindingTest {
    private val unbound = mutableListOf<String>()
    private fun binding() = CameraBinding<String> { unbound += it }

    @Test fun aProviderThatArrivesInTimeIsBoundAndLaterUnboundOnRelease() {
        val b = binding()
        assertTrue(b.onProviderReady("provider"))
        assertTrue("nothing is unbound while the panel is still open", unbound.isEmpty())
        b.release()
        assertEquals(listOf("provider"), unbound)
    }

    @Test fun aProviderThatArrivesAfterTheScreenClosedIsNeverBoundAndIsUnboundAtOnce() {
        val b = binding()
        b.release()
        assertFalse("must not bind", b.onProviderReady("late"))
        assertEquals(listOf("late"), unbound)
        assertTrue(b.isReleased)
    }

    @Test fun releasingBeforeAnyProviderUnbindsNothing() {
        val b = binding()
        b.release()
        assertTrue(unbound.isEmpty())
    }

    @Test fun releasingTwiceUnbindsOnlyOnce() {
        val b = binding()
        b.onProviderReady("provider")
        b.release()
        b.release()
        assertEquals(listOf("provider"), unbound)
    }

    @Test fun competitionModeClosingTheScreenBeforeThePreviewResolvesLeavesNoCameraBound() {
        // The order of events in the bug: the panel opens, Competition Mode turns on (the panel is disposed), then the
        // camera provider resolves.
        val b = binding()
        b.release()
        val shouldBind = b.onProviderReady("provider")
        assertFalse(shouldBind)
        assertEquals(listOf("provider"), unbound)
    }
}
