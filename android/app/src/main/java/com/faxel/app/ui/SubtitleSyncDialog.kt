package com.faxel.app.ui

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.data.SubtitleFormat
import com.faxel.app.data.SubtitleSync
import com.faxel.app.data.str
import com.faxel.app.playback.VideoState
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.Locale

/** Décalage des sous-titres : réglage à la main ou synchronisation automatique sur la voix. */
@Composable
fun SubtitleSyncDialog(onClose: () -> Unit) {
    val video = VideoState.current
    var delayMs by remember { mutableLongStateOf(VideoState.delayFor(video)) }
    var working by remember { mutableStateOf(false) }
    var note by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    var cancelled by remember { mutableStateOf(false) }
    // Appliqué après une courte pause : plusieurs touches de suite ne rechargent qu'une fois.
    LaunchedEffect(delayMs) {
        delay(450)
        VideoState.setSubtitleDelay(delayMs)
    }
    DisposableEffect(Unit) { onDispose { cancelled = true } }
    fun text(ms: Long) = String.format(Locale.getDefault(), "%+.1f s", ms / 1000.0)

    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.sync_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(stringResource(R.string.sync_value, text(delayMs)), fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    OutlinedButton(onClick = { delayMs -= 500 }, enabled = !working) { Text("−0,5") }
                    OutlinedButton(onClick = { delayMs = 0 }, enabled = !working) { Text("0") }
                    OutlinedButton(onClick = { delayMs += 500 }, enabled = !working) { Text("+0,5") }
                }
                Slider(value = delayMs / 1000f, onValueChange = { delayMs = (it * 10).toLong() * 100 }, valueRange = -10f..10f, enabled = !working)
                Text(stringResource(R.string.sync_help), fontSize = 12.sp, color = Muted)
                HorizontalDivider()
                Button(onClick = {
                    val file = VideoState.selectedSubtitleFile()
                    if (video == null || file == null) { note = str(R.string.sync_no_subtitle); return@Button }
                    working = true
                    note = null
                    scope.launch {
                        val result = withContext(Dispatchers.Default) {
                            runCatching {
                                SubtitleSync.find(video, SubtitleFormat.parse(SubtitleFormat.readText(file))) { cancelled }
                            }.getOrNull()
                        }
                        working = false
                        if (result == null) note = str(R.string.sync_failed)
                        else {
                            delayMs = result.delayMs
                            note = str(R.string.sync_done, text(result.delayMs))
                        }
                    }
                }, enabled = !working, modifier = Modifier.fillMaxWidth()) { Text(stringResource(R.string.sync_auto)) }
                if (working) {
                    LinearProgressIndicator(Modifier.fillMaxWidth())
                    Text(stringResource(R.string.sync_working), fontSize = 12.sp, color = Muted)
                }
                note?.let { Text(it, fontSize = 13.sp, color = if (it == str(R.string.sync_failed) || it == str(R.string.sync_no_subtitle)) Color(0xFFFF9F0A) else Color(0xFF14B8A6)) }
            }
        },
        confirmButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.close)) } },
    )
}
