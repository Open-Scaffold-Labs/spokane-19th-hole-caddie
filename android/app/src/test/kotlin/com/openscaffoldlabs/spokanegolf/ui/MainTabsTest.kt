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
import java.io.File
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
        compose.onNodeWithTag("film.picture").assertExists()
        compose.onNodeWithTag("studio.import").assertExists()
        compose.onNodeWithText("Play").assertDoesNotExist()
        compose.onNodeWithTag("film.exit").performClick()
        compose.onNodeWithText("Play").performClick()
        compose.waitForIdle()
        compose.onAllNodesWithTag("film.root").assertCountEquals(0)
        compose.onAllNodesWithText("Hole card").assertCountEquals(0)
    }

    @Test fun swingCoachStateSurvivesLeavingTheSwingTab() {
        show(tab = Tab.Swing)
        viewModel.swingCoach.ask(SwingCoachPrompt.BIGGEST_FAULT)
        compose.waitForIdle()
        compose.onNodeWithTag("film.exit").performClick()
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
        for (tag in listOf("studio.record", "studio.import", "studio.files", "film.root", "film.play")) {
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

    // Only the built-in example is rendered. This test never opens the device gallery or a camera.
    private fun evidence(name: String) {
        compose.waitForIdle()
        val file = File("build/reports/swing-film/$name.png")
        file.parentFile.mkdirs()
        // Robolectric has no hardware-backed window for PixelCopy. Render the actual Compose hierarchy.
        val screen = compose.runOnIdle {
            val root = compose.activity.window.decorView
            android.graphics.Bitmap.createBitmap(root.width,root.height,android.graphics.Bitmap.Config.ARGB_8888)
                .also { root.draw(android.graphics.Canvas(it)) }
        }
        file.outputStream().use { assertTrue(screen.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it)) }
    }

    @Test fun twoPaneTabsStayClearAndFilmUsesFullLeadingPane() {
        show(widthDp = 840)
        for (t in Tab.bar.take(3)) assertTrue(compose.onNodeWithText(t.title).getBoundsInRoot().right.value <= 400f)
        for (t in Tab.bar.drop(3)) assertTrue(compose.onNodeWithText(t.title).getBoundsInRoot().left.value >= 440f)
        compose.onNodeWithText("Swing").performClick()
        compose.waitForIdle()
        evidence("open")
        val image = compose.onNodeWithTag("film.picture").getBoundsInRoot()
        val controls = compose.onNodeWithTag("film.deck").getBoundsInRoot()
        assertTrue((image.right.value-image.left.value) >= 390f && image.right.value <= 400.1f)
        assertTrue((image.bottom.value-image.top.value) >= 690f)
        assertTrue(controls.left.value >= 439.9f)
    }

    @Test fun landscapeOnAnOrdinaryPhoneKeepsTheWholeWidth() {
        RuntimeEnvironment.setQualifiers("w852dp-h393dp-land-xhdpi")
        compose.setContent { YardageBookTheme { AppRoot(viewModel,null,initialTab=Tab.Swing) } }
        compose.waitForIdle()
        evidence("landscape")
        compose.onNodeWithTag("film.deck").assertDoesNotExist()
        val stage = compose.onNodeWithTag("film.stage").getBoundsInRoot()
        assertTrue(stage.right.value-stage.left.value >= 788f)
        val image = compose.onNodeWithTag("film.picture").getBoundsInRoot()
        assertTrue(image.bottom.value-image.top.value >= 300f)
    }

    @Test fun portraitShowsTheFilmAtMaximumFitAndToolsNeverResizeIt() {
        show(tab = Tab.Swing)
        fun picture() = compose.onNodeWithTag("film.picture").getBoundsInRoot()
        fun use(id:String) = compose.onNodeWithTag(id).performSemanticsAction(SemanticsActions.OnClick)
        val first = picture()
        evidence("phone")
        assertTrue("picture occupies available phone width", (first.right.value-first.left.value) >= 400f)
        assertTrue("portrait picture exceeds 700 dp", (first.bottom.value-first.top.value) >= 700f)
        compose.onNodeWithTag("film.panel").assertDoesNotExist()
        use("film.frame")
        compose.waitForIdle()
        val close = picture()
        assertTrue("the closer view uses spare height", close.bottom.value-close.top.value > first.bottom.value-first.top.value)
        use("film.stage")
        evidence("closeup")
        use("film.stage")
        use("film.frame")
        compose.waitForIdle()
        assertEquals(first,picture())
        use("film.phase.2")
        compose.waitForIdle()
        assertEquals("IMPACT",viewModel.swingCoach.session.selectedPhase.name)
        use("film.phase.1")
        use("film.tools")
        compose.onNodeWithTag("studio.files").assertExists()
        assertEquals(first,picture())
        use("film.ink.BODY")
        evidence("body")
        use("film.stage")
        compose.onNodeWithTag("film.transport").assertDoesNotExist()
        assertEquals(first,picture())
        evidence("unobstructed")
        use("film.stage")
        use("film.coach")
        compose.waitForIdle()
        compose.onNodeWithTag("film.panel").assertExists()
        compose.onNodeWithText("Watch the change of direction").assertExists()
        use("film.done")
        use("film.saved")
        compose.waitForIdle()
        compose.onNodeWithTag("film.panel").assertExists()
        compose.onNodeWithText("Saved swings").assertExists()
        assertTrue(viewModel.swingCoach.history.isEmpty())
    }
}
