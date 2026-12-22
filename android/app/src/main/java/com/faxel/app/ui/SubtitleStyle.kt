package com.faxel.app.ui

import android.graphics.Typeface
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.SubtitleView
import com.faxel.app.R
import com.faxel.app.data.Prefs
import kotlin.math.roundToInt

/** Style des sous-titres : styles tout faits, police, graisse, fond, contour et position. */
object SubtitleStyle {
    data class Preset(val id: String, val name: Int, val font: String, val bold: Boolean, val color: String, val background: Float, val outline: Float)

    val presets = listOf(
        Preset("netflix", R.string.ss_netflix, "system", true, "white", 0f, 1.4f),
        Preset("cinema", R.string.ss_cinema, "system", true, "yellow", 0f, 1.2f),
        Preset("box", R.string.ss_box, "system", false, "white", 0.75f, 0f),
        Preset("outline", R.string.ss_outline, "rounded", true, "white", 0f, 2.6f),
        Preset("minimal", R.string.ss_minimal, "system", false, "white", 0f, 0.6f),
        Preset("classic", R.string.ss_classic, "serif", false, "white", 0.35f, 0.8f),
        Preset("typewriter", R.string.ss_typewriter, "mono", false, "white", 0.55f, 0.5f),
    )

    val fonts = listOf("system" to R.string.ss_font_system, "rounded" to R.string.ss_font_rounded,
        "serif" to R.string.ss_font_serif, "mono" to R.string.ss_font_mono)

    val positions = listOf("bottom" to R.string.ss_pos_bottom, "raised" to R.string.ss_pos_raised, "top" to R.string.ss_pos_top)

    fun apply(p: Preset) {
        Prefs.subtitlePreset.value = p.id
        Prefs.subtitleFontName.value = p.font
        Prefs.subtitleBold.value = p.bold
        Prefs.subtitleColor.value = p.color
        Prefs.subtitleBgOpacity.value = p.background
        Prefs.subtitleOutline.value = p.outline
    }

    private fun typeface(): Typeface {
        val base = when (Prefs.subtitleFontName.value) {
            "rounded" -> Typeface.create("sans-serif-medium", Typeface.NORMAL)
            "serif" -> Typeface.SERIF
            "mono" -> Typeface.MONOSPACE
            else -> Typeface.DEFAULT
        }
        return Typeface.create(base, if (Prefs.subtitleBold.value) Typeface.BOLD else Typeface.NORMAL)
    }

    fun family(): FontFamily = when (Prefs.subtitleFontName.value) {
        "serif" -> FontFamily.Serif
        "mono" -> FontFamily.Monospace
        else -> FontFamily.SansSerif
    }

    /** Applique le style au lecteur Media3. */
    /** `boost` : image claire derrière les sous-titres, un fond discret est ajouté (lisibilité automatique). */
    fun applyTo(view: SubtitleView, boost: Boolean = false, controlsShown: Boolean = false) {
        val outline = Prefs.subtitleOutline.value
        val edge = when {
            outline < 0.1f -> CaptionStyleCompat.EDGE_TYPE_NONE
            outline < 1f -> CaptionStyleCompat.EDGE_TYPE_DROP_SHADOW
            else -> CaptionStyleCompat.EDGE_TYPE_OUTLINE
        }
        val opacity = Prefs.subtitleBgOpacity.value.coerceIn(0f, 0.9f).let { if (boost) maxOf(it, 0.42f) else it }
        val alpha = (opacity * 255).roundToInt()
        view.setStyle(
            CaptionStyleCompat(
                SubtitleColors.argb(Prefs.subtitleColor.value),
                alpha shl 24,
                android.graphics.Color.TRANSPARENT,
                edge,
                android.graphics.Color.BLACK,
                typeface(),
            )
        )
        val margin = Prefs.subtitleMargin.value / 1000f
        view.setBottomPaddingFraction(
            when (Prefs.subtitlePosition.value) {
                "top" -> (0.78f - margin).coerceAtLeast(0.5f)
                "raised" -> 0.22f + margin
                else -> 0.08f + margin
            // Commandes du lecteur affichées : les sous-titres remontent au-dessus de la barre
            // de lecture au lieu d'être cachés dessous (comme sur iPhone et Netflix).
            } + if (controlsShown && Prefs.subtitlePosition.value != "top") 0.12f else 0f
        )
    }
}

