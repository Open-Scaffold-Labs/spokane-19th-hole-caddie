package com.openscaffoldlabs.spokanegolf.ui.theme

import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openscaffoldlabs.spokanegolf.R

/** The Yardage Book palette. Flat paper and ink: no blur, no frosted glass, no tonal elevation tint. */
object YardageColors {
    val Paper = Color(0xFFF6F5F2)
    val Sheet = Color(0xFFFFFFFF)
    val Ink = Color(0xFF1A1A1A)
    val QuietInk = Color(0xFF3A3A3A)
    val Booked = Color(0xFF1D4E89)
    val Arrived = Color(0xFF146C43)
    val Now = Color(0xFFC4312E)

    /** A pale ruled line, used for borders and dividers. */
    val Rule = Color(0xFFD9D6CE)

    /** A very light wash of the primary blue for selected chips. */
    val BookedWash = Color(0xFFE6EDF5)
}

val InterFamily = FontFamily(
    Font(R.font.inter_regular, FontWeight.Normal),
    Font(R.font.inter_medium, FontWeight.Medium),
    Font(R.font.inter_semibold, FontWeight.SemiBold),
    Font(R.font.inter_bold, FontWeight.Bold),
)

private val colors: ColorScheme = lightColorScheme(
    primary = YardageColors.Booked,
    onPrimary = Color.White,
    primaryContainer = YardageColors.BookedWash,
    onPrimaryContainer = YardageColors.Booked,
    secondary = YardageColors.QuietInk,
    onSecondary = Color.White,
    secondaryContainer = YardageColors.BookedWash,
    onSecondaryContainer = YardageColors.Ink,
    tertiary = YardageColors.Arrived,
    onTertiary = Color.White,
    background = YardageColors.Paper,
    onBackground = YardageColors.Ink,
    surface = YardageColors.Sheet,
    onSurface = YardageColors.Ink,
    surfaceVariant = YardageColors.Paper,
    onSurfaceVariant = YardageColors.QuietInk,
    surfaceTint = Color.Transparent,
    surfaceBright = YardageColors.Sheet,
    surfaceDim = YardageColors.Paper,
    surfaceContainerLowest = YardageColors.Sheet,
    surfaceContainerLow = YardageColors.Sheet,
    surfaceContainer = YardageColors.Sheet,
    surfaceContainerHigh = YardageColors.Sheet,
    surfaceContainerHighest = YardageColors.Paper,
    error = YardageColors.Now,
    onError = Color.White,
    outline = YardageColors.QuietInk,
    outlineVariant = YardageColors.Rule,
    scrim = Color.Black,
)

private fun style(size: Int, line: Int, weight: FontWeight = FontWeight.Normal) =
    TextStyle(fontFamily = InterFamily, fontWeight = weight, fontSize = size.sp, lineHeight = line.sp, color = YardageColors.Ink)

private val typography = Typography(
    displayLarge = style(40, 48, FontWeight.Bold),
    displayMedium = style(34, 42, FontWeight.Bold),
    displaySmall = style(30, 38, FontWeight.Bold),
    headlineLarge = style(28, 36, FontWeight.Bold),
    headlineMedium = style(24, 32, FontWeight.SemiBold),
    headlineSmall = style(21, 28, FontWeight.SemiBold),
    titleLarge = style(20, 28, FontWeight.SemiBold),
    titleMedium = style(17, 24, FontWeight.SemiBold),
    titleSmall = style(15, 22, FontWeight.SemiBold),
    bodyLarge = style(16, 24),
    bodyMedium = style(14, 21),
    bodySmall = style(12, 18),
    labelLarge = style(14, 20, FontWeight.Medium),
    labelMedium = style(12, 16, FontWeight.Medium),
    labelSmall = style(11, 16, FontWeight.Medium),
)

private val shapes = Shapes(
    extraSmall = RoundedCornerShape(4.dp),
    small = RoundedCornerShape(6.dp),
    medium = RoundedCornerShape(8.dp),
    large = RoundedCornerShape(10.dp),
    extraLarge = RoundedCornerShape(12.dp),
)

@Composable
fun YardageBookTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = colors, typography = typography, shapes = shapes, content = content)
}
