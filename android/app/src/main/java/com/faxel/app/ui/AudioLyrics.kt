package com.faxel.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.data.Entry
import com.faxel.app.data.LyricsStore
import com.faxel.app.playback.AudioConnection

/** Paroles affichées à la place de la pochette dans le lecteur musique. */
object AudioLyricsState {
    var shown by mutableStateOf(false)
    var searchOpen by mutableStateOf(false)
}

/** Paroles synchronisées : la ligne chantée est mise en avant, toucher une ligne y saute. */
@Composable
fun AudioLyricsPanel(entry: Entry, positionMs: Long, modifier: Modifier = Modifier) {
    LaunchedEffect(entry.key) { LyricsStore.load(entry, autoSearch = true) }
    val lyrics = LyricsStore.lyrics
    if (lyrics == null || lyrics.lines.isEmpty()) {
        Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Text(
                stringResource(if (LyricsStore.loading || LyricsStore.searching) R.string.lyrics_searching else R.string.no_lyrics),
                color = Color.White.copy(alpha = 0.75f), fontSize = 15.sp, textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(12.dp))
            if (!LyricsStore.loading && !LyricsStore.searching) {
                Button(onClick = { AudioLyricsState.searchOpen = true }) { Text(stringResource(R.string.lyrics_find_or_generate)) }
            }
        }
        return
    }
    val current = lyrics.currentIndex(positionMs / 1000.0)
    val list = rememberLazyListState()
    LaunchedEffect(current) {
        if (current != null) list.animateScrollToItem((current - 2).coerceAtLeast(0))
    }
    LazyColumn(modifier, state = list, contentPadding = PaddingValues(vertical = 24.dp)) {
        itemsIndexed(lyrics.lines, key = { _, line -> line.id }) { index, line ->
            val active = index == current
            Text(
                line.text.ifBlank { "♪" },
                color = if (active) Color.White else Color.White.copy(alpha = 0.45f),
                fontSize = if (active) 22.sp else 19.sp,
                fontWeight = if (active) FontWeight.Bold else FontWeight.SemiBold,
                modifier = Modifier.fillMaxWidth()
                    .clickable(enabled = line.time != null) { line.time?.let { AudioConnection.seek((it * 1000).toLong()) } }
                    .padding(vertical = 7.dp),
            )
        }
        item {
            TextButton(onClick = { AudioLyricsState.searchOpen = true }) {
                Text(stringResource(R.string.lyrics_find_or_generate), color = Color.White.copy(alpha = 0.7f))
            }
        }
    }
}

/** Chercher des paroles en ligne (LRCLIB) ou les faire écrire par la reconnaissance vocale. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AudioLyricsSheet(entry: Entry, onDismiss: () -> Unit) {
    val context = LocalContext.current
    var query by remember { mutableStateOf(LyricsStore.guess(entry).let { (t, a) -> listOfNotNull(a, t).joinToString(" ") }) }
    var language by remember { mutableStateOf(java.util.Locale.getDefault().language.ifBlank { "fr" }) }
    var message by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) { LyricsStore.search(entry, query) }
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.padding(horizontal = 16.dp).padding(bottom = 24.dp)) {
            // Générer : tout se fait sur le téléphone.
            Text(stringResource(R.string.lyrics_generate_title), fontWeight = FontWeight.Bold, fontSize = 16.sp)
            Text(stringResource(R.string.lyrics_generate_hint), color = Color.Gray, fontSize = 13.sp,
                modifier = Modifier.padding(top = 2.dp, bottom = 8.dp))
            LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                items(listOf("fr", "en", "es", "de", "pt", "it", "ru")) { code ->
                    FilterChip(
                        selected = language == code, onClick = { language = code },
                        label = { Text(java.util.Locale(code).getDisplayLanguage(java.util.Locale.getDefault()).replaceFirstChar { it.uppercase() }) },
                    )
                }
            }
            if (LyricsStore.generating) {
                Row(Modifier.fillMaxWidth().padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                    LinearProgressIndicator(progress = { LyricsStore.generationProgress }, modifier = Modifier.weight(1f))
                    TextButton(onClick = { LyricsStore.cancelGeneration() }) { Text(stringResource(R.string.cancel)) }
                }
            } else {
                Button(
                    onClick = {
                        message = null
                        LyricsStore.generate(context, entry, language) { error ->
                            if (error == null) { AudioLyricsState.shown = true; onDismiss() } else message = error
                        }
                    },
                    modifier = Modifier.fillMaxWidth().padding(top = 10.dp),
                ) { Text(stringResource(R.string.lyrics_generate)) }
            }
            message?.let { Text(it, color = Color(0xFFFF9F0A), fontSize = 13.sp, modifier = Modifier.padding(top = 6.dp)) }

            // Chercher en ligne.
            Spacer(Modifier.height(18.dp))
            Text(stringResource(R.string.lyrics_search_title), fontWeight = FontWeight.Bold, fontSize = 16.sp)
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(top = 6.dp)) {
                OutlinedTextField(query, { query = it }, singleLine = true, modifier = Modifier.weight(1f))
                TextButton(onClick = { LyricsStore.search(entry, query) }) { Text(stringResource(R.string.lyrics_search_go)) }
            }
            if (LyricsStore.lyrics != null) {
                TextButton(onClick = { LyricsStore.delete(entry); onDismiss() }) { Text(stringResource(R.string.lyrics_remove)) }
            }
            // Décalage : les paroles arrivent trop tôt ou trop tard ? Un toucher les recale.
            if (LyricsStore.lyrics?.isSynced == true && LyricsStore.songId == entry.key) {
                Text(stringResource(R.string.lyrics_shift_hint), color = Color.Gray, fontSize = 12.sp)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    androidx.compose.material3.OutlinedButton(onClick = { LyricsStore.shift(-0.5, entry) }) { Text(stringResource(R.string.lyrics_earlier)) }
                    androidx.compose.material3.OutlinedButton(onClick = { LyricsStore.shift(0.5, entry) }) { Text(stringResource(R.string.lyrics_later)) }
                }
            }
            if (LyricsStore.searching) {
                Text(stringResource(R.string.lyrics_searching), color = Color.Gray, modifier = Modifier.padding(12.dp))
            } else if (LyricsStore.searched && LyricsStore.results.isEmpty()) {
                Text(stringResource(R.string.lyrics_no_results), color = Color.Gray, modifier = Modifier.padding(12.dp))
            }
            LazyColumn(Modifier.fillMaxWidth().height(260.dp)) {
                items(LyricsStore.results, key = { it.id }) { result ->
                    Column(
                        Modifier.fillMaxWidth().clickable { LyricsStore.use(result, entry); AudioLyricsState.shown = true; onDismiss() }
                            .padding(vertical = 10.dp),
                    ) {
                        Text(result.track, fontWeight = FontWeight.SemiBold)
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(result.artist, color = Color.Gray, fontSize = 13.sp, modifier = Modifier.weight(1f))
                            if (result.id in LyricsStore.matching) {
                                Text(stringResource(R.string.lyrics_match), fontSize = 11.sp, color = androidx.compose.material3.MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.padding(end = 6.dp))
                            }
                            if (result.hasSynced) {
                                Box(Modifier.background(Color(0x332E7DFF), RoundedCornerShape(6.dp)).padding(horizontal = 6.dp, vertical = 2.dp)) {
                                    Text(stringResource(R.string.lyrics_synced), fontSize = 11.sp, color = Color(0xFF2E7DFF))
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
