package com.faxel.app.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Forward10
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Replay10
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.SkipPrevious
import androidx.compose.material.icons.rounded.VolumeOff
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Slider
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.playback.CastCenter
import kotlinx.coroutines.delay

/** Regarder sur la TV : choisir l'appareil, puis la télécommande (son, pistes, file d'attente, répétition). */
@Composable
fun CastDialog(onClose: () -> Unit) {
    LaunchedEffect(Unit) { if (!CastCenter.active) CastCenter.search() }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.cast_title)) },
        text = {
            Column(Modifier.heightIn(max = 460.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                if (CastCenter.active) Remote() else Choose()
                Text(stringResource(R.string.cast_hint), fontSize = 12.sp, lineHeight = 16.sp)
            }
        },
        confirmButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.close)) } },
    )
}

@Composable
private fun Choose() {
    if (CastCenter.state.phase == "failed") {
        Text(
            stringResource(when (CastCenter.state.failure) { "format" -> R.string.cast_format; "pris" -> R.string.cast_taken; else -> R.string.cast_cut }),
            color = Color(0xFFF97316), fontSize = 14.sp,
        )
    }
    CastCenter.devices.forEach { device ->
        Text(device.name, fontWeight = FontWeight.SemiBold, modifier = Modifier.fillMaxWidth().clickable { CastCenter.start(device) }.padding(vertical = 13.dp))
    }
    if (CastCenter.searching) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            Text(stringResource(R.string.cast_search))
        }
    } else {
        if (CastCenter.devices.isEmpty()) Text(stringResource(R.string.cast_none), fontSize = 14.sp)
        TextButton(onClick = { CastCenter.search() }) { Text(stringResource(R.string.cast_again)) }
    }
}

@Composable
private fun Remote() {
    val state = CastCenter.state
    Text(stringResource(if (CastCenter.casting) R.string.cast_on else R.string.cast_connecting, state.name), fontWeight = FontWeight.SemiBold)
    if (CastCenter.casting) {
        state.titles.getOrNull(state.index)?.let { Text(it, maxLines = 2, overflow = TextOverflow.Ellipsis) }
        val length = state.duration.toFloat().coerceAtLeast(1f)
        Held(state.position.toFloat().coerceIn(0f, length), 0f..length) { CastCenter.order("seek", it.toDouble()) }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(formatTime(state.position), fontSize = 12.sp)
            Text(formatTime(state.duration), fontSize = 12.sp)
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Key(Icons.Rounded.SkipPrevious, R.string.v_previous_video, state.index > 0) { CastCenter.order("previous") }
            Key(Icons.Rounded.Replay10, R.string.v_back_10) { CastCenter.order("seek", (state.position - 10).coerceAtLeast(0.0)) }
            Key(if (state.playing) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, R.string.v_play_pause) { CastCenter.order(if (state.playing) "pause" else "play") }
            Key(Icons.Rounded.Forward10, R.string.v_forward_10) { CastCenter.order("seek", state.position + 10) }
            Key(Icons.Rounded.SkipNext, R.string.v_next_video, state.index + 1 < state.titles.size) { CastCenter.order("next") }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Key(if (state.muted) Icons.Rounded.VolumeOff else Icons.Rounded.VolumeUp, R.string.cast_volume) { CastCenter.order("mute", !state.muted) }
            Held(state.volume.toFloat().coerceIn(0f, 1f), 0f..1f) { CastCenter.order("volume", it.toDouble()) }
        }
        if (state.subtitles.isNotEmpty()) {
            Pick(R.string.cast_subtitles, listOf(0 to stringResource(R.string.cast_off)) + state.subtitles.map { it.id to it.name }, state.subtitles.firstOrNull { it.on }?.id ?: 0) {
                CastCenter.order("subtitle", it)
            }
        }
        if (state.audio.size > 1) {
            Pick(R.string.cast_audio, state.audio.map { it.id to it.name }, (state.audio.firstOrNull { it.on } ?: state.audio.first()).id) { CastCenter.order("audio", it) }
        }
        Pick(
            R.string.cast_repeat,
            listOf("off" to stringResource(R.string.cast_repeat_off), "one" to stringResource(R.string.cast_repeat_one), "all" to stringResource(R.string.cast_repeat_all)),
            state.repeat,
        ) { CastCenter.order("repeat", it) }
        if (state.titles.size > 1) {
            Text(stringResource(R.string.cast_queue), fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 6.dp))
            state.titles.forEachIndexed { number, title ->
                Row(Modifier.fillMaxWidth().clickable { CastCenter.order("jump", number) }, verticalAlignment = Alignment.CenterVertically) {
                    Text((if (number == state.index) "▶ " else "") + title, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f).padding(vertical = 10.dp))
                    if (number != state.index) Key(Icons.Rounded.Close, R.string.cast_remove) { CastCenter.order("remove", number) }
                }
            }
        }
    }
    TextButton(onClick = { CastCenter.stop() }) { Text(stringResource(R.string.cast_stop), color = Color(0xFFEF4444)) }
}

/** Curseur qui n'envoie l'ordre qu'au lâcher, et garde sa place le temps que la TV réponde. */
@Composable
private fun Held(value: Float, range: ClosedFloatingPointRange<Float>, onDone: (Float) -> Unit) {
    var held by remember { mutableStateOf<Float?>(null) }
    var sent by remember { mutableStateOf(0) }
    LaunchedEffect(sent) {
        delay(1500)
        held = null
    }
    Slider(held ?: value, onValueChange = { held = it }, valueRange = range, onValueChangeFinished = {
        held?.let(onDone)
        sent++
    })
}

@Composable
private fun Key(icon: ImageVector, label: Int, enabled: Boolean = true, onClick: () -> Unit) {
    IconButton(onClick = onClick, enabled = enabled) { Icon(icon, stringResource(label)) }
}

@Composable
private fun <T> Pick(title: Int, options: List<Pair<T, String>>, selected: T, onSelect: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        Row(Modifier.fillMaxWidth().clickable { open = true }.padding(vertical = 11.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(stringResource(title), Modifier.weight(1f))
            Text(options.firstOrNull { it.first == selected }?.second.orEmpty(), maxLines = 1, overflow = TextOverflow.Ellipsis, color = Color.Gray)
        }
        DropdownMenu(open, onDismissRequest = { open = false }) {
            options.forEach { (key, text) ->
                DropdownMenuItem(text = { Text((if (key == selected) "✓ " else "") + text) }, onClick = { onSelect(key); open = false })
            }
        }
    }
}
