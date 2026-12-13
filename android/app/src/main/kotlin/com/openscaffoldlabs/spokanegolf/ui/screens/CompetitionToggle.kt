package com.openscaffoldlabs.spokanegolf.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.openscaffoldlabs.spokanegolf.core.CompetitionGate
import com.openscaffoldlabs.spokanegolf.core.CompetitionMode
import com.openscaffoldlabs.spokanegolf.state.AppState
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.components.ConfirmDialog
import com.openscaffoldlabs.spokanegolf.ui.components.ToggleRow
import com.openscaffoldlabs.spokanegolf.ui.layout.FoldLayoutRules
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors
import kotlinx.coroutines.launch

/**
 * The one way to turn Competition Mode off from a screen: returns the action to run. When a round is under way it opens
 * the same confirm dialog the Profile switch uses, so the switch and the badge cannot disagree.
 */
@Composable
fun rememberCompetitionOffAction(viewModel: AppViewModel): () -> Unit {
    var asking by rememberSaveable { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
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
    return { scope.launch { if (!viewModel.ask { requestCompetitionMode(false) }) asking = true } }
}

/** Competition Mode switch. Turning it off during a round asks first. */
@Composable
fun CompetitionToggle(viewModel: AppViewModel, state: AppState) {
    val turnOff = rememberCompetitionOffAction(viewModel)
    ToggleRow(
        label = "Competition Mode",
        detail = "Flat distances only. No club advice, no Swing Coach. Scores are still saved.",
        checked = state.settings.competitionMode,
        onChange = { on -> if (on) viewModel.local { setCompetitionMode(true) } else turnOff() },
    )
}

/**
 * The badge shown on Play, the Voice Caddie and Swing Coach while Competition Mode is on. Tapping it turns the mode off
 * through the same confirm dialog as the switch. Shows nothing when the mode is off.
 */
@Composable
fun CompetitionBadge(viewModel: AppViewModel, state: AppState, modifier: Modifier = Modifier, compact: Boolean = false) {
    if (!state.settings.competitionMode) return
    val turnOff = rememberCompetitionOffAction(viewModel)
    CompetitionBadgeContent(onTap = turnOff, modifier = modifier, compact = compact)
}

@Composable
fun CompetitionBadgeContent(onTap: () -> Unit, modifier: Modifier = Modifier, compact: Boolean = false) {
    val shape = RoundedCornerShape(8.dp)
    Row(
        modifier
            .fillMaxWidth()
            .heightIn(min = FoldLayoutRules.MIN_TOUCH_TARGET_DP.dp)
            .background(YardageColors.Sheet, shape)
            .border(2.dp, YardageColors.Now, shape)
            .clickable(role = Role.Button, onClick = onTap)
            .semantics { contentDescription = CompetitionGate.BADGE_DESCRIPTION }
            .padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Column(Modifier.weight(1f)) {
            Text(CompetitionGate.BADGE_TITLE, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Bold, color = YardageColors.Now)
            if (!compact) Text(CompetitionGate.BADGE_DETAIL, style = MaterialTheme.typography.bodySmall, color = YardageColors.QuietInk)
        }
        Text(CompetitionGate.BADGE_ACTION, style = MaterialTheme.typography.labelMedium, color = YardageColors.QuietInk, modifier = Modifier.padding(start = 8.dp))
    }
}
