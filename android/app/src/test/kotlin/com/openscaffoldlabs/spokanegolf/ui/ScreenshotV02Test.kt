package com.openscaffoldlabs.spokanegolf.ui

import android.app.Application
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onLast
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.graphics.Insets
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.core.app.ApplicationProvider
import com.github.takahirom.roborazzi.captureRoboImage
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCoachPrompt
import com.openscaffoldlabs.spokanegolf.core.swing.SwingKeyframePhase
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.components.ProvideLayout
import com.openscaffoldlabs.spokanegolf.ui.components.ScreenTitle
import com.openscaffoldlabs.spokanegolf.ui.components.TwoPane
import com.openscaffoldlabs.spokanegolf.ui.layout.FoldLayoutRules
import com.openscaffoldlabs.spokanegolf.ui.screens.CompetitionBadgeContent
import com.openscaffoldlabs.spokanegolf.ui.screens.MicUi
import com.openscaffoldlabs.spokanegolf.ui.screens.VoiceCaddieBarContent
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageBookTheme
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import com.openscaffoldlabs.spokanegolf.voice.FakeVoiceHost
import com.openscaffoldlabs.spokanegolf.voice.VoiceCaddieController
import com.openscaffoldlabs.spokanegolf.voice.VoiceEngineState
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
 * Phase 2 screens: Voice Caddie, Swing Coach (sample pose, feedback), Swing Coach locked, and Play with the Competition
 * Mode badge, each at a phone width and a two-pane width. Skipped unless run with `-Pscreenshots=true`; the PNGs go to
 * docs/screenshots/android-v0.2/. The Phase 1 shots in android-v0.1 are not touched.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], application = Application::class)
class ScreenshotV02Test {
    @get:Rule val compose = createComposeRule()

    private lateinit var viewModel: AppViewModel

    @Before fun seed() {
        assumeTrue("screenshots are off; pass -Pscreenshots=true", System.getProperty("screenshots") == "true")
        viewModel = AppViewModel(ApplicationProvider.getApplicationContext())
        with(viewModel.controller) {
            selectCourse("indian-canyon")
            selectHole(4)
            markVoiceIntroSeen()
            for (hole in 1..3) setOwnScore(hole, 4 + hole % 2)
        }
    }

    private fun size(widthDp: Int) = RuntimeEnvironment.setQualifiers("w${widthDp}dp-h${if (widthDp >= 760) 900 else 891}dp-xhdpi")

    private fun capture(name: String) {
        val dir = File(System.getProperty("screenshot.dir.v02") ?: "build/screenshots-v02").apply { mkdirs() }
        compose.onRoot().captureRoboImage(File(dir, "$name.png").path)
    }

    /**
     * The real app root, the way the phone shows it edge to edge: the status and navigation bar insets are delivered to
     * the window, so the app pads for them as it does on a device, and plain stand-ins for the bars are drawn in them.
     */
    private fun showApp(widthDp: Int, tab: Tab = Tab.Play) {
        val density = RuntimeEnvironment.getApplication().resources.displayMetrics.density
        val topPx = (STATUS_BAR_DP * density).toInt()
        val bottomPx = (NAV_BAR_DP * density).toInt()
        val insets = WindowInsetsCompat.Builder()
            .setInsets(WindowInsetsCompat.Type.statusBars(), Insets.of(0, topPx, 0, 0))
            .setInsets(WindowInsetsCompat.Type.navigationBars(), Insets.of(0, 0, 0, bottomPx))
            .build()
        compose.setContent {
            composeView = LocalView.current
            YardageBookTheme {
                Box(Modifier.fillMaxSize().background(YardageColors.Paper)) {
                    AppRoot(viewModel, null, initialTab = tab)
                    SystemBarStandIns(widthDp)
                }
            }
        }
        compose.waitForIdle()
        compose.runOnUiThread {
            fun deliver(v: android.view.View) {
                ViewCompat.dispatchApplyWindowInsets(v, insets)
                (v as? android.view.ViewGroup)?.let { g -> for (i in 0 until g.childCount) deliver(g.getChildAt(i)) }
            }
            deliver(requireNotNull(composeView).rootView)
        }
        compose.waitForIdle()
    }

    private var composeView: android.view.View? = null

    @Composable
    private fun SystemBarStandIns(widthDp: Int) {
        Box(Modifier.fillMaxSize()) {
            Row(
                Modifier.fillMaxWidth().height(STATUS_BAR_DP.dp).align(Alignment.TopCenter).background(YardageColors.Paper).padding(horizontal = 16.dp),
                horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("9:41", fontSize = 12.sp, color = YardageColors.Ink)
                Box(Modifier.width(22.dp).height(10.dp).border(1.dp, YardageColors.Ink, RoundedCornerShape(2.dp)).padding(2.dp).background(YardageColors.Ink))
            }
            Box(Modifier.fillMaxWidth().height(NAV_BAR_DP.dp).align(Alignment.BottomCenter).background(YardageColors.Sheet), contentAlignment = Alignment.Center) {
                Box(Modifier.width(108.dp).height(4.dp).background(YardageColors.Ink, RoundedCornerShape(2.dp)))
            }
        }
    }

