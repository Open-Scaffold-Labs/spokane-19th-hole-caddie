package com.openscaffoldlabs.spokanegolf

import android.os.Bundle
import com.openscaffoldlabs.spokanegolf.BuildConfig
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.AppRoot
import com.openscaffoldlabs.spokanegolf.ui.layout.Hinge
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageBookTheme
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val viewModel: AppViewModel by viewModels()

    /** The vertical fold in window coordinates, in px, or null. Read by the layout and converted to dp there. */
    private var foldBoundsPx by mutableStateOf<IntArray?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (BuildConfig.DEBUG) {
            viewModel.swingCoach.applyScreenshotHook(this, intent?.getStringExtra("swing_screenshot"))
        }
        enableEdgeToEdge()
        lifecycleScope.launch {
            lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
                WindowInfoTracker.getOrCreate(this@MainActivity).windowLayoutInfo(this@MainActivity).collect { info ->
                    val fold = info.displayFeatures.filterIsInstance<FoldingFeature>()
                        .firstOrNull { it.orientation == FoldingFeature.Orientation.VERTICAL }
                    foldBoundsPx = fold?.bounds?.let { intArrayOf(it.left, it.right) }
                }
            }
        }
        setContent {
            YardageBookTheme {
                val bounds = foldBoundsPx
                val density = resources.displayMetrics.density
                val hinge = bounds?.let { Hinge(it[0] / density, it[1] / density) }
                AppRoot(viewModel = viewModel, hinge = hinge)
            }
        }
    }
}
