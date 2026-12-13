package com.openscaffoldlabs.spokanegolf.ui.components

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.movableContentOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.text.KeyboardOptions
import com.openscaffoldlabs.spokanegolf.ui.layout.FoldLayoutRules
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors

/** The current window layout, set once at the root from the window width and any fold. */
val LocalFoldLayout = compositionLocalOf<FoldLayoutRules.Layout> { FoldLayoutRules.Layout.SinglePane(400f) }

private val MinTouch = FoldLayoutRules.MIN_TOUCH_TARGET_DP.dp

/** One flat sheet with a thin rule. Never place a card inside another card; use [Rule] to divide a card instead. */
@Composable
fun YbCard(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Surface(
        modifier = modifier.fillMaxWidth(),
        color = YardageColors.Sheet,
        shape = RoundedCornerShape(8.dp),
        border = BorderStroke(1.dp, YardageColors.Rule),
        tonalElevation = 0.dp,
        shadowElevation = 0.dp,
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp), content = content)
    }
}

@Composable
fun Rule() = HorizontalDivider(color = YardageColors.Rule, thickness = 1.dp)

@Composable
fun Heading(text: String, modifier: Modifier = Modifier) =
    Text(text, style = MaterialTheme.typography.titleLarge, modifier = modifier)

@Composable
fun Label(text: String, modifier: Modifier = Modifier) =
    Text(text, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = modifier)

@Composable
fun Body(text: String, modifier: Modifier = Modifier, color: androidx.compose.ui.graphics.Color = YardageColors.Ink, align: TextAlign? = null) =
    Text(text, style = MaterialTheme.typography.bodyMedium, color = color, modifier = modifier, textAlign = align)

@Composable
fun Quiet(text: String, modifier: Modifier = Modifier) = Body(text, modifier, YardageColors.QuietInk)

/** A plain, one-line notice with an optional dismiss. Colored text on paper, not a card. */
@Composable
fun Notice(text: String, onDismiss: (() -> Unit)? = null, isProblem: Boolean = false) {
    Row(
        Modifier
            .fillMaxWidth()
            .background(YardageColors.Sheet, RoundedCornerShape(8.dp))
            .border(1.dp, if (isProblem) YardageColors.Now else YardageColors.Rule, RoundedCornerShape(8.dp))
            .padding(start = 14.dp, top = 4.dp, bottom = 4.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, color = if (isProblem) YardageColors.Now else YardageColors.Ink)
        if (onDismiss != null) TextButton(onClick = onDismiss, modifier = Modifier.heightIn(min = MinTouch).widthIn(min = MinTouch)) { Text("OK") }
    }
}

@Composable
fun YbButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, large: Boolean = false) {
    Button(
        onClick = onClick,
        modifier = modifier.heightIn(min = MinTouch).widthIn(min = MinTouch),
        enabled = enabled,
        shape = RoundedCornerShape(8.dp),
        contentPadding = PaddingValues(horizontal = 18.dp, vertical = 10.dp),
        colors = ButtonDefaults.buttonColors(containerColor = YardageColors.Booked, contentColor = androidx.compose.ui.graphics.Color.White),
        elevation = ButtonDefaults.buttonElevation(0.dp, 0.dp, 0.dp, 0.dp, 0.dp),
    ) { Text(text, style = if (large) MaterialTheme.typography.headlineSmall else MaterialTheme.typography.labelLarge) }
}

@Composable
fun YbOutlineButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, danger: Boolean = false, large: Boolean = false) {
    OutlinedButton(
        onClick = onClick,
        modifier = modifier.heightIn(min = MinTouch).widthIn(min = MinTouch),
        enabled = enabled,
        shape = RoundedCornerShape(8.dp),
        contentPadding = PaddingValues(horizontal = 18.dp, vertical = 10.dp),
        border = BorderStroke(1.dp, if (danger) YardageColors.Now else YardageColors.Booked),
        colors = ButtonDefaults.outlinedButtonColors(contentColor = if (danger) YardageColors.Now else YardageColors.Booked),
    ) { Text(text, style = if (large) MaterialTheme.typography.headlineSmall else MaterialTheme.typography.labelLarge) }
}

