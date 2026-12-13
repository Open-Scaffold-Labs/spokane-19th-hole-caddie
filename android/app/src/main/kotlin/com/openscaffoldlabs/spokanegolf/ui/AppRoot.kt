package com.openscaffoldlabs.spokanegolf.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp
import com.openscaffoldlabs.spokanegolf.state.AppViewModel
import com.openscaffoldlabs.spokanegolf.ui.components.Notice
import com.openscaffoldlabs.spokanegolf.ui.components.ProvideLayout
import com.openscaffoldlabs.spokanegolf.ui.layout.FoldLayoutRules
import com.openscaffoldlabs.spokanegolf.ui.layout.Hinge
import com.openscaffoldlabs.spokanegolf.ui.screens.HomeScreen
import com.openscaffoldlabs.spokanegolf.ui.screens.MyBagScreen
import com.openscaffoldlabs.spokanegolf.ui.screens.NineteenthHoleScreen
import com.openscaffoldlabs.spokanegolf.ui.screens.PlayScreen
import com.openscaffoldlabs.spokanegolf.ui.screens.ProfileScreen
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors

/** The five tabs, named as on the iPhone app. */
enum class Tab(val title: String) {
    Home("Home"),
    Play("Play"),
    NineteenthHole("19th Hole"),
    MyBag("My Bag"),
    Profile("Profile"),
}

@Composable
fun AppRoot(viewModel: AppViewModel, hinge: Hinge?, initialTab: Tab = Tab.Home) {
    var tabIndex by rememberSaveable { mutableIntStateOf(initialTab.ordinal) }
    val tab = Tab.entries[tabIndex]
    val state by viewModel.state.collectAsState()

    BoxWithConstraints(Modifier.fillMaxSize()) {
        val layout = FoldLayoutRules.layout(maxWidth.value, hinge)
        ProvideLayout(layout) {
            Scaffold(
                containerColor = YardageColors.Paper,
                bottomBar = { TabBar(tab, layout) { tabIndex = it.ordinal } },
            ) { padding ->
                Column(Modifier.fillMaxSize().padding(padding)) {
                    state.notice?.let {
                        Column(Modifier.padding(start = 16.dp, end = 16.dp, top = 8.dp)) {
                            Notice(it, onDismiss = { viewModel.local { dismissNotice() } })
                        }
                    }
                    when (tab) {
                        Tab.Home -> HomeScreen(viewModel, state, onGoTo = { tabIndex = it.ordinal })
                        Tab.Play -> PlayScreen(viewModel, state)
                        Tab.NineteenthHole -> NineteenthHoleScreen(viewModel, state)
                        Tab.MyBag -> MyBagScreen(viewModel, state)
                        Tab.Profile -> ProfileScreen(viewModel, state)
                    }
                }
            }
        }
    }
}

/**
 * Five items. In two-pane mode the first three sit under the left pane and the last two under the right pane, so no
 * tab lands in the keep-out strip.
 */
@Composable
private fun TabBar(selected: Tab, layout: FoldLayoutRules.Layout, onSelect: (Tab) -> Unit) {
    NavigationBar(containerColor = YardageColors.Sheet, tonalElevation = 0.dp) {
        val items: @Composable androidx.compose.foundation.layout.RowScope.(List<Tab>) -> Unit = { group ->
            for (t in group) {
                NavigationBarItem(
                    selected = t == selected,
                    onClick = { onSelect(t) },
                    icon = { TabGlyph(t, if (t == selected) YardageColors.Booked else YardageColors.QuietInk) },
                    label = { Text(t.title, maxLines = 1) },
                    alwaysShowLabel = true,
                    colors = NavigationBarItemDefaults.colors(
                        selectedIconColor = YardageColors.Booked,
                        selectedTextColor = YardageColors.Booked,
                        unselectedIconColor = YardageColors.QuietInk,
                        unselectedTextColor = YardageColors.QuietInk,
                        indicatorColor = YardageColors.BookedWash,
                    ),
                )
            }
        }
        when (layout) {
            is FoldLayoutRules.Layout.SinglePane -> items(Tab.entries)
            is FoldLayoutRules.Layout.TwoPane -> {
                Row(Modifier.width(layout.leftWidthDp.dp)) { items(Tab.entries.take(3)) }
                Spacer(Modifier.width(layout.gutterWidthDp.dp))
                Row(Modifier.width(layout.rightWidthDp.dp)) { items(Tab.entries.drop(3)) }
            }
        }
    }
}

/** Simple line glyphs drawn on a canvas, so there is no icon library to ship. */
@Composable
private fun TabGlyph(tab: Tab, tint: Color) {
    Canvas(Modifier.size(24.dp)) {
        val w = size.width
        val stroke = Stroke(width = 2.dp.toPx())
        when (tab) {
            Tab.Home -> {
                val p = Path().apply {
                    moveTo(w * 0.12f, w * 0.48f); lineTo(w * 0.5f, w * 0.14f); lineTo(w * 0.88f, w * 0.48f)
                    moveTo(w * 0.22f, w * 0.42f); lineTo(w * 0.22f, w * 0.86f); lineTo(w * 0.78f, w * 0.86f); lineTo(w * 0.78f, w * 0.42f)
                }
                drawPath(p, tint, style = stroke)
            }
            Tab.Play -> {
                drawLine(tint, Offset(w * 0.3f, w * 0.1f), Offset(w * 0.3f, w * 0.9f), strokeWidth = 2.dp.toPx())
                val flag = Path().apply { moveTo(w * 0.3f, w * 0.12f); lineTo(w * 0.85f, w * 0.3f); lineTo(w * 0.3f, w * 0.48f); close() }
                drawPath(flag, tint)
            }
            Tab.NineteenthHole -> {
                val glass = Path().apply {
                    moveTo(w * 0.22f, w * 0.14f); lineTo(w * 0.78f, w * 0.14f); lineTo(w * 0.68f, w * 0.88f); lineTo(w * 0.32f, w * 0.88f); close()
                }
                drawPath(glass, tint, style = stroke)
                drawLine(tint, Offset(w * 0.27f, w * 0.4f), Offset(w * 0.73f, w * 0.4f), strokeWidth = 2.dp.toPx())
            }
            Tab.MyBag -> {
                drawRoundRect(tint, Offset(w * 0.28f, w * 0.12f), Size(w * 0.44f, w * 0.76f), androidx.compose.ui.geometry.CornerRadius(w * 0.1f), style = stroke)
                drawLine(tint, Offset(w * 0.28f, w * 0.38f), Offset(w * 0.72f, w * 0.38f), strokeWidth = 2.dp.toPx())
                drawLine(tint, Offset(w * 0.42f, w * 0.02f), Offset(w * 0.42f, w * 0.14f), strokeWidth = 2.dp.toPx())
                drawLine(tint, Offset(w * 0.58f, w * 0.04f), Offset(w * 0.58f, w * 0.14f), strokeWidth = 2.dp.toPx())
            }
            Tab.Profile -> {
                drawCircle(tint, w * 0.18f, Offset(w * 0.5f, w * 0.3f), style = stroke)
                val body = Path().apply { moveTo(w * 0.16f, w * 0.88f); cubicTo(w * 0.16f, w * 0.5f, w * 0.84f, w * 0.5f, w * 0.84f, w * 0.88f) }
                drawPath(body, tint, style = stroke)
            }
        }
    }
}
