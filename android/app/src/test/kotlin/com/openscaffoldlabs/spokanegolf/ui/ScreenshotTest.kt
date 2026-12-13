package com.openscaffoldlabs.spokanegolf.ui

import android.app.Application
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.core.app.ApplicationProvider
import com.github.takahirom.roborazzi.captureRoboImage
import com.openscaffoldlabs.spokanegolf.core.GameConfig
import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.layout.Hinge
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageBookTheme
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

/**
 * Renders the five tabs at a phone width and a two-pane width. Skipped unless run with `-Pscreenshots=true`:
 *   ./gradlew :app:testDebugUnitTest -Pscreenshots=true --tests '*ScreenshotTest*'
 * The PNGs go to docs/screenshots/android-v0.1/.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], application = Application::class)
class ScreenshotTest {
    @get:Rule val compose = createComposeRule()

    private lateinit var viewModel: AppViewModel

    @Before fun seed() {
        assumeTrue("screenshots are off; pass -Pscreenshots=true", System.getProperty("screenshots") == "true")
        viewModel = AppViewModel(ApplicationProvider.getApplicationContext())
        with(viewModel.controller) {
            selectCourse("indian-canyon")
            selectHole(4)
            for (hole in 1..3) setOwnScore(hole, 4 + hole % 2)
            startLocalOuting("indian-canyon", listOf("Ben", "Cal"))
            setLocalScore("p2", 1, 5); setLocalScore("p2", 2, 4); setLocalScore("p2", 3, 4)
            setLocalScore("p3", 1, 4); setLocalScore("p3", 2, 6); setLocalScore("p3", 3, 5)
            saveLocalGames(
                listOf(GameConfig(GameKind.SKINS, 200), GameConfig(GameKind.STABLEFORD, 500), GameConfig(GameKind.NASSAU, 0, enabled = false)),
            )
        }
    }

    private fun shoot(tab: Tab, widthDp: Int, name: String, hinge: Hinge? = null) {
        RuntimeEnvironment.setQualifiers("w${widthDp}dp-h${if (widthDp >= 760) 900 else 891}dp-xhdpi")
        compose.setContent { YardageBookTheme { AppRoot(viewModel, hinge, initialTab = tab) } }
        val dir = File(System.getProperty("screenshot.dir") ?: "build/screenshots").apply { mkdirs() }
        compose.onRoot().captureRoboImage(File(dir, "$name.png").path)
    }

    // One composition per test: a compose rule can only be given content once.
    @Test fun phoneHome() = shoot(Tab.Home, 411, "phone-1-home")
    @Test fun phonePlay() = shoot(Tab.Play, 411, "phone-2-play")
    @Test fun phoneNineteenthHole() = shoot(Tab.NineteenthHole, 411, "phone-3-19th-hole")
    @Test fun phoneMyBag() = shoot(Tab.MyBag, 411, "phone-4-my-bag")
    @Test fun phoneProfile() = shoot(Tab.Profile, 411, "phone-5-profile")
    @Test fun twoPaneHome() = shoot(Tab.Home, 840, "two-pane-1-home")
    @Test fun twoPanePlay() = shoot(Tab.Play, 840, "two-pane-2-play")
    @Test fun twoPaneNineteenthHole() = shoot(Tab.NineteenthHole, 840, "two-pane-3-19th-hole")
    @Test fun twoPaneMyBag() = shoot(Tab.MyBag, 840, "two-pane-4-my-bag")
    @Test fun twoPaneProfile() = shoot(Tab.Profile, 840, "two-pane-5-profile")
}