/** Fenêtre de réglage du style, avec un aperçu en direct. */
@Composable
fun SubtitleStyleDialog(onDismiss: () -> Unit) {
    val accent = MaterialTheme.colorScheme.primary
    fun custom() { Prefs.subtitlePreset.value = "custom" }
    AlertDialog(
        onDismissRequest = onDismiss,
        confirmButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.close)) } },
        title = { Text(stringResource(R.string.ss_title)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                SubtitlePreview()
                Spacer(Modifier.height(12.dp))
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    SubtitleStyle.presets.forEach { p ->
                        val on = Prefs.subtitlePreset.value == p.id
                        Text(
                            stringResource(p.name),
                            color = if (on) Color.Black else Ink,
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold,
                            modifier = Modifier.clip(RoundedCornerShape(50))
                                .background(if (on) accent else Ink.copy(alpha = 0.1f))
                                .clickable { SubtitleStyle.apply(p) }
                                .padding(horizontal = 12.dp, vertical = 7.dp),
                        )
                    }
                }
                Spacer(Modifier.height(12.dp))
                StyleLabel(stringResource(R.string.ss_font))
                Chips(SubtitleStyle.fonts, Prefs.subtitleFontName.value, accent) { Prefs.subtitleFontName.value = it; custom() }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.ss_bold), color = Ink, modifier = Modifier.weight(1f))
                    Switch(checked = Prefs.subtitleBold.value, onCheckedChange = { Prefs.subtitleBold.value = it; custom() })
                }
                StyleLabel(stringResource(R.string.subtitle_color))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    SubtitleColors.all.forEach { (id, argb) ->
                        val chosen = Prefs.subtitleColor.value == id
                        Box(
                            Modifier.size(26.dp).clip(CircleShape).background(Color(argb))
                                .border(if (chosen) 3.dp else 1.dp, if (chosen) accent else Color.Gray, CircleShape)
                                .clickable { Prefs.subtitleColor.value = id; custom() },
                        )
                    }
                }
                StyleSlider(stringResource(R.string.subtitle_text_size), Prefs.subtitleTextSize.value, 10f..36f, "${Prefs.subtitleTextSize.value.roundToInt()}") {
                    Prefs.subtitleTextSize.value = it.roundToInt().toFloat()
                }
                val bg = Prefs.subtitleBgOpacity.value
                StyleSlider(stringResource(R.string.ss_background), bg, 0f..0.9f,
                    if (bg < 0.02f) stringResource(R.string.ss_none) else "${(bg * 100).roundToInt()} %") {
                    Prefs.subtitleBgOpacity.value = it; custom()
                }
                val ol = Prefs.subtitleOutline.value
                StyleSlider(stringResource(R.string.ss_outline_level), ol, 0f..3f,
                    if (ol < 0.1f) stringResource(R.string.ss_none) else String.format(java.util.Locale.getDefault(), "%.1f", ol)) {
                    Prefs.subtitleOutline.value = it; custom()
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.ss_auto_contrast), color = Ink, modifier = Modifier.weight(1f))
                    Switch(checked = Prefs.subtitleAutoContrast.value, onCheckedChange = { Prefs.subtitleAutoContrast.value = it })
                }
                StyleLabel(stringResource(R.string.ss_position))
                Chips(SubtitleStyle.positions, Prefs.subtitlePosition.value, accent) { Prefs.subtitlePosition.value = it }
                StyleSlider(stringResource(R.string.ss_margin), Prefs.subtitleMargin.value, 0f..120f, "${Prefs.subtitleMargin.value.roundToInt()}") {
                    Prefs.subtitleMargin.value = (it / 5f).roundToInt() * 5f
                }
            }
        },
    )
}

@Composable
private fun StyleLabel(text: String) {
    Text(text, color = Muted, fontSize = 13.sp, modifier = Modifier.padding(top = 10.dp, bottom = 6.dp))
}

@Composable
private fun Chips(items: List<Pair<String, Int>>, selected: String, accent: Color, onPick: (String) -> Unit) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        items.forEach { (id, label) ->
            val on = selected == id
            Text(
                stringResource(label), fontSize = 13.sp,
                color = if (on) Color.Black else Ink,
                modifier = Modifier.clip(RoundedCornerShape(50))
                    .background(if (on) accent else Ink.copy(alpha = 0.1f))
                    .clickable { onPick(id) }
                    .padding(horizontal = 12.dp, vertical = 6.dp),
            )
        }
    }
}

@Composable
private fun StyleSlider(title: String, value: Float, range: ClosedFloatingPointRange<Float>, text: String, onChange: (Float) -> Unit) {
    Column(Modifier.padding(top = 8.dp)) {
        Row {
            Text(title, color = Ink, modifier = Modifier.weight(1f))
            Text(text, color = Muted)
        }
        Slider(value = value.coerceIn(range.start, range.endInclusive), onValueChange = onChange, valueRange = range)
    }
}

@Composable
private fun SubtitlePreview() {
    val top = Prefs.subtitlePosition.value == "top"
    val raised = Prefs.subtitlePosition.value == "raised"
    val outline = Prefs.subtitleOutline.value
    Box(
        Modifier.fillMaxWidth().height(150.dp).clip(RoundedCornerShape(12.dp))
            .background(Brush.linearGradient(listOf(Color(0xFF2E4766), Color(0xFF9E734D)))),
        contentAlignment = if (top) Alignment.TopCenter else Alignment.BottomCenter,
    ) {
        Text(
            stringResource(R.string.ss_sample),
            style = TextStyle(
                color = Color(SubtitleColors.argb(Prefs.subtitleColor.value)),
                fontSize = Prefs.subtitleTextSize.value.coerceIn(10f, 36f).sp,
                fontFamily = SubtitleStyle.family(),
                fontWeight = if (Prefs.subtitleBold.value) FontWeight.Bold else FontWeight.Medium,
                textAlign = TextAlign.Center,
                shadow = if (outline < 0.1f) null else Shadow(Color.Black, blurRadius = outline * 4f),
            ),
            modifier = Modifier
                .padding(horizontal = 14.dp)
                .padding(top = if (top) (10 + Prefs.subtitleMargin.value * 0.3f).dp else 0.dp,
                    bottom = if (top) 0.dp else (10 + Prefs.subtitleMargin.value * 0.3f + if (raised) 28 else 0).dp)
                .clip(RoundedCornerShape(6.dp))
                .background(Color.Black.copy(alpha = Prefs.subtitleBgOpacity.value))
                .padding(horizontal = 8.dp, vertical = 3.dp),
        )
    }
}
