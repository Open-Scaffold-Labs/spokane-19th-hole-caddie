package com.openscaffoldlabs.spokanegolf.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.openscaffoldlabs.spokanegolf.BuildConfig
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
import com.openscaffoldlabs.spokanegolf.core.SpokaneCourses
import com.openscaffoldlabs.spokanegolf.state.AppState
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.components.Body
import com.openscaffoldlabs.spokanegolf.ui.components.Field
import com.openscaffoldlabs.spokanegolf.ui.components.Heading
import com.openscaffoldlabs.spokanegolf.ui.components.Label
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.Rule
import com.openscaffoldlabs.spokanegolf.ui.components.ScreenTitle
import com.openscaffoldlabs.spokanegolf.ui.components.TwoPane
import com.openscaffoldlabs.spokanegolf.ui.components.YbButton
import com.openscaffoldlabs.spokanegolf.ui.components.YbCard
import com.openscaffoldlabs.spokanegolf.ui.components.YbChip
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton
import kotlinx.coroutines.launch

@Composable
fun ProfileScreen(viewModel: AppViewModel, state: AppState, onBack: () -> Unit) {
    TwoPane(
        left = {
            YbOutlineButton("Back", onBack, Modifier.semantics { testTag = "profile.back" })
            ScreenTitle("Profile", "You, your account and your home course")
            AccountCard(viewModel, state)
            DetailsCard(viewModel, state)
        },
        right = {
            YbCard {
                Heading("Home course")
                Quiet("One of the four City of Spokane courses.")
                CourseChips(state.settings.homeCourse) { viewModel.local { setHomeCourse(it) } }
                if (state.settings.homeCourse != null) YbOutlineButton("No home course", { viewModel.local { setHomeCourse(null) } })
            }
            YbCard { CompetitionToggle(viewModel, state) }
            ServerCard(viewModel, state)
            YbCard {
                Heading("About")
                Body("Spokane 19th Hole, version ${BuildConfig.VERSION_NAME}")
                Quiet("No ads, no tracking, no analytics. Location stays on this phone.")
                Quiet("Inter typeface, SIL Open Font License 1.1.")
            }
        },
    )
}

/**
 * Holds a half-typed password in memory only. It lives in a [ViewModel], so rotation and fold changes keep it, and it is
 * deliberately lost when the process dies. It is never put in a saved-instance-state Bundle (which the system may write
 * to disk) or in any file.
 */
internal class PasswordDraft : ViewModel() {
    val text: MutableState<String> = mutableStateOf("")

    override fun onCleared() {
        text.value = ""
    }
}

@Composable
internal fun rememberDraftPassword(): MutableState<String> = viewModel<PasswordDraft>().text

@Composable
private fun AccountCard(viewModel: AppViewModel, state: AppState) {
    var creating by rememberSaveable { mutableStateOf(false) }
    var email by rememberSaveable { mutableStateOf("") }
    var password by rememberDraftPassword()
    var name by rememberSaveable { mutableStateOf("") }
    var passId by rememberSaveable { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    YbCard {
        Heading("Account")
        if (state.account != null) {
            Body("Signed in as ${state.account.name}")
            Quiet(state.account.email)
            if (state.pendingScores > 0) Quiet("${state.pendingScores} scores waiting to send.")
            YbOutlineButton("Sign out", { viewModel.net { signOut() } })
            Quiet("Signing out removes unsent scores that belong to this account.")
        } else if (!state.isOnline) {
            Body("An account is optional. To share scores and join live outings, add a server address below first.")
        } else {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                YbChip("Sign in", !creating, { creating = false }, minWidth = 112.dp)
                YbChip("Create account", creating, { creating = true }, minWidth = 144.dp)
            }
            Field(email, { email = it }, "Email", keyboard = KeyboardType.Email)
            Field(password, { password = it }, "Password (at least 10 characters)", password = true, keyboard = KeyboardType.Password)
            if (creating) {
                Field(name, { name = it.take(40) }, "Your name")
                Field(passId, { passId = it.take(24) }, "Spokane Course Pass ID (optional)")
                Quiet("A pass ID is kept with your account and is never checked online.")
            }
            YbButton(if (creating) "Create account" else "Sign in", {
                val pw = password
                scope.launch {
                    val ok = viewModel.askNet { if (creating) createAccount(email, pw, name, passId) else signIn(email, pw) }
                    if (ok) password = ""
                }
            }, enabled = email.isNotBlank() && password.isNotEmpty() && (!creating || name.isNotBlank()))
        }
    }
}

@Composable
private fun DetailsCard(viewModel: AppViewModel, state: AppState) {
    var name by remember(state.profile.name) { mutableStateOf(state.profile.name) }
    var passId by remember(state.profile.coursePassID) { mutableStateOf(state.profile.coursePassID ?: "") }
    var range by remember(state.profile.handicapRange) { mutableStateOf(state.profile.handicapRange) }
    YbCard {
        Heading("About you")
        Field(name, { name = it.take(40) }, "Name on scorecards")
        Field(passId, { passId = it.take(24) }, "Spokane Course Pass ID (optional)")
        Label("Handicap range")
        for (group in HandicapRange.entries.chunked(2)) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (r in group) YbChip(r.displayName, r == range, { range = if (range == r) null else r }, Modifier.weight(1f))
                if (group.size == 1) Spacer(Modifier.weight(1f))
            }
        }
        YbButton("Save", { viewModel.net { saveProfileDetails(name, passId, range) } })
    }
}

@Composable
private fun ServerCard(viewModel: AppViewModel, state: AppState) {
    var url by remember(state.settings.apiBaseUrl) { mutableStateOf(state.settings.apiBaseUrl) }
    var error by remember { mutableStateOf<String?>(null) }
    var saved by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    YbCard {
        Heading("Sharing server")
        Quiet("Leave this empty to keep everything on this phone. Nothing is sent anywhere until you add an address.")
        Field(url, { url = it; saved = false; error = null }, "Server address", keyboard = KeyboardType.Uri, error = error)
        YbButton("Save address", {
            scope.launch {
                error = viewModel.ask { setApiBaseUrl(url) }
                saved = error == null
            }
        })
        if (state.heldScores > 0) Quiet("${state.heldScores} unsent scores are kept for a different server. They are not sent here, and they go up if you use that server address again.")
        if (state.heldSignOuts > 0) Quiet("${state.heldSignOuts} sign-outs are waiting for a different server. They are only ever sent to that server.")
        state.storageProblem?.let { Quiet(it) }
        if (saved) Quiet(if (url.isBlank()) "Offline. Nothing leaves this phone." else "Saved. Sign in above to share scores.")
        Rule()
        Quiet("To test against a server on your computer from the Android emulator, use http://10.0.2.2:8080 in a debug build. Real servers must use https.")
    }
}