/** A selectable pill, at least 48dp tall. */
@Composable
fun YbChip(text: String, selected: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier, minWidth: androidx.compose.ui.unit.Dp = MinTouch) {
    Box(
        modifier
            .heightIn(min = MinTouch)
            .widthIn(min = minWidth)
            .background(if (selected) YardageColors.BookedWash else YardageColors.Sheet, RoundedCornerShape(8.dp))
            .border(if (selected) 2.dp else 1.dp, if (selected) YardageColors.Booked else YardageColors.Rule, RoundedCornerShape(8.dp))
            .clickable(role = Role.RadioButton, onClick = onClick)
            .padding(horizontal = 12.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(text, style = MaterialTheme.typography.labelLarge, color = if (selected) YardageColors.Booked else YardageColors.Ink)
    }
}

@Composable
fun ToggleRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit, modifier: Modifier = Modifier, detail: String? = null) {
    Row(
        modifier
            .fillMaxWidth()
            .heightIn(min = MinTouch)
            .toggleable(value = checked, role = Role.Switch, onValueChange = onChange),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f).padding(vertical = 6.dp)) {
            Text(label, style = MaterialTheme.typography.bodyLarge)
            if (detail != null) Quiet(detail)
        }
        Spacer(Modifier.width(12.dp))
        Switch(
            checked = checked,
            onCheckedChange = null,
            colors = SwitchDefaults.colors(
                checkedTrackColor = YardageColors.Arrived,
                checkedThumbColor = androidx.compose.ui.graphics.Color.White,
                uncheckedTrackColor = YardageColors.Paper,
                uncheckedThumbColor = YardageColors.QuietInk,
                uncheckedBorderColor = YardageColors.QuietInk,
            ),
        )
    }
}

@Composable
fun Field(
    value: String,
    onChange: (String) -> Unit,
    label: String,
    modifier: Modifier = Modifier,
    keyboard: KeyboardType = KeyboardType.Text,
    password: Boolean = false,
    error: String? = null,
    singleLine: Boolean = true,
) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { Text(label) },
        modifier = modifier.fillMaxWidth().heightIn(min = 56.dp),
        singleLine = singleLine,
        isError = error != null,
        supportingText = error?.let { { Text(it) } },
        keyboardOptions = KeyboardOptions(keyboardType = keyboard),
        visualTransformation = if (password) PasswordVisualTransformation() else VisualTransformation.None,
        shape = RoundedCornerShape(8.dp),
    )
}

/** A big number with minus and plus buttons, each at least 48dp. A blank value shows an en dash. */
@Composable
fun Stepper(
    value: Int?,
    onChange: (Int) -> Unit,
    min: Int,
    max: Int,
    start: Int,
    modifier: Modifier = Modifier,
    label: String = "",
) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        YbOutlineButton("\u2212", large = true, onClick = { onChange(((value ?: (start + 1)) - 1).coerceIn(min, max)) }, enabled = value == null || value > min, modifier = Modifier.size(MinTouch))
        Box(Modifier.widthIn(min = 56.dp).heightIn(min = MinTouch), contentAlignment = Alignment.Center) {
            Text(value?.toString() ?: "–", style = MaterialTheme.typography.headlineMedium)
        }
        YbButton("+", large = true, onClick = { onChange(((value ?: (start - 1)) + 1).coerceIn(min, max)) }, enabled = value == null || value < max, modifier = Modifier.size(MinTouch))
        if (label.isNotEmpty()) Quiet(label)
    }
}

/**
 * Two columns when the window is wide, one scrolling column when it is narrow. In two-pane mode each pane scrolls
 * on its own and the keep-out strip between them (centered, or on the fold) stays empty.
 */
@Composable
fun TwoPane(
    modifier: Modifier = Modifier,
    left: @Composable ColumnScope.() -> Unit,
    right: @Composable ColumnScope.() -> Unit,
) {
    // The two panes are composed once and moved between the single-column and two-column arrangements, so anything a
    // pane remembers (half-typed text, a scroll position inside it) survives folding and unfolding the device.
    val latestLeft by rememberUpdatedState(left)
    val latestRight by rememberUpdatedState(right)
    val leftPane = remember { movableContentOf<ColumnScope> { scope -> latestLeft(scope) } }
    val rightPane = remember { movableContentOf<ColumnScope> { scope -> latestRight(scope) } }
    when (val layout = LocalFoldLayout.current) {
        is FoldLayoutRules.Layout.SinglePane -> Column(
            modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            leftPane(this)
            rightPane(this)
        }
        is FoldLayoutRules.Layout.TwoPane -> Row(modifier.fillMaxSize()) {
            Column(
                Modifier.width(layout.leftWidthDp.dp).fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) { leftPane(this) }
            Spacer(Modifier.width(layout.gutterWidthDp.dp).fillMaxSize())
            Column(
                Modifier.width(layout.rightWidthDp.dp).fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) { rightPane(this) }
        }
    }
}

@Composable
fun ProvideLayout(layout: FoldLayoutRules.Layout, content: @Composable () -> Unit) =
    CompositionLocalProvider(LocalFoldLayout provides layout, content = content)

@Composable
fun ScreenTitle(title: String, subtitle: String? = null) {
    Column(Modifier.fillMaxWidth().padding(top = 8.dp)) {
        Text(title, style = MaterialTheme.typography.headlineMedium)
        if (subtitle != null) Quiet(subtitle)
        Spacer(Modifier.height(4.dp))
    }
}
