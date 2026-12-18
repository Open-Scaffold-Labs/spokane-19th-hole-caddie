package com.openscaffoldlabs.spokanegolf.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openscaffoldlabs.spokanegolf.ui.components.Heading
import com.openscaffoldlabs.spokanegolf.ui.components.Quiet
import com.openscaffoldlabs.spokanegolf.ui.components.Rule
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors

/**
 * Tools drawer for the Play hole: Map Layers, Green Maps, Distance Arcs, Track Shot and Voice Notes, each with a pin
 * toggle that adds or removes the feature from the map. Track Shot stays unavailable because location stays off.
 * Matches the iPhone's Tools drawer.
 */
@Composable
fun PlayToolsDrawer(
    useSketchMap: Boolean,
    onToggleSketchMap: () -> Unit,
    showDistanceArcs: Boolean,
    onToggleDistanceArcs: () -> Unit,
    showGreenMapsButton: Boolean,
    onToggleGreenMapsButton: () -> Unit,
    competitionMode: Boolean,
    onOpenGreenMaps: () -> Unit,
    onVoiceNotes: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(modifier.fillMaxWidth().testTag("play.tools.drawer"), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Heading("Tools")
        Quiet("Use the pin to add or remove a feature from the map.")

        ToolRow(
            title = "Map Layers",
            detail = "Switch between satellite and illustrated maps. Illustrated works offline.",
            pinned = !useSketchMap,
            pinEnabled = true,
            id = "mapLayers",
            onPin = onToggleSketchMap,
            action = onToggleSketchMap,
        )
        ToolRow(
            title = "Green Maps",
            detail = if (competitionMode) "Hidden in Competition Mode." else "3D Green and Heatmaps for approach shots and putt breaks.",
            pinned = showGreenMapsButton,
            pinEnabled = !competitionMode,
            id = "greenMaps",
            onPin = onToggleGreenMapsButton,
            action = onOpenGreenMaps,
        )
        ToolRow(
            title = "Distance Arcs",
            detail = "Yardage arcs to the middle of the green.",
            pinned = showDistanceArcs,
            pinEnabled = true,
            id = "distanceArcs",
            onPin = onToggleDistanceArcs,
            action = onToggleDistanceArcs,
        )
        ToolRow(
            title = "Track Shot",
            detail = "Unavailable: shot tracking would need device location, which stays off.",
            pinned = false,
            pinEnabled = false,
            id = "trackShot",
            onPin = {},
            action = {},
            enabled = false,
        )
        ToolRow(
            title = "Voice Notes",
            detail = "Hold to speak a note for this hole. Transcribed on this phone.",
            pinned = false,
            pinEnabled = false,
            id = "voiceNotes",
            onPin = {},
            action = onVoiceNotes,
        )
    }
}

@Composable
private fun ToolRow(
    title: String,
    detail: String,
    pinned: Boolean,
    pinEnabled: Boolean,
    id: String,
    onPin: () -> Unit,
    action: () -> Unit,
    enabled: Boolean = true,
) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(
                Modifier.size(width = 44.dp, height = 52.dp)
                    .background(if (pinned) YardageColors.Booked else YardageColors.Sheet, RoundedCornerShape(8.dp))
                    .border(1.dp, YardageColors.Rule, RoundedCornerShape(8.dp))
                    .alpha(if (pinEnabled) 1f else 0.4f)
                    .clickable(enabled = pinEnabled, role = Role.Button, onClick = onPin)
                    .testTag("play.tools.pin.$id")
                    .semantics { contentDescription = if (pinned) "Unpin $title" else "Pin $title" },
                contentAlignment = Alignment.Center,
            ) {
                Text(if (pinned) "●" else "○", color = if (pinned) YardageColors.Sheet else YardageColors.Booked, fontSize = 16.sp)
            }
            Row(
                Modifier.weight(1f).heightIn(min = 52.dp).clickable(enabled = enabled, role = Role.Button, onClick = action)
                    .testTag("play.tools.row.$id"),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(title, fontWeight = FontWeight.SemiBold, fontSize = 17.sp, color = YardageColors.Ink)
                    Quiet(detail)
                }
                Spacer(Modifier.width(6.dp))
                Text("›", color = YardageColors.QuietInk, fontSize = 18.sp)
            }
        }
        Rule()
    }
}