    private fun playTab(widthDp: Int, name: String, competition: Boolean, swing: Boolean = false) {
        size(widthDp)
        if (competition) viewModel.controller.setCompetitionMode(true)
        showApp(widthDp, if (swing) Tab.Swing else Tab.Play)
        capture(name)
    }

    /** The Voice Caddie card inside the real Play tab (tab bar, bars, and the hole card pane), driven through the real text box. */
    private fun voice(widthDp: Int, name: String, competition: Boolean, phrase: String? = null) {
        size(widthDp)
        // S3-D: the microphone is allowed in these states, so no "Allow microphone" button sits beside a draft.
        org.robolectric.Shadows.shadowOf(ApplicationProvider.getApplicationContext() as android.app.Application)
            .grantPermissions(android.Manifest.permission.RECORD_AUDIO)
        if (competition) viewModel.controller.setCompetitionMode(true)
        showApp(widthDp)
        if (phrase != null) {
            compose.onNode(hasSetTextAction()).performTextInput(phrase)
            compose.onNodeWithText("Send").performScrollTo().performClick()
            compose.waitForIdle()
            // Show what the caddie answered: the draft or reply sits just under the text box.
            val density = RuntimeEnvironment.getApplication().resources.displayMetrics.density
            compose.onNodeWithText("Send").performScrollTo()
            val scrollers = compose.onAllNodes(hasScrollAction())
            // One column scrolls on a phone; with two panes the right one is the last scroller.
            (if (widthDp >= 760) scrollers.onLast() else scrollers.onFirst()).performSemanticsAction(SemanticsActions.ScrollBy) { it(0f, 300f * density) }
        } else {
            compose.onNodeWithText("Voice Caddie").performScrollTo()
        }
        compose.waitForIdle()
        capture(name)
    }

    private companion object {
        const val STATUS_BAR_DP = 28
        const val NAV_BAR_DP = 24
    }

    private fun swingSample() {
        with(viewModel.swingCoach) {
            ask(SwingCoachPrompt.BIGGEST_FAULT)
            select(SwingKeyframePhase.IMPACT)
        }
    }

    // One composition per test: a compose rule can only be given content once.
    @Test fun phoneVoiceIdle() = voice(411, "phone-1-voice-caddie-idle", competition = false)
    @Test fun twoPaneVoiceIdle() = voice(840, "two-pane-1-voice-caddie-idle", competition = false)
    @Test fun phoneVoiceHeard() = voice(411, "phone-2-voice-caddie-heard", competition = false, phrase = "hole 4 I made a five")
    @Test fun twoPaneVoiceHeard() = voice(840, "two-pane-2-voice-caddie-heard", competition = false, phrase = "hole 4 I made a five")
    @Test fun phoneVoiceCompetition() = voice(411, "phone-3-voice-caddie-competition", competition = true, phrase = "what club should I hit")
    @Test fun twoPaneVoiceCompetition() = voice(840, "two-pane-3-voice-caddie-competition", competition = true, phrase = "what club should I hit")

    @Test fun phoneSwingCoach() { swingSample(); playTab(411, "phone-4-swing-coach", competition = false, swing = true) }
    @Test fun twoPaneSwingCoach() { swingSample(); playTab(840, "two-pane-4-swing-coach", competition = false, swing = true) }
    @Test fun phoneSwingCoachFeedback() {
        swingSample()
        size(411)
        showApp(411, Tab.Swing)
        compose.onNodeWithText("What to work on").performScrollTo()
        compose.waitForIdle()
        capture("phone-4b-swing-coach-feedback")
    }
    @Test fun phoneSwingCoachLocked() = playTab(411, "phone-5-swing-coach-locked", competition = true, swing = true)
    @Test fun twoPaneSwingCoachLocked() = playTab(840, "two-pane-5-swing-coach-locked", competition = true, swing = true)
    /** Home with the Profile button at the top, and Profile opened from it. The tab bar in each shows Home, Play, Swing, 19th Hole, My Bag. */
    private fun homeAndProfile(widthDp: Int, prefix: String) {
        size(widthDp)
        showApp(widthDp, Tab.Home)
        capture("$prefix-7-home-profile-button")
        compose.onNodeWithTag("home.profile").performClick()
        compose.waitForIdle()
        capture("$prefix-8-profile-opened")
    }
    @Test fun phoneHomeAndProfile() = homeAndProfile(411, "phone")
    @Test fun twoPaneHomeAndProfile() = homeAndProfile(840, "two-pane")

    @Test fun phonePlayCompetition() = playTab(411, "phone-6-play-competition-badge", competition = true)
    @Test fun twoPanePlayCompetition() = playTab(840, "two-pane-6-play-competition-badge", competition = true)
}
