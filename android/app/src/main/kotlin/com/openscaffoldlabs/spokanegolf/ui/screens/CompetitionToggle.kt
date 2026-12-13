package com.openscaffoldlabs.spokanegolf.ui.screens

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import com.openscaffoldlabs.spokanegolf.core.CompetitionMode
import com.openscaffoldlabs.spokanegolf.state.AppState
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.components.ConfirmDialog
import com.openscaffoldlabs.spokanegolf.ui.components.ToggleRow
import kotlinx.coroutines.launch

/** Competition Mode switch. Turning it off during a round asks first. */
@Composable
fun CompetitionToggle(viewModel: AppViewModel, state: AppState) {
    var asking by rememberSaveable { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    ToggleRow(
        label = "Competition Mode",
        detail = "Flat distances only. No club advice. Scores are still saved.",
        checked = state.settings.competitionMode,
        onChange = { on ->
            if (on) {
                viewModel.local { setCompetitionMode(true) }
            } else {
                scope.launch { if (!viewModel.ask { requestCompetitionMode(false) }) asking = true }
            }
        },
    )
    if (asking) {
        ConfirmDialog(
            title = CompetitionMode.TURN_OFF_TITLE,
            message = CompetitionMode.TURN_OFF_MESSAGE,
            confirmText = "Turn it off",
            dismissText = "Keep it on",
            onConfirm = { asking = false; viewModel.local { setCompetitionMode(false) } },
            onDismiss = { asking = false },
        )
    }
}
