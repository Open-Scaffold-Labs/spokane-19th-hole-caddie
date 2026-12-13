package com.openscaffoldlabs.spokanegolf.ui

import android.app.Application
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createComposeRule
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
            for (hole in 1..3) setOwnScore(hole, 4 + hole % 2)
        }
    }

    private fun size(widthDp: Int) = RuntimeEnvironment.setQualifiers("w${widthDp}dp-h${if (widthDp >= 760) 900 else 891}dp-xhdpi")

    private fun capture(name: String) {
        val dir = File(System.getProperty("screenshot.dir.v02") ?: "build/screenshots-v02").apply { mkdirs() }
        compose.onRoot().captureRoboImage(File(dir, "$name.png").path)
    }

    private fun playTab(widthDp: Int, name: String, competition: Boolean, swing: Boolean = false) {
        size(widthDp)
        if (competition) viewModel.controller.setCompetitionMode(true)
        compose.setContent { YardageBookTheme { AppRoot(viewModel, null, initialTab = Tab.Play) } }
        if (swing) {
            compose.onNodeWithText("Swing Coach").performClick()
            compose.waitForIdle()
        }
        capture(name)
    }

    /** The voice card on its own, framed the way the Play tab frames it. */
    private fun voice(widthDp: Int, name: String, competition: Boolean, script: (VoiceCaddieController) -> Unit = {}) {
        size(widthDp)
        val host = FakeVoiceHost(competitionMode = competition, currentPar = 4).apply { currentHole = 4 }
        val controller = VoiceCaddieController(host) { false }
        script(controller)
        compose.setContent {
            YardageBookTheme {
                BoxWithConstraints(Modifier.fillMaxSize().background(YardageColors.Paper)) {
                    ProvideLayout(FoldLayoutRules.layout(maxWidth.value)) {
                        TwoPane(
                            left = { ScreenTitle("Play", "Indian Canyon, hole 4 of 18") },
                            right = {
                                VoiceCaddieBarContent(
                                    controller = controller, competitionMode = competition, mic = MicUi(VoiceEngineState.Idle),
                                    heyEnabled = false, roundActive = true, speakOnSpeaker = false,
                                    onTalkStart = {}, onTalkEnd = {}, onAllowMic = {}, onOpenSettings = {}, onHeyChange = {}, onSpeakerChange = {},
                                    badge = { if (competition) CompetitionBadgeContent(onTap = {}, compact = true) },
                                )
                            },
                        )
                    }
                }
            }
        }
        capture(name)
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
    @Test fun phoneVoiceHeard() = voice(411, "phone-2-voice-caddie-heard", competition = false) { it.submit("hole 4 I made a five") }
    @Test fun twoPaneVoiceHeard() = voice(840, "two-pane-2-voice-caddie-heard", competition = false) { it.submit("hole 4 I made a five") }
    @Test fun phoneVoiceCompetition() = voice(411, "phone-3-voice-caddie-competition", competition = true) { it.submit("what club should I hit") }
    @Test fun twoPaneVoiceCompetition() = voice(840, "two-pane-3-voice-caddie-competition", competition = true) { it.submit("what club should I hit") }

    @Test fun phoneSwingCoach() { swingSample(); playTab(411, "phone-4-swing-coach", competition = false, swing = true) }
    @Test fun twoPaneSwingCoach() { swingSample(); playTab(840, "two-pane-4-swing-coach", competition = false, swing = true) }
    @Test fun phoneSwingCoachFeedback() {
        swingSample()
        size(411)
        compose.setContent { YardageBookTheme { AppRoot(viewModel, null, initialTab = Tab.Play) } }
        compose.onNodeWithText("Swing Coach").performClick()
        compose.onNodeWithText("What to work on").performScrollTo()
        compose.waitForIdle()
        capture("phone-4b-swing-coach-feedback")
    }
    @Test fun phoneSwingCoachLocked() = playTab(411, "phone-5-swing-coach-locked", competition = true, swing = true)
    @Test fun twoPaneSwingCoachLocked() = playTab(840, "two-pane-5-swing-coach-locked", competition = true, swing = true)
    @Test fun phonePlayCompetition() = playTab(411, "phone-6-play-competition-badge", competition = true)
    @Test fun twoPanePlayCompetition() = playTab(840, "two-pane-6-play-competition-badge", competition = true)
}
