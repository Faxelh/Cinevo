package com.faxel.app.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.data.Entry
import com.faxel.app.data.SubtitleFormat
import com.faxel.app.data.Subtitles
import com.faxel.app.engine.Engine
import com.faxel.app.playback.VideoState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.io.File
import java.text.Normalizer

/** Index des répliques : sous-titres lus une fois (fichier + date de modification). */
object PhraseIndex {
    class Hit(val entry: Entry, val timeMs: Long, val text: String)
    private class Line(val timeMs: Long, val folded: String, val text: String)

    private val cache = HashMap<String, Pair<Long, List<Line>>>()

    fun fold(text: String): String =
        " " + Normalizer.normalize(text.lowercase(), Normalizer.Form.NFD).replace(Regex("\\p{M}+"), "")
            .replace(Regex("[^\\p{L}\\p{N}]+"), " ").trim() + " "

    @Synchronized
    private fun lines(file: File): List<Line> {
        val stamp = file.lastModified()
        cache[file.path]?.let { if (it.first == stamp) return it.second }
        val parsed = runCatching { SubtitleFormat.parse(SubtitleFormat.readText(file)) }.getOrDefault(emptyList()).map { cue ->
            val text = SubtitleBurn.plain(cue.text).replace('\n', ' ')
            Line(cue.start, fold(text), text)
        }
        cache[file.path] = stamp to parsed
        return parsed
    }

    /** 150 résultats au plus. À appeler hors du fil principal. */
    fun search(query: String, entries: List<Entry>): List<Hit> {
        val needle = fold(query).trim()
        if (needle.length < 2) return emptyList()
        val out = ArrayList<Hit>()
        for (entry in entries) {
            if (!entry.isVideo || !entry.exists) continue
            val sub = Subtitles.find(File(entry.path)).firstOrNull()?.file ?: continue
            for (line in lines(sub)) {
                if (line.folded.contains(needle)) {
                    out += Hit(entry, line.timeMs, line.text)
                    if (out.size >= 150) return out
                }
            }
        }
        return out
    }
}

private fun clockOf(ms: Long): String {
    val s = (ms / 1000).toInt()
    return if (s >= 3600) "%d:%02d:%02d".format(s / 3600, s / 60 % 60, s % 60) else "%d:%02d".format(s / 60, s % 60)
}

/** « Trouver une réplique » : une phrase entendue → la vidéo et le moment où elle est dite. */
@Composable
fun PhraseSearchDialog(onClose: () -> Unit) {
    val context = LocalContext.current
    var query by remember { mutableStateOf("") }
    var hits by remember { mutableStateOf<List<PhraseIndex.Hit>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }
    var searched by remember { mutableStateOf(false) }
    LaunchedEffect(query) {
        delay(450)
        if (PhraseIndex.fold(query).trim().length < 2) { hits = emptyList(); searched = false; return@LaunchedEffect }
        searching = true
        val entries = Engine.entries
        hits = withContext(Dispatchers.IO) { PhraseIndex.search(query, entries) }
        searching = false
        searched = true
    }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.ps_title)) },
        text = {
            Column(Modifier.heightIn(max = 520.dp)) {
                OutlinedTextField(query, { query = it }, singleLine = true, modifier = Modifier.fillMaxWidth(),
                    placeholder = { Text(stringResource(R.string.ps_hint)) })
                Text(stringResource(R.string.ps_about), color = Muted, fontSize = 12.sp, modifier = Modifier.padding(vertical = 6.dp))
                if (searching) LinearProgressIndicator(Modifier.fillMaxWidth())
                if (searched && !searching && hits.isEmpty()) Text(stringResource(R.string.ps_none), color = Muted)
                LazyColumn {
                    items(hits) { hit ->
                        Column(
                            Modifier.fillMaxWidth().clickable {
                                VideoState.pendingStart = hit.entry.path to hit.timeMs
                                VideoState.play(context, listOf(File(hit.entry.path)), 0)
                                onClose()
                            }.padding(vertical = 8.dp),
                        ) {
                            Text("« ${hit.text} »", color = Ink, fontWeight = FontWeight.Medium, maxLines = 3, overflow = TextOverflow.Ellipsis)
                            Text(hit.entry.title + " · " + clockOf(hit.timeMs), color = Muted, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        HorizontalDivider()
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.close)) } },
    )
}
