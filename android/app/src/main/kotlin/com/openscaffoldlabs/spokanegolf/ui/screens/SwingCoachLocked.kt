package com.openscaffoldlabs.spokanegolf.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.unit.dp
import com.openscaffoldlabs.spokanegolf.core.swing.SwingCoachAccess
import com.openscaffoldlabs.spokanegolf.ui.components.Body
import com.openscaffoldlabs.spokanegolf.ui.components.Heading
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.ScreenTitle
import com.openscaffoldlabs.spokanegolf.ui.components.TwoPane
import com.openscaffoldlabs.spokanegolf.ui.components.YbOutlineButton
import com.openscaffoldlabs.spokanegolf.ui.components.YbCard
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors

/**
 * What the Swing Coach slot shows while Competition Mode is on: a plain reason and a way back to the hole card. It draws
 * no video, no import control and no analysis. The wording comes from core, the same text the iPhone shows.
 */
@Composable
fun SwingCoachLocked(onBack: () -> Unit, switcher: @Composable ColumnScope.() -> Unit, badge: @Composable () -> Unit) {
    TwoPane(
        left = {
            ScreenTitle("Swing Coach", "Locked in Competition Mode")
            switcher()
            badge()
        },
        right = {
            YbCard(Modifier.semantics { testTag = "swing.locked" }) {
                Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min)) {
                    Box(Modifier.width(3.dp).fillMaxHeight().background(YardageColors.Now))
                    Spacer(Modifier.width(10.dp))
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Heading(SwingCoachAccess.lockedTitle)
                        Body(SwingCoachAccess.lockedMessage)
                        Quiet(SwingCoachAccess.unlockHint)
                        YbOutlineButton("Back to the hole card", onBack)
                    }
                }
            }
        },
    )
}
