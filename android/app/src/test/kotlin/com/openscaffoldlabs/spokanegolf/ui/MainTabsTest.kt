package com.openscaffoldlabs.spokanegolf.ui

import android.app.Application
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import com.openscaffoldlabs.spokanegolf.core.CompetitionGate
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCoachPrompt
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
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
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The tab list is pure, so it is checked without a screen. */
class TabListTest {
    @Test fun tabBarIsHomePlaySwingNineteenthHoleMyBag() {
        assertEquals(listOf(Tab.Home, Tab.Play, Tab.Swing, Tab.NineteenthHole, Tab.MyBag), Tab.bar)
        assertEquals(listOf("Home", "Play", "Swing", "19th Hole", "My Bag"), Tab.bar.map { it.title })
    }

    @Test fun profileIsNotInTheTabBarButStillExists() {
        assertFalse(Tab.Profile in Tab.bar)
        assertTrue(Tab.Profile in Tab.entries)
    }

    @Test fun twoPaneBarSplitsThreeAndTwoSoSwingStaysOnTheLeft() {
        assertEquals(listOf(Tab.Home, Tab.Play, Tab.Swing), Tab.bar.take(3))
        assertEquals(listOf(Tab.NineteenthHole, Tab.MyBag), Tab.bar.drop(3))
    }

    @Test fun aSavedTabNameThatIsMissingOrUnknownOpensHomeInsteadOfCrashing() {
        assertEquals(Tab.Home, Tab.fromName(null))
        assertEquals(Tab.Home, Tab.fromName(""))
        assertEquals(Tab.Home, Tab.fromName("CaddieSwing"))
        assertEquals(Tab.Swing, Tab.fromName("Swing"))
        assertEquals(Tab.Profile, Tab.fromName("Profile"))
    }
}

