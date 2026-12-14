package com.openscaffoldlabs.spokanegolf.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.ui.unit.dp
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import com.openscaffoldlabs.spokanegolf.core.OutingCode
import com.openscaffoldlabs.spokanegolf.core.Scoring
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourse
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourses
import com.openscaffoldlabs.spokanegolf.state.AppState
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.Tab
import com.openscaffoldlabs.spokanegolf.ui.components.Body
import com.openscaffoldlabs.spokanegolf.ui.components.Heading
import com.openscaffoldlabs.spokanegolf.ui.components.Label
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.ScreenTitle
import com.openscaffoldlabs.spokanegolf.ui.components.TwoPane
import com.openscaffoldlabs.spokanegolf.ui.components.YbButton
import com.openscaffoldlabs.spokanegolf.ui.components.YbCard
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton

@Composable
fun HomeScreen(viewModel: AppViewModel, state: AppState, onGoTo: (Tab) -> Unit) {
    TwoPane(
        left = {
            // Profile is not a tab. This button, at least 48 dp square, is how Home opens it.
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                YbOutlineButton("Profile", { onGoTo(Tab.Profile) }, Modifier.semantics { testTag = "home.profile" })
            }
            ScreenTitle("Spokane 19th Hole", "The four City of Spokane courses")
            for (course in SpokaneCourses.all) CourseCard(course) {
                viewModel.local { selectCourse(course.slug) }
                onGoTo(Tab.Play)
            }
        },
        right = {
            ResumeCard(viewModel, state, onGoTo)
            AccountStatusCard(state, onGoTo)
            YbCard {
                Heading("How it works")
                Body("Everything works on this phone with no sign-in. Add a server address in Profile and sign in to share a live scorecard with friends.")
                Quiet("Scores use ${Scoring.BASIS_LABEL}. No handicap strokes are applied.")
            }
        },
    )
}

@Composable
private fun CourseCard(course: SpokaneCourse, onStart: () -> Unit) {
    YbCard {
        Heading(course.displayName)
        Quiet("Par ${course.par}  |  ${course.yards} yards")
        Quiet(course.address)
        Quiet("Pro shop ${course.proShopPhone}")
        YbButton("Start a round", onStart)
    }
}

@Composable
private fun ResumeCard(viewModel: AppViewModel, state: AppState, onGoTo: (Tab) -> Unit) {
    val course = SpokaneCourses.bySlug(state.round.courseSlug) ?: return
    val scored = state.round.scores.size
    val outing = state.display
    YbCard {
        Heading(if (scored > 0 || outing != null) "Pick up where you left off" else "Your next round")
        Body("${course.displayName}, ${state.round.tee} tees")
        if (scored > 0) Quiet("$scored of 18 holes scored. You are on hole ${state.round.hole}.")
        if (outing != null) {
            Quiet(
                if (outing.isShared) "Live outing ${OutingCode.parse(outing.code ?: "")?.display ?: ""} with ${outing.players.size} players."
                else "Scorecard on this phone with ${outing.players.size} players.",
            )
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            YbButton("Open Play", { onGoTo(Tab.Play) })
            if (outing != null) YbOutlineButton("Open 19th Hole", { onGoTo(Tab.NineteenthHole) })
        }
    }
}

@Composable
private fun AccountStatusCard(state: AppState, onGoTo: (Tab) -> Unit) {
    YbCard {
        Heading("Account")
        when {
            state.account != null -> {
                Body("Signed in as ${state.account.name}.")
                Quiet(state.account.email)
                if (state.pendingScores > 0) Quiet("${state.pendingScores} scores waiting to send.")
            }
            !state.isOnline -> {
                Body("Offline. Sharing is off, and nothing leaves this phone.")
                YbOutlineButton("Set up sharing", { onGoTo(Tab.Profile) })
            }
            else -> {
                Body("Not signed in.")
                YbOutlineButton("Sign in", { onGoTo(Tab.Profile) })
            }
        }
        Label("Server: ${if (state.isOnline) state.settings.apiBaseUrl else "none (offline)"}")
    }
}
