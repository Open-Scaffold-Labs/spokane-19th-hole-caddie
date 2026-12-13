package com.openscaffoldlabs.spokanegolf.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.openscaffoldlabs.spokanegolf.core.BagEntry
import com.openscaffoldlabs.spokanegolf.core.Club
import com.openscaffoldlabs.spokanegolf.core.DefaultBag
import com.openscaffoldlabs.spokanegolf.core.HandicapRange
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
fun MyBagScreen(viewModel: AppViewModel, state: AppState) {
    TwoPane(
        left = {
            ScreenTitle("My Bag", "How far each club carries")
            YbCard {
                Heading("Starting bag")
                Quiet("Pick your handicap range and how far you hit a driver. This fills in estimates you can fix below.")
                var range by rememberSaveable { mutableStateOf(state.profile.handicapRange ?: HandicapRange.ELEVEN_TO_FIFTEEN) }
                var driver by rememberSaveable { mutableStateOf("230") }
                for (pair in HandicapRange.entries.chunked(2)) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        for (r in pair) YbChip(r.displayName, r == range, { range = r }, Modifier.weight(1f))
                        if (pair.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
                Field(driver, { driver = it.filter(Char::isDigit).take(3) }, "Driver carry in yards", keyboard = KeyboardType.Number)
                val yards = driver.toIntOrNull()
                val ok = yards != null && yards in DefaultBag.DRIVER_RANGE
                if (!ok) Quiet("Driver carry should be ${DefaultBag.DRIVER_RANGE.first} to ${DefaultBag.DRIVER_RANGE.last} yards.")
                YbOutlineButton("Build a starting bag", { viewModel.local { resetBag(range, yards!!) } }, enabled = ok)
            }
            YbCard {
                Heading("Keep it on your account")
                Quiet(
                    if (state.signedIn) "Your bag is saved on this phone. Save it to your account to use it on other devices."
                    else "Your bag is saved on this phone. Sign in from Profile to keep it on your account.",
                )
                YbButton("Save bag to my account", { viewModel.net { syncBag() } }, enabled = state.signedIn && state.isOnline)
            }
        },
        right = {
            YbCard {
                Heading("Clubs")
                Quiet("Carry is how far the ball flies in the air, in yards. A putter has no carry. Estimates are marked.")
                for (entry in state.profile.bag) {
                    Rule()
                    ClubRow(viewModel, entry)
                }
                val missing = Club.entries.filter { c -> state.profile.bag.none { it.club == c } }
                if (missing.isNotEmpty()) {
                    Rule()
                    Label("Add a club")
                    for (group in missing.chunked(3)) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            for (c in group) YbChip(c.displayName, false, { viewModel.local { addClub(c) } }, Modifier.weight(1f))
                            repeat(3 - group.size) { Spacer(Modifier.weight(1f)) }
                        }
                    }
                }
            }
        },
    )
}

@Composable
private fun ClubRow(viewModel: AppViewModel, entry: BagEntry) {
    var text by remember(entry.club) { mutableStateOf(entry.carryYards?.toString() ?: "") }
    var error by remember(entry.club) { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically) {
        Body(entry.club.displayName + if (entry.isEstimate) " (est.)" else "", Modifier.weight(1f))
        if (entry.club.isPutter) {
            Quiet("No carry")
        } else {
            Field(
                text, { v ->
                    val digits = v.filter(Char::isDigit).take(3)
                    text = digits
                    scope.launch { error = viewModel.ask { setCarry(entry.club, digits) } }
                },
                "Yards", Modifier.width(112.dp), keyboard = KeyboardType.Number, error = error,
            )
            Spacer(Modifier.width(8.dp))
            YbOutlineButton("Remove", { viewModel.local { removeClub(entry.club) } })
        }
    }
}
