package com.openscaffoldlabs.spokanegolf.ui.survey

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.openscaffoldlabs.spokanegolf.BuildConfig

/**
 * Decides whether the hole card can show the satellite map or must draw the paper sketch. The satellite map needs a map
 * key in this build (android/local.properties, MAPS_API_KEY) and the phone's map services; without either the app
 * never starts the map, so it can never crash or show a blank grey box. The sketch draws the same survey shapes.
 */
object SatelliteMapPolicy {
    enum class Mode { SATELLITE, SKETCH }

    /** A plausible key: at least 20 characters of letters, digits, '-' or '_'. Placeholders and blanks are not keys. */
    fun isUsableKey(key: String?): Boolean {
        val k = key?.trim() ?: return false
        return k.length >= 20 && k.all { it.isLetterOrDigit() || it == '-' || it == '_' }
    }

    /** [mapServicesReady] is only asked when the key is usable, so a keyless build never touches the map services. */
    fun mode(key: String?, mapServicesReady: () -> Boolean): Mode =
        if (isUsableKey(key) && mapServicesReady()) Mode.SATELLITE else Mode.SKETCH

    /** The note under the sketch when the satellite map is off, so a tester can tell why. */
    fun sketchNote(key: String?): String =
        if (!isUsableKey(key)) "Satellite view needs a map key in this build, so this is the paper sketch of the surveyed hole."
        else "This phone's map services are not available, so this is the paper sketch of the surveyed hole."

    /** True when the phone's map services can draw a map. Any failure reads as not ready. */
    fun mapServicesReady(context: Context): Boolean = runCatching {
        GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context) == ConnectionResult.SUCCESS
    }.getOrDefault(false)
}

@Composable
fun rememberSatelliteMode(): SatelliteMapPolicy.Mode {
    val context = LocalContext.current
    return remember { SatelliteMapPolicy.mode(BuildConfig.MAPS_API_KEY) { SatelliteMapPolicy.mapServicesReady(context) } }
}
