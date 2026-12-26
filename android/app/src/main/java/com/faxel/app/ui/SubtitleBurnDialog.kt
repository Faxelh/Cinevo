package com.faxel.app.ui

import android.graphics.Typeface
import android.media.MediaMetadataRetriever
import android.text.Layout
import android.text.SpannableString
import android.text.Spanned
import android.text.TextPaint
import android.text.style.AbsoluteSizeSpan
import android.text.style.AlignmentSpan
import android.text.style.BackgroundColorSpan
import android.text.style.CharacterStyle
import android.text.style.ForegroundColorSpan
import android.text.style.TypefaceSpan
import android.text.style.UpdateAppearance
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.OverlayEffect
import androidx.media3.effect.OverlaySettings
import androidx.media3.effect.TextOverlay
import androidx.media3.effect.TextureOverlay
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import com.faxel.app.R
import com.faxel.app.data.Prefs
import com.faxel.app.data.SubtitleFormat
import com.faxel.app.data.str
import com.faxel.app.engine.Engine
import com.google.common.collect.ImmutableList
import kotlinx.coroutines.delay
import java.io.File

/** Contour noir autour des lettres, dessiné comme une ombre serrée. */
private class OutlineSpan(private val radius: Float) : CharacterStyle(), UpdateAppearance {
    override fun updateDrawState(tp: TextPaint) {
        tp.setShadowLayer(radius, 0f, 0f, android.graphics.Color.BLACK)
    }
}

/** Les répliques, affichées chacune pendant sa durée, avec le style choisi. */
@UnstableApi
private class CueOverlay(cues: List<SubtitleFormat.Cue>, videoHeight: Int) : TextOverlay() {
    private val starts = cues.map { it.start * 1000 }
    private val ends = cues.map { it.end * 1000 }
    private val texts = arrayOfNulls<SpannableString>(cues.size)
    private val raw = cues.map { SubtitleBurn.plain(it.text) }
    private val blank = SpannableString(" ")
    // Style figé au lancement : l'export lit ces valeurs depuis son propre fil, sans toucher aux réglages.
    private val color = SubtitleColors.argb(Prefs.subtitleColor.value)
    private val fontName = Prefs.subtitleFontName.value
    private val bold = Prefs.subtitleBold.value
    private val outline = Prefs.subtitleOutline.value
    private val background = Prefs.subtitleBgOpacity.value
    private val sizePx = (videoHeight * 0.052f * (Prefs.subtitleTextSize.value.coerceIn(10f, 36f) / 18f)).toInt().coerceAtLeast(18)
    private val settings: OverlaySettings = run {
        val margin = Prefs.subtitleMargin.value / 300f
        when (Prefs.subtitlePosition.value) {
            "top" -> OverlaySettings.Builder().setBackgroundFrameAnchor(0f, 0.86f - margin).setOverlayFrameAnchor(0f, 1f).build()
            "raised" -> OverlaySettings.Builder().setBackgroundFrameAnchor(0f, -0.6f + margin).setOverlayFrameAnchor(0f, -1f).build()
            else -> OverlaySettings.Builder().setBackgroundFrameAnchor(0f, -0.86f + margin).setOverlayFrameAnchor(0f, -1f).build()
        }
    }

    private fun styled(text: String): SpannableString {
        val s = SpannableString(text)
        val all = Spanned.SPAN_INCLUSIVE_EXCLUSIVE
        s.setSpan(AbsoluteSizeSpan(sizePx), 0, text.length, all)
        s.setSpan(ForegroundColorSpan(color), 0, text.length, all)
        s.setSpan(AlignmentSpan.Standard(Layout.Alignment.ALIGN_CENTER), 0, text.length, all)
        val family = when (fontName) {
            "serif" -> "serif"
            "mono" -> "monospace"
            "rounded" -> "sans-serif-medium"
            else -> "sans-serif"
        }
        s.setSpan(TypefaceSpan(family), 0, text.length, all)
        if (bold) s.setSpan(android.text.style.StyleSpan(Typeface.BOLD), 0, text.length, all)
        if (outline > 0.05f) s.setSpan(OutlineSpan(sizePx * 0.06f * outline.coerceAtMost(3f)), 0, text.length, all)
        val bg = (background.coerceIn(0f, 0.9f) * 255).toInt()
        if (bg > 4) s.setSpan(BackgroundColorSpan(bg shl 24), 0, text.length, all)
        return s
    }

    override fun getText(presentationTimeUs: Long): SpannableString {
        // Recherche dichotomique de la réplique affichée à cet instant.
        var lo = 0
        var hi = starts.size - 1
        while (lo <= hi) {
            val mid = (lo + hi) / 2
            if (starts[mid] <= presentationTimeUs) lo = mid + 1 else hi = mid - 1
        }
        val i = hi
        if (i < 0 || presentationTimeUs > ends[i] || raw[i].isBlank()) return blank
        return texts[i] ?: styled(raw[i]).also { texts[i] = it }
    }

    override fun getOverlaySettings(presentationTimeUs: Long): OverlaySettings = settings
}

object SubtitleBurn {
    fun plain(text: String): String = text.replace(Regex("""<[^>]*>|\{[^}]*}"""), "").trim()

