package com.openscaffoldlabs.spokanegolf.ui.components

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect

/** One runtime permission: whether it is granted, whether the golfer has already said no, and how to ask again. */
class PermissionState(private val context: Context, private val permission: String, asked: Boolean) {
    var granted: Boolean by mutableStateOf(isGranted(context, permission))
        private set

    /** True once the system prompt has been shown and the answer was no. */
    var denied: Boolean by mutableStateOf(asked && !isGranted(context, permission))
        private set

    internal var launch: () -> Unit = {}

    fun refresh() {
        granted = isGranted(context, permission)
        if (granted) denied = false
    }

    fun request() = launch()

    internal fun onResult(result: Boolean) {
        granted = result
        denied = !result
    }

    fun openAppSettings() = openAppSettings(context)

    companion object {
        fun isGranted(context: Context, permission: String): Boolean =
            ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED
    }
}

fun openAppSettings(context: Context) {
    val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    runCatching { context.startActivity(intent) }
}

/** Remembers a permission across rotation and fold. Re-reads it each time the app returns, since Settings may have changed it. */
@Composable
fun rememberPermission(permission: String): PermissionState {
    val context = LocalContext.current
    var asked by rememberSaveable(permission) { mutableStateOf(false) }
    val state = remember(permission) { PermissionState(context, permission, asked) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        asked = true
        state.onResult(it)
    }
    state.launch = { launcher.launch(permission) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { state.refresh() }
    return state
}
