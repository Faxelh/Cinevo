package com.faxel.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.data.Prefs
import com.faxel.app.engine.Engine

/** « Vidéo ou audio ? » avant un téléchargement lancé du navigateur ou de la recherche, comme sur iPhone. */
object FormatAsk {
    class Request(val url: String, val title: String, val platform: String?, val started: () -> Unit)

    var request by mutableStateOf<Request?>(null)
        private set

    fun start(url: String, title: String, platform: String? = null, started: () -> Unit = {}) {
        val asked = Request(url, title, platform, started)
        if (Prefs.askFormat.value) request = asked else launch(asked, Prefs.defaultMedia.value, Prefs.defaultQuality.value)
    }

    fun launch(asked: Request, media: String, quality: String) {
        Engine.download(listOf(Triple(asked.url, asked.title, asked.platform)), media, if (media == "audio") BEST else quality)
        request = null
        asked.started()
    }

    fun close() { request = null }

    /** Un site de musique propose d'abord le son. */
    fun suggested(url: String): String =
        if (listOf("soundcloud.com", "music.youtube.com", "bandcamp.com", "audiomack.com").any { it in url.lowercase() }) "audio" else Prefs.defaultMedia.value
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FormatSheet() {
    val asked = FormatAsk.request ?: return
    var media by remember(asked) { mutableStateOf(FormatAsk.suggested(asked.url)) }
    var quality by remember(asked) { mutableStateOf(Prefs.defaultQuality.value) }
    var always by remember(asked) { mutableStateOf(true) }
    ModalBottomSheet(onDismissRequest = { FormatAsk.close() }, containerColor = Surface1) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp).padding(bottom = 28.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Text(asked.title.ifBlank { asked.url }, color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            MediaButtons(media) { media = it }
            if (media == "video") QualityRow(quality, null) { quality = it }
            Row(Modifier.fillMaxWidth().clickable { always = !always }, verticalAlignment = Alignment.CenterVertically) {
                Checkbox(always, { always = it })
                Text(stringResource(R.string.fmt_ask), color = Ink, fontSize = 14.sp)
            }
            Button(
                onClick = {
                    // Sans la question, ce choix devient celui des prochains téléchargements.
                    if (!always) { Prefs.askFormat.value = false; Prefs.defaultMedia.value = media; DownloadModel.media = media }
                    if (media == "video") { Prefs.defaultQuality.value = quality; DownloadModel.quality = quality }
                    FormatAsk.launch(asked, media, quality)
                },
                modifier = Modifier.fillMaxWidth().height(52.dp),
                shape = RoundedCornerShape(16.dp),
            ) {
                Icon(Icons.Rounded.Download, null)
                Text(stringResource(if (media == "audio") R.string.fmt_get_audio else R.string.fmt_get_video), fontWeight = FontWeight.Bold, modifier = Modifier.padding(start = 8.dp))
            }
        }
    }
}

/** Deux grands boutons, impossibles à manquer. */
@Composable
fun MediaButtons(media: String, video: Boolean = true, audio: Boolean = true, onPick: (String) -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        if (video) MediaButton(Icons.Rounded.PlayCircle, stringResource(R.string.video), media == "video", Modifier.weight(1f)) { onPick("video") }
        if (audio) MediaButton(Icons.Rounded.GraphicEq, stringResource(R.string.audio), media == "audio", Modifier.weight(1f)) { onPick("audio") }
    }
}

@Composable
private fun MediaButton(icon: ImageVector, text: String, on: Boolean, modifier: Modifier, onClick: () -> Unit) {
    Row(
        modifier.height(50.dp).clip(RoundedCornerShape(16.dp)).background(if (on) accent else Surface2).clickable(onClick = onClick),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = if (on) Color.White else Ink, modifier = Modifier.size(22.dp))
        Text(text, color = if (on) Color.White else Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = 8.dp))
    }
}

@Composable
fun QualityRow(quality: String, offered: List<String>?, onPick: (String) -> Unit) {
    val qualities = listOf(BEST) + (offered?.filter { it != BEST } ?: listOf("1080p", "720p", "480p", "360p"))
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        // Une qualité choisie dans les Réglages reste visible, même hors de la liste courte.
        (if (offered == null && quality !in qualities) qualities + quality else qualities).forEach { q ->
            Chip(if (q == BEST) stringResource(R.string.best) else q, quality == q) { onPick(q) }
        }
    }
}
