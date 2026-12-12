package com.faxel.app.ui

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import com.faxel.app.data.Prefs

fun colorFromHex(hex: String): Color {
    val value = hex.trim().removePrefix("#").toLongOrNull(16) ?: 0x0EA5E9L
    return Color(0xFF000000L or value)
}

val accent: Color get() = colorFromHex(Prefs.accent.value)

val Surface1 = Color(0xFF15151B)
val Surface2 = Color(0xFF1E1E26)
val Muted = Color(0xFF9A9AA8)

val gradients = listOf(
    listOf(Color(0xFF0EA5E9), Color(0xFF00C7BE)),
    listOf(Color(0xFF0A84FF), Color(0xFF00C7BE)),
    listOf(Color(0xFFFF9500), Color(0xFFFF375F)),
    listOf(Color(0xFF34C759), Color(0xFF30B0C7)),
    listOf(Color(0xFF155EEF), Color(0xFF0A84FF)),
)

fun gradientFor(seed: String): List<Color> = gradients[(seed.hashCode() and 0x7fffffff) % gradients.size]

@Composable
fun FaxelTheme(content: @Composable () -> Unit) {
    val main = accent
    val density = androidx.compose.ui.platform.LocalDensity.current
    val scale = com.faxel.app.data.Prefs.textScale.value.coerceIn(0.8f, 1.4f)
    androidx.compose.runtime.CompositionLocalProvider(
        androidx.compose.ui.platform.LocalDensity provides androidx.compose.ui.unit.Density(density.density, density.fontScale * scale),
    ) {
    MaterialTheme(
        typography = appTypography(com.faxel.app.data.Prefs.appFont.value),
        colorScheme = darkColorScheme(
            primary = main,
            secondary = main,
            tertiary = main,
            background = Color(0xFF0B0B0F),
            surface = Surface1,
            surfaceVariant = Surface2,
            surfaceContainer = Surface1,
            surfaceContainerHigh = Surface2,
            surfaceContainerHighest = Color(0xFF26262F),
            onBackground = Color.White,
            onSurface = Color.White,
            onPrimary = Color.White,
        ),
        content = content,
    )
    }
}

/** Police choisie dans les Réglages, appliquée à tous les textes de l'app. */
fun appTypography(name: String): androidx.compose.material3.Typography {
    val base = androidx.compose.material3.Typography()
    fun sys(name: String) = androidx.compose.ui.text.font.FontFamily(
        android.graphics.Typeface.create(name, android.graphics.Typeface.NORMAL),
    )
    val family = when (name) {
        "serif" -> androidx.compose.ui.text.font.FontFamily.Serif
        "mono" -> androidx.compose.ui.text.font.FontFamily.Monospace
        "cursive" -> androidx.compose.ui.text.font.FontFamily.Cursive
        "condensed" -> sys("sans-serif-condensed")
        "condensed_light" -> sys("sans-serif-condensed-light")
        "condensed_medium" -> sys("sans-serif-condensed-medium")
        "light" -> sys("sans-serif-light")
        "thin" -> sys("sans-serif-thin")
        "medium" -> sys("sans-serif-medium")
        "black" -> sys("sans-serif-black")
        "smallcaps" -> sys("sans-serif-smallcaps")
        "casual" -> sys("casual")
        "serif_mono" -> sys("serif-monospace")
        else -> return base
    }
    return base.copy(
        displayLarge = base.displayLarge.copy(fontFamily = family),
        displayMedium = base.displayMedium.copy(fontFamily = family),
        displaySmall = base.displaySmall.copy(fontFamily = family),
        headlineLarge = base.headlineLarge.copy(fontFamily = family),
        headlineMedium = base.headlineMedium.copy(fontFamily = family),
        headlineSmall = base.headlineSmall.copy(fontFamily = family),
        titleLarge = base.titleLarge.copy(fontFamily = family),
        titleMedium = base.titleMedium.copy(fontFamily = family),
        titleSmall = base.titleSmall.copy(fontFamily = family),
        bodyLarge = base.bodyLarge.copy(fontFamily = family),
        bodyMedium = base.bodyMedium.copy(fontFamily = family),
        bodySmall = base.bodySmall.copy(fontFamily = family),
        labelLarge = base.labelLarge.copy(fontFamily = family),
        labelMedium = base.labelMedium.copy(fontFamily = family),
        labelSmall = base.labelSmall.copy(fontFamily = family),
    )
}
