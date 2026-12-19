package com.openscaffoldlabs.spokanegolf.ui.screens

import android.app.Application
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.AppRoot
import com.openscaffoldlabs.spokanegolf.ui.Tab
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageBookTheme
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], application = Application::class)
class PlayHoleHudTest {
    @get:Rule val compose = createAndroidComposeRule<androidx.activity.ComponentActivity>()

    private lateinit var viewModel: AppViewModel

    @Before fun setUp() {
        viewModel = AppViewModel(ApplicationProvider.getApplicationContext())
    }

    private fun showPlay(widthDp: Int = 411) {
        RuntimeEnvironment.setQualifiers("w${widthDp}dp-h${if (widthDp >= 760) 900 else 891}dp-xhdpi")
        compose.setContent { YardageBookTheme { AppRoot(viewModel, null, initialTab = Tab.Play) } }
        compose.waitForIdle()
    }

    @Test fun portraitHudRendersAllControlsWithAccessibleTargets() {
        showPlay(411)
        for (tag in listOf(
            "play.hud.back",
            "play.hud.holeDropdown",
            "play.hud.greenMaps",
            "play.hud.wind",
            "play.hud.zoom",
            "play.hud.score",
            "play.hud.tools",
            "play.hud.prevHole",
            "play.hud.currentHole",
            "play.hud.nextHole",
        )) {
            val node = compose.onNodeWithTag(tag)
            node.assertIsDisplayed()
            node.assertHeightIsAtLeast(48.dp)
            node.assertWidthIsAtLeast(48.dp)
        }
        compose.onNodeWithTag("play.hud.approachCallout").assertIsDisplayed()
        compose.onNodeWithTag("play.hud.teeShotCallout").assertIsDisplayed()
    }

    @Test fun bottomSwitcherAdvancesHole() {
        showPlay(411)
        compose.onNodeWithText("Hole 1").assertIsDisplayed()
        compose.onNodeWithTag("play.hud.nextHole").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("Hole 2").assertIsDisplayed()
    }

    @Test fun competitionModeHidesWindAndPlaysLike() {
        viewModel.local { setCompetitionMode(true) }
        showPlay(411)
        compose.onAllNodesWithTag("play.hud.wind").assertCountEquals(0)
        compose.onAllNodesWithText("Plays Like").assertCountEquals(0)
        compose.onNodeWithTag("play.hud.approachCallout").assertIsDisplayed()
        compose.onNodeWithTag("play.hud.teeShotCallout").assertIsDisplayed()
    }

    @Test fun foldableTwoPaneKeepsHudLeftOfCenterGutterAndRailRightOfGutter() {
        showPlay(840)
        // Center 40 dp fold gutter is x = 400..440 dp.
        val switcherBounds = compose.onNodeWithTag("play.hud.holeSwitcher").getBoundsInRoot()
        assertTrue("hole switcher should stay left of 400dp fold gutter, got right=${switcherBounds.right}", switcherBounds.right.value <= 400f)

        val rightRailHeading = compose.onNodeWithText("Your score, hole 1").getBoundsInRoot()
        assertTrue("right rail content should stay right of 440dp fold gutter, got left=${rightRailHeading.left}", rightRailHeading.left.value >= 440f)
    }
}
