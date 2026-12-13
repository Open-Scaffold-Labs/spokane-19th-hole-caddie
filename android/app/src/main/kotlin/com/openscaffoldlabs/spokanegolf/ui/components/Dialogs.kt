package com.openscaffoldlabs.spokanegolf.ui.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.openscaffoldlabs.spokanegolf.core.QrEncoder
import com.openscaffoldlabs.spokanegolf.ui.theme.YardageColors

@Composable
fun ConfirmDialog(
    title: String,
    message: String,
    confirmText: String,
    dismissText: String = "Cancel",
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = YardageColors.Sheet,
        tonalElevation = 0.dp,
        title = { Text(title) },
        text = { Text(message) },
        confirmButton = { YbButton(confirmText, onClick = onConfirm) },
        dismissButton = { YbOutlineButton(dismissText, onClick = onDismiss) },
    )
}

/** A QR code drawn from the core encoder on a canvas. Dark modules on white with a four-module quiet zone. */
@Composable
fun QrView(text: String, modifier: Modifier = Modifier, sizeDp: Int = 200) {
    val code = remember(text) { runCatching { QrEncoder.encode(text) }.getOrNull() }
    if (code == null) {
        Quiet("This link is too long to draw as a code. Use the share button instead.", modifier)
        return
    }
    Box(
        modifier
            .size(sizeDp.dp)
            .background(Color.White)
            .semantics { contentDescription = "QR code that opens the join link" },
        contentAlignment = Alignment.Center,
    ) {
        Canvas(Modifier.size(sizeDp.dp)) {
            val modules = code.size + 8
            val cell = size.width / modules
            for (r in 0 until code.size) for (c in 0 until code.size) {
                if (code[r, c]) {
                    drawRect(
                        YardageColors.Ink,
                        Offset((c + 4) * cell, (r + 4) * cell),
                        Size(cell + 0.5f, cell + 0.5f),
                    )
                }
            }
        }
    }
}
