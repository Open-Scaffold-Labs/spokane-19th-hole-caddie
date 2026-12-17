package com.openscaffoldlabs.spokanegolf.ui

import android.Manifest
import android.app.Application
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import com.openscaffoldlabs.spokanegolf.core.GameKind
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.voice.TypicalMiss
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.layout.FoldLayoutRules
import com.openscaffoldlabs.spokanegolf.ui.layout.Hinge
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageBookTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowSpeechRecognizer

/** First-run setup on the real app root: the choice screen, the by-hand form, and the gate that decides who sees it. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], application = Application::class)
class InitialSetupScreenTest {
    @get:Rule val compose = createAndroidComposeRule<androidx.activity.ComponentActivity>()

    private lateinit var viewModel: AppViewModel

    @Before fun setUp() {
        viewModel = AppViewModel(ApplicationProvider.getApplicationContext())
    }

    private fun show(widthDp: Int = 411, gate: Boolean = true, hinge: Hinge? = null) {
        RuntimeEnvironment.setQualifiers("w${widthDp}dp-h${if (widthDp >= 760) 900 else 891}dp-xhdpi")
        compose.setContent { YardageBookTheme { AppRoot(viewModel, hinge, initialSetupGate = gate) } }
        compose.waitForIdle()
    }

    private fun tap(tag: String) {
        compose.onNodeWithTag(tag).performScrollTo().performClick()
        compose.waitForIdle()
    }

    private fun waitForSetupDone() {
        compose.waitUntil(5_000) { viewModel.state.value.settings.initialSetupDone }
        compose.waitForIdle()
    }

    @Test fun aBrandNewPhoneOpensWithTheVoiceOrByHandChoice() {
        show()
        compose.onNodeWithTag("setup.voice.start").assertWidthIsAtLeast(48.dp).assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("setup.manual.start").assertWidthIsAtLeast(48.dp).assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("setup.skip").assertExists()
        compose.onNodeWithText("Set up by voice").assertExists()
        compose.onNodeWithText("Enter by hand").assertExists()
        compose.onNodeWithTag("home.profile").assertDoesNotExist()
    }

    @Test fun theGateIsOffUnlessTheAppAsksForIt() {
        show(gate = false)
        compose.onNodeWithTag("setup.voice.start").assertDoesNotExist()
        compose.onNodeWithTag("home.profile").assertExists()
    }

    @Test fun aPhoneWithAProfileGoesStraightToHome() {
        viewModel.controller.saveProfileDetails("Sam", "", HandicapRange.SIX_TO_TEN)
        show()
        compose.onNodeWithTag("setup.voice.start").assertDoesNotExist()
        compose.onNodeWithTag("home.profile").assertExists()
    }

    @Test fun skipForNowKeepsDefaultsAndOpensHome() {
        show()
        tap("setup.skip")
        waitForSetupDone()
        compose.onNodeWithTag("home.profile").assertExists()
        assertEquals("", viewModel.state.value.profile.name)
    }

    @Test fun enterByHandWalksFiveStepsAndSavesTheProfile() {
        show()
        tap("setup.manual.start")
        compose.onNodeWithText("Step 1 of 5").assertExists()
        compose.onNodeWithTag("setup.name").performTextInput("Dale")
        compose.onNodeWithTag("setup.passID").performTextInput("AB123")
        tap("setup.next")
        compose.onNodeWithText("Step 2 of 5").assertExists()
        tap("setup.handicap.${HandicapRange.ELEVEN_TO_FIFTEEN.name}")
        tap("setup.next")
        tap("setup.course.downriver")
        tap("setup.next")
        tap("setup.miss.${TypicalMiss.RIGHT.name}")
        compose.onNodeWithText("+").performClick()
        compose.waitForIdle()
        tap("setup.next")
        compose.onNodeWithText("Step 5 of 5").assertExists()
        tap("setup.game.${GameKind.NASSAU.name}")
        tap("setup.game.${GameKind.WOLF.name}")
        tap("setup.finish")
        waitForSetupDone()
        val state = viewModel.state.value
        assertEquals("Dale", state.profile.name)
        assertEquals("AB123", state.profile.coursePassID)
        assertEquals(HandicapRange.ELEVEN_TO_FIFTEEN, state.profile.handicapRange)
        assertEquals("downriver", state.settings.homeCourse)
        assertEquals(TypicalMiss.RIGHT, state.profile.typicalMiss)
        assertEquals(listOf(GameKind.NASSAU, GameKind.WOLF), state.profile.favoriteGames)
        assertEquals(235, state.profile.bag.first { it.club.name == "DRIVER" }.carryYards)
        compose.onNodeWithTag("home.profile").assertExists()
    }

    @Test fun backOnTheFirstStepReturnsToTheChoice() {
        show()
        tap("setup.manual.start")
        tap("setup.back")
        compose.onNodeWithTag("setup.voice.start").assertExists()
    }

    @Test fun everyManualControlMeetsTheTouchTarget() {
        show()
        tap("setup.manual.start")
        for (tag in listOf("setup.next", "setup.back", "setup.skip")) {
            compose.onNodeWithTag(tag).assertWidthIsAtLeast(48.dp).assertHeightIsAtLeast(48.dp)
        }
    }

    @Test fun voiceSetupShowsTheQuestionControlsAndTakesTypedAnswers() {
        ShadowSpeechRecognizer.setIsOnDeviceRecognitionAvailable(true)
        shadowOf(ApplicationProvider.getApplicationContext<Application>()).grantPermissions(Manifest.permission.RECORD_AUDIO)
        show()
        tap("setup.voice.start")
        compose.waitUntil(10_000) { compose.onAllNodesWithTagCount("setup.voice.question") > 0 }
        for (tag in listOf("setup.voice.listen", "setup.voice.repeat", "setup.voice.back", "setup.voice.skip", "setup.voice.typing", "setup.voice.row.NAME")) {
            compose.onNodeWithTag(tag).assertWidthIsAtLeast(48.dp).assertHeightIsAtLeast(48.dp)
        }
        compose.onNodeWithText("Question 1 of 7").assertExists()
        compose.onNodeWithTag("setup.voice.text").performTextInput("my name is dale")
        tap("setup.voice.send")
        compose.waitUntil(5_000) { compose.onAllNodesWithTagCount("setup.voice.heard") > 0 }
        compose.onNodeWithText("Question 2 of 7").assertExists()
        compose.onNodeWithText("Dale").assertExists()
        // Switching to typing carries "Dale" into the by-hand form and opens the page for the open question.
        tap("setup.voice.typing")
        compose.onNodeWithText("Step 1 of 5").assertExists()
        compose.onNodeWithText("Dale").assertExists()
    }

    @Test fun twoPanesKeepEveryControlOffTheFoldAndTheRecapReadOnly() {
        val widthDp = 900
        show(widthDp)
        tap("setup.manual.start")
        compose.onNodeWithTag("setup.recap").assertExists()
        val layout = FoldLayoutRules.layout(widthDp.toFloat(), null) as FoldLayoutRules.Layout.TwoPane
        for (tag in listOf("setup.next", "setup.back", "setup.skip", "setup.name", "setup.passID")) {
            val bounds = compose.onNodeWithTag(tag).getBoundsInRoot()
            assertFalse(
                "$tag must stay out of the fold strip",
                FoldLayoutRules.intrudesOnGutter(layout, bounds.left.value, bounds.right.value),
            )
            assertTrue("$tag belongs in the leading pane", bounds.right.value <= layout.gutterStartDp + 0.5f)
        }
    }

    @Test fun twoPanesWithARealFoldKeepControlsOutOfTheFold() {
        val widthDp = 900
        val hinge = Hinge(430f, 470f)
        show(widthDp, hinge = hinge)
        val layout = FoldLayoutRules.layout(widthDp.toFloat(), hinge) as FoldLayoutRules.Layout.TwoPane
        for (tag in listOf("setup.voice.start", "setup.manual.start", "setup.skip")) {
            val bounds = compose.onNodeWithTag(tag).getBoundsInRoot()
            assertFalse("$tag must stay out of the fold strip", FoldLayoutRules.intrudesOnGutter(layout, bounds.left.value, bounds.right.value))
        }
    }
}

private fun androidx.compose.ui.test.junit4.AndroidComposeTestRule<*, *>.onAllNodesWithTagCount(tag: String): Int =
    onAllNodes(androidx.compose.ui.test.hasTestTag(tag)).fetchSemanticsNodes().size
