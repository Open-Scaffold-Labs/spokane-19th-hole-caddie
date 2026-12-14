package com.openscaffoldlabs.spokanegolf.ui.screens

import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import com.openscaffoldlabs.spokanegolf.core.CompetitionGate
import com.openscaffoldlabs.spokanegolf.state.AppState
import com.openscaffoldlabs.spokanegolf.state.AppViewModel

/**
 * The Swing tab, as on the iPhone: the on-device Swing Coach, or the locked view while Competition Mode is on (USGA Rule
 * 4.3a). The lock comes from core, not from this screen. The Competition Mode badge is drawn once, by the locked view.
 */
@Composable
fun SwingScreen(viewModel: AppViewModel, state: AppState, onBackToPlay: () -> Unit) {
    val locked = CompetitionGate.swingCoachLocked(state.settings.competitionMode)
    // Turning Competition Mode on drops any imported clip, poses and stills from memory.
    LaunchedEffect(locked) {
        if (locked) viewModel.swingCoach.showSample()
    }
    if (locked) {
        SwingCoachLocked(onBack = onBackToPlay, badge = { CompetitionBadge(viewModel, state) })
    } else {
        SwingCoachScreen(viewModel)
    }
}
