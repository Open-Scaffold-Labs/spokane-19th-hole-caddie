package com.openscaffoldlabs.spokanegolf.location

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Looper
import androidx.core.content.ContextCompat
import com.openscaffoldlabs.spokanegolf.core.LatLon

/**
 * The only place the app touches the framework location service. No Google Play services. Updates run only between
 * [start] and [stop], which the Play tab ties to being on screen.
 */
class LocationProvider(private val context: Context) {
    private val manager: LocationManager? = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
    private var listener: LocationListener? = null

    fun hasPermission(): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    val isAvailable: Boolean get() = manager != null

    @SuppressLint("MissingPermission")
    fun start(onFix: (Fix) -> Unit) {
        val lm = manager ?: return
        if (!hasPermission() || listener != null) return
        val l = LocationListener { location -> onFix(location.toFix()) }
        listener = l
        for (provider in listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)) {
            try {
                if (lm.isProviderEnabled(provider)) {
                    lm.requestLocationUpdates(provider, 2_000L, 0f, l, Looper.getMainLooper())
                    lm.getLastKnownLocation(provider)?.let { onFix(it.toFix()) }
                }
            } catch (e: SecurityException) {
                // Permission was withdrawn while running; the screen shows the explanation again.
            } catch (e: IllegalArgumentException) {
                // This device has no such provider.
            }
        }
    }

    fun stop() {
        val l = listener ?: return
        listener = null
        try {
            manager?.removeUpdates(l)
        } catch (e: SecurityException) {
            // Nothing left to stop.
        }
    }

    private fun Location.toFix() = Fix(LatLon(latitude, longitude), if (hasAccuracy()) accuracy else 9_999f, time)
}
