package com.openscaffoldlabs.spokanegolf.location

import com.openscaffoldlabs.spokanegolf.core.LatLon
import com.openscaffoldlabs.spokanegolf.location.LocationPolicy.Reading
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class LocationPolicyTest {
    private val point = LatLon(47.68, -117.46)

    @Test fun noFixIsNone() = assertEquals(Reading.None, LocationPolicy.evaluate(null, 1_000))

    @Test fun freshAccurateFixIsGood() {
        val r = LocationPolicy.evaluate(Fix(point, 6f, 10_000), 12_000) as Reading.Good
        assertEquals(point, r.point)
    }

    @Test fun staleOrInaccurateFixesAreWeak() {
        assertEquals(Reading.Weak, LocationPolicy.evaluate(Fix(point, 6f, 0), 20_000))
        assertEquals(Reading.Weak, LocationPolicy.evaluate(Fix(point, 45f, 10_000), 11_000))
        assertEquals(Reading.Weak, LocationPolicy.evaluate(Fix(point, -1f, 10_000), 11_000))
        assertTrue(LocationPolicy.evaluate(Fix(point, 30f, 10_000), 11_000) is Reading.Good)
    }
}