/** The real app root: tab bar, the Home profile button, the Swing tab and its Competition Mode lock. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], application = Application::class)
class MainTabsTest {
    @get:Rule val compose = createAndroidComposeRule<androidx.activity.ComponentActivity>()

    private lateinit var viewModel: AppViewModel

    @Before fun setUp() {
        viewModel = AppViewModel(ApplicationProvider.getApplicationContext())
    }

    private fun show(widthDp: Int = 411, tab: Tab = Tab.Home) {
        RuntimeEnvironment.setQualifiers("w${widthDp}dp-h${if (widthDp >= 760) 900 else 891}dp-xhdpi")
        compose.setContent { YardageBookTheme { AppRoot(viewModel, null, initialTab = tab) } }
        compose.waitForIdle()
    }

    @Test fun tabBarShowsFiveItemsInOrderAndNoProfileItem() {
        show()
        val left = Tab.bar.map { compose.onNodeWithText(it.title).getBoundsInRoot().left.value }
        assertEquals("tab items are in order left to right", left.sorted(), left)
        // The only "Profile" on Home is the button at the top, never a tab bar item.
        compose.onAllNodesWithText("Profile").assertCountEquals(1)
        compose.onNodeWithTag("home.profile").assertExists()
    }

    @Test fun homeProfileButtonMeetsTheTouchTargetAndOpensProfileThenBackReturns() {
        show()
        compose.onNodeWithTag("home.profile").assertWidthIsAtLeast(48.dp).assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("home.profile").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("profile.back").assertExists().assertWidthIsAtLeast(48.dp).assertHeightIsAtLeast(48.dp)
        compose.onNodeWithTag("home.profile").assertDoesNotExist()
        compose.onNodeWithTag("profile.back").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("home.profile").assertExists()
    }

    /**
     * Profile can only be opened from Home today, so the tab remembered before Profile is set through the test-only
     * start value. Back must return to that tab, here Swing, and not to Home.
     */
    @Test fun profileOpenedFromANonHomeTabGoesBackToThatTab() {
        RuntimeEnvironment.setQualifiers("w411dp-h891dp-xhdpi")
        compose.setContent { YardageBookTheme { AppRoot(viewModel, null, initialTab = Tab.Profile, initialTabBeforeProfile = Tab.Swing) } }
        compose.waitForIdle()
        compose.onNodeWithTag("profile.back").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("studio.import").assertExists()
        compose.onNodeWithTag("home.profile").assertDoesNotExist()
    }

    @Test fun tabBarIsHiddenWhileProfileIsOpenAndBackBringsItBack() {
        show()
        compose.onNodeWithText("My Bag").assertExists()
        compose.onNodeWithTag("home.profile").performClick()
        compose.waitForIdle()
        compose.onAllNodesWithText("My Bag").assertCountEquals(0)
        compose.onAllNodesWithText("19th Hole").assertCountEquals(0)
        compose.onNodeWithTag("profile.back").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("My Bag").assertExists()
    }

    private fun systemBack() {
        compose.runOnUiThread { compose.activity.onBackPressedDispatcher.onBackPressed() }
        compose.waitForIdle()
    }

    @Test fun systemBackFromProfileReturnsToTheTabItWasOpenedFrom() {
        RuntimeEnvironment.setQualifiers("w411dp-h891dp-xhdpi")
        compose.setContent { YardageBookTheme { AppRoot(viewModel, null, initialTab = Tab.Profile, initialTabBeforeProfile = Tab.MyBag) } }
        compose.waitForIdle()
        systemBack()
        compose.onNodeWithTag("profile.back").assertDoesNotExist()
        // The My Bag screen title and the tab bar item both read "My Bag".
        compose.onAllNodesWithText("My Bag").assertCountEquals(2)
    }

    @Test fun systemBackFromPlayReturnsToHome() {
        show(tab = Tab.Play)
        systemBack()
        compose.onNodeWithTag("home.profile").assertExists()
    }

    @Test fun systemBackFromSwingReturnsToHome() {
        show(tab = Tab.Swing)
        systemBack()
        compose.onNodeWithTag("home.profile").assertExists()
    }

    @Test fun systemBackFromNineteenthHoleReturnsToHome() {
        show(tab = Tab.NineteenthHole)
        systemBack()
        compose.onNodeWithTag("home.profile").assertExists()
    }

    @Test fun systemBackFromMyBagReturnsToHome() {
        show(tab = Tab.MyBag)
        systemBack()
        compose.onNodeWithTag("home.profile").assertExists()
    }

    @Test fun swingTabOpensSwingCoachAndPlayHasNoSwingSwitch() {
        show()
        compose.onNodeWithText("Swing").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("Swing Analysis").assertExists()
        compose.onNodeWithTag("studio.import").assertExists()
        compose.onNodeWithText("Play").performClick()
        compose.waitForIdle()
        compose.onAllNodesWithText("Swing Analysis").assertCountEquals(0)
        compose.onAllNodesWithText("Hole card").assertCountEquals(0)
    }

    @Test fun swingCoachStateSurvivesLeavingTheSwingTab() {
        show(tab = Tab.Swing)
        viewModel.swingCoach.ask(SwingCoachPrompt.BIGGEST_FAULT)
        compose.waitForIdle()
        compose.onNodeWithText("Play").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("Swing").performClick()
        compose.waitForIdle()
        assertEquals(SwingCoachPrompt.BIGGEST_FAULT, viewModel.swingCoach.session.activePrompt)
    }

    @Test fun swingTabIsLockedInCompetitionModeWithOneBadgeAndNoVideoControls() {
        viewModel.controller.setCompetitionMode(true)
        show()
        compose.onNodeWithText("Swing").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("swing.locked").assertExists()
        compose.onAllNodesWithContentDescription(CompetitionGate.BADGE_DESCRIPTION).assertCountEquals(1)
        for (tag in listOf("studio.record", "studio.import", "studio.files", "studio.demo", "studio.focus")) {
            compose.onAllNodesWithTag(tag).assertCountEquals(0)
        }
        compose.onNodeWithTag("swing.locked.back").assertWidthIsAtLeast(48.dp).assertHeightIsAtLeast(48.dp)
        // The lock sits on the tab; the tab itself stays in the bar.
        compose.onNodeWithTag("swing.locked.back").performClick()
        compose.waitForIdle()
        compose.onAllNodesWithTag("swing.locked").assertCountEquals(0)
    }

    @Test fun turningCompetitionModeOffReopensSwingCoach() {
        viewModel.controller.setCompetitionMode(true)
        show(tab = Tab.Swing)
        compose.onNodeWithTag("swing.locked").assertExists()
        viewModel.controller.setCompetitionMode(false)
        compose.waitForIdle()
        compose.onAllNodesWithTag("swing.locked").assertCountEquals(0)
        compose.onNodeWithTag("studio.import").assertExists()
    }

    @Test fun twoPaneTabsStayClearOfTheFoldAndSwingFillsBothPanes() {
        show(widthDp = 840, tab = Tab.Swing)
        // 840 dp wide: the gutter is 400..440 dp.
        for (t in Tab.bar.take(3)) assertTrue("${t.title} right edge", compose.onNodeWithText(t.title).getBoundsInRoot().right.value <= 400f)
        for (t in Tab.bar.drop(3)) assertTrue("${t.title} left edge", compose.onNodeWithText(t.title).getBoundsInRoot().left.value >= 440f)
        // Capture and import on the left, history on the right. Then review the sample in both panes.
        compose.onNodeWithTag("studio.import").assertExists()
        compose.onNodeWithText("Your swings").assertExists()
        assertTrue(compose.onNodeWithTag("studio.import").getBoundsInRoot().right.value <= 400f)
        assertTrue(compose.onNodeWithText("Your swings").getBoundsInRoot().left.value >= 440f)
        compose.onNodeWithTag("studio.demo").performClick()
        compose.waitForIdle()
        assertTrue(compose.onNodeWithTag("studio.phase.TOP").getBoundsInRoot().right.value <= 400f)
        assertTrue(compose.onNodeWithTag("studio.focus").getBoundsInRoot().left.value >= 440f)
    }

    @Test fun sampleIsOptionalAndNewReturnsToCapture() {
        show(tab = Tab.Swing)
        for (tag in listOf("studio.record", "studio.import", "studio.files")) {
            compose.onNodeWithTag(tag).assertExists()
        }
        compose.onNodeWithTag("studio.focus").assertDoesNotExist()
        val initialHistory = viewModel.swingCoach.history.toList()
        compose.onNodeWithTag("studio.demo").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("studio.focus").assertExists()
        compose.onNodeWithTag("studio.phase.TOP").performScrollTo().performSemanticsAction(SemanticsActions.OnClick)
        compose.onNodeWithTag("studio.rep").performScrollTo().performSemanticsAction(SemanticsActions.OnClick)
        compose.waitForIdle()
        assertEquals(1, viewModel.swingCoach.practiceCount)
        assertEquals("TOP", viewModel.swingCoach.session.selectedPhase.name)
        compose.onNodeWithText("Details").performScrollTo().performSemanticsAction(SemanticsActions.OnClick)
        compose.waitForIdle()
        assertEquals("DETAILS", viewModel.swingCoach.panel.name)
        compose.onNodeWithText("Compare").performScrollTo().performSemanticsAction(SemanticsActions.OnClick)
        compose.waitForIdle()
        assertEquals("COMPARE", viewModel.swingCoach.panel.name)
        compose.onNodeWithTag("studio.new").performScrollTo().performSemanticsAction(SemanticsActions.OnClick)
        compose.waitForIdle()
        compose.onNodeWithTag("studio.record").assertExists()
        compose.onNodeWithTag("studio.focus").assertDoesNotExist()
        assertEquals(initialHistory, viewModel.swingCoach.history)
    }
}