    /** « Ma vidéo (sous-titres).mp4 » à côté de l'original, sans écraser un fichier existant. */
    fun target(source: File): File {
        val base = source.nameWithoutExtension + " (" + str(R.string.sb_suffix) + ")"
        var candidate = File(source.parentFile, "$base.mp4")
        var n = 2
        while (candidate.exists()) { candidate = File(source.parentFile, "$base $n.mp4"); n++ }
        return candidate
    }
}

/** Crée une copie de la vidéo avec les sous-titres dans l'image, au style choisi. */
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
fun SubtitleBurnDialog(source: File, cues: List<SubtitleFormat.Cue>, onClose: () -> Unit) {
    val context = LocalContext.current
    var transformer by remember { mutableStateOf<Transformer?>(null) }
    var progress by remember { mutableFloatStateOf(0f) }
    var done by remember { mutableStateOf<File?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var style by remember { mutableStateOf(false) }
    val usable = remember(cues) { cues.filter { it.end > it.start && SubtitleBurn.plain(it.text).isNotBlank() }.sortedBy { it.start } }
    val running = transformer != null
    var making by remember { mutableStateOf<File?>(null) }

    /** Annulé : la copie à moitié faite ne reste pas dans la bibliothèque. */
    fun abandon() {
        transformer?.cancel()
        transformer = null
        making?.delete()
    }

    KeepScreenOn(transformer != null)
    LaunchedEffect(transformer) {
        val current = transformer ?: return@LaunchedEffect
        val holder = ProgressHolder()
        while (transformer === current) {
            if (current.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) progress = holder.progress / 100f
            delay(250)
        }
    }
    DisposableEffect(Unit) { onDispose { if (transformer != null) abandon() } }

    AlertDialog(
        onDismissRequest = { if (!running) onClose() },
        title = { Text(str(R.string.sb_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(str(R.string.sb_intro), color = Muted, fontSize = 13.sp)
                Text(
                    if (usable.isEmpty()) str(R.string.sb_none) else str(R.string.sb_count, usable.size),
                    color = if (usable.isEmpty()) androidx.compose.ui.graphics.Color(0xFFFF9F0A) else Ink,
                )
                OutlinedButton(onClick = { style = true }, enabled = !running) { Text(str(R.string.ss_title)) }
                when {
                    running -> {
                        Text(str(R.string.sb_progress, (progress * 100).toInt()), color = Ink)
                        LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
                    }
                    done != null -> Text(str(R.string.sb_done, done!!.name), color = androidx.compose.ui.graphics.Color(0xFF34C759))
                    error != null -> Text(error!!, color = androidx.compose.ui.graphics.Color(0xFFFF9F0A))
                }
                Text(str(R.string.sb_kept), color = Muted, fontSize = 12.sp)
            }
        },
        confirmButton = {
            when {
                running -> TextButton(onClick = { abandon() }) { Text(str(R.string.cancel)) }
                done != null -> TextButton(onClick = onClose) { Text(str(R.string.close)) }
                else -> TextButton(enabled = usable.isNotEmpty(), onClick = {
                    error = null
                    val target = SubtitleBurn.target(source)
                    making = target
                    try {
                        val height = runCatching {
                            val r = MediaMetadataRetriever()
                            try {
                                r.setDataSource(source.absolutePath)
                                val w = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 1080
                                val h = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 1920
                                // Le petit côté de l'image fixe la taille du texte.
                                maxOf(minOf(w, h), 1)
                            } finally {
                                runCatching { r.release() }
                            }
                        }.getOrDefault(1080)
                        val overlays = ImmutableList.of<TextureOverlay>(CueOverlay(usable, height))
                        val edited = EditedMediaItem.Builder(MediaItem.fromUri(android.net.Uri.fromFile(source)))
                            .setEffects(Effects(emptyList(), listOf(OverlayEffect(overlays))))
                            .build()
                        val composition = Composition.Builder(listOf(androidx.media3.transformer.EditedMediaItemSequence(listOf(edited)))).build()
                        val built = Transformer.Builder(context)
                            .setVideoMimeType(MimeTypes.VIDEO_H264)
                            .setAudioMimeType(MimeTypes.AUDIO_AAC)
                            .addListener(object : Transformer.Listener {
                                override fun onCompleted(composition: Composition, result: ExportResult) {
                                    transformer = null
                                    done = target
                                    runCatching { Engine.rescan() }
                                }
                                override fun onError(composition: Composition, result: ExportResult, exception: ExportException) {
                                    transformer = null
                                    target.delete()
                                    error = exception.localizedMessage ?: str(R.string.ve_failed)
                                }
                            })
                            .build()
                        transformer = built
                        built.start(composition, target.absolutePath)
                    } catch (failure: Exception) {
                        transformer = null
                        target.delete()
                        error = failure.localizedMessage ?: str(R.string.ve_failed)
                    }
                }) { Text(str(R.string.sb_create)) }
            }
        },
        dismissButton = { if (!running && done == null) TextButton(onClick = onClose) { Text(str(R.string.close)) } },
    )
    if (style) SubtitleStyleDialog { style = false }
}
