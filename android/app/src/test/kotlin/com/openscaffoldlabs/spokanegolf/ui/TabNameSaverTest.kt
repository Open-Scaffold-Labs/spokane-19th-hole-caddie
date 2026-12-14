package com.openscaffoldlabs.spokanegolf.ui

import org.junit.Assert.assertEquals
import org.junit.Test

/** A saved tab value from this build or an older one never crashes and always maps to a real tab. */
class TabNameSaverTest {
    private fun restore(saved: Any): String = TabNameSaver.restore(saved)!!

    @Test fun namesRoundTrip() {
        for (t in Tab.entries) assertEquals(t.name, restore(t.name))
    }

    @Test fun anOldSavedTabNumberMapsToTheOldTabList() {
        assertEquals("Home", restore(0))
        assertEquals("Play", restore(1))
        assertEquals("NineteenthHole", restore(2))
        assertEquals("MyBag", restore(3))
        assertEquals("Profile", restore(4))
    }

    @Test fun unknownOrBrokenValuesOpenHome() {
        assertEquals("Home", restore(9))
        assertEquals("Home", restore(-1))
        assertEquals("Home", restore("Nope"))
        assertEquals("Home", restore(2.5f))
    }
}
