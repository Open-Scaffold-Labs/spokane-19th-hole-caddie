package com.openscaffoldlabs.spokanegolf.ui.survey

import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import androidx.test.core.app.ApplicationProvider
import com.openscaffoldlabs.spokanegolf.BuildConfig
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The no-key fallback: with no usable map key the hole card draws the paper sketch, and the map is never started. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class SatelliteMapPolicyTest {
    // A made-up key of the right shape; not a real key.
    private val keyShaped = "AIza" + "TestKeyForUnitTestsOnly_0123"

    @Test fun blankMissingAndPlaceholderKeysAreNotUsable() {
        for (key in listOf(null, "", "   ", "YOUR_KEY_HERE", "changeme", "short", "AIza key with spaces 0123456789")) {
            assertFalse("key=" + key, SatelliteMapPolicy.isUsableKey(key))
        }
    }

    @Test fun aKeyShapedValueIsUsable() {
        assertTrue(SatelliteMapPolicy.isUsableKey(keyShaped))
        assertTrue("surrounding whitespace is trimmed", SatelliteMapPolicy.isUsableKey("  " + keyShaped + " "))
    }

    @Test fun noKeyMeansSketchAndNeverAsksTheMapServices() {
        var asked = false
        val mode = SatelliteMapPolicy.mode("") { asked = true; true }
        assertEquals(SatelliteMapPolicy.Mode.SKETCH, mode)
        assertFalse("a keyless build never touches the map services", asked)
    }

    @Test fun aKeyWithoutMapServicesFallsBackToTheSketch() {
        assertEquals(SatelliteMapPolicy.Mode.SKETCH, SatelliteMapPolicy.mode(keyShaped) { false })
    }

    @Test fun aKeyWithMapServicesShowsTheSatelliteMap() {
        assertEquals(SatelliteMapPolicy.Mode.SATELLITE, SatelliteMapPolicy.mode(keyShaped) { true })
    }

    @Test fun sketchNoteSaysWhyTheSatelliteViewIsOff() {
        assertTrue(SatelliteMapPolicy.sketchNote("").contains("needs a map key"))
        assertTrue(SatelliteMapPolicy.sketchNote(keyShaped).contains("map services"))
    }

    @Test fun thisTestBuildCarriesNoMapKeySoItFallsBackToTheSketch() {
        // The repository and CI have no android/local.properties key, so the built key is empty and safe.
        assertEquals("", BuildConfig.MAPS_API_KEY)
        assertEquals(SatelliteMapPolicy.Mode.SKETCH, SatelliteMapPolicy.mode(BuildConfig.MAPS_API_KEY) { true })
    }

    @Test fun theMergedManifestHasAnEmptyMapKeyByDefault() {
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val info: ApplicationInfo = context.packageManager.getApplicationInfo(context.packageName, PackageManager.GET_META_DATA)
        val key = info.metaData?.getString("com.google.android.geo.API_KEY")
        // The entry must exist (the map SDK reads it) and must be empty unless a developer set a local key.
        assertTrue("manifest key entry present", info.metaData?.containsKey("com.google.android.geo.API_KEY") == true)
        assertTrue("manifest key empty, got: " + key, key.isNullOrEmpty() || key == BuildConfig.MAPS_API_KEY)
        assertEquals("", key ?: "")
    }

    @Test fun theMapsLibraryAddsNoLocationPermission() {
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val info = context.packageManager.getPackageInfo(context.packageName, PackageManager.GET_PERMISSIONS)
        val location = info.requestedPermissions.orEmpty().filter { it.contains("LOCATION") }.toSet()
        // Only the two permissions the Play tab already declared for its own GPS distances; nothing new.
        assertEquals(setOf("android.permission.ACCESS_FINE_LOCATION", "android.permission.ACCESS_COARSE_LOCATION"), location)
        assertFalse(info.requestedPermissions.orEmpty().any { it.contains("BACKGROUND_LOCATION") })
    }
}
