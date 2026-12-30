package com.faxel.app.ui

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.net.Uri
import android.view.ViewGroup
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.MediaItem
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import com.faxel.app.R
import com.faxel.app.data.Find
import com.faxel.app.data.KidsRules
import com.faxel.app.data.KidsSpace
import com.faxel.app.engine.Engine
import kotlinx.coroutines.delay
import java.io.File
import kotlin.math.ceil

/** L'app entière quand l'Espace enfant est ouvert : la grille des vidéos choisies, rien d'autre. */
@Composable
fun KidsScreen() {
    var playing by remember { mutableStateOf<KidsSpace.Item?>(null) }
    var asking by remember { mutableStateOf(false) }
    val over = KidsSpace.remaining == 0.0
    // « Retour » ne sort pas de l'Espace enfant.
    BackHandler { playing = null }
    LaunchedEffect(over) { if (over) playing = null }
    Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color(0xFF2973F2), Color(0xFF7340D9))))) {
        val item = playing
        if (over) {
            Text(
                "🌙\n" + stringResource(R.string.kids_over), color = Color.White, fontSize = 26.sp, lineHeight = 40.sp, fontWeight = FontWeight.Bold,
                textAlign = TextAlign.Center, modifier = Modifier.align(Alignment.Center).padding(30.dp),
            )
        } else if (item != null) {
            KidsPlayer(item) { playing = null }
        } else {
            LazyVerticalGrid(
                GridCells.Adaptive(150.dp), Modifier.fillMaxSize().statusBarsPadding(),
                contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 70.dp, bottom = 40.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(18.dp),
            ) {
                items(KidsSpace.items, key = { it.path }) { video ->
                    Column(Modifier.clickable { playing = video }, horizontalAlignment = Alignment.CenterHorizontally) {
                        Thumb(video.thumbnail, video.path, modifier = Modifier.fillMaxWidth().height(100.dp), shape = RoundedCornerShape(18.dp))
                        Text(video.title, color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis,
                            textAlign = TextAlign.Center, modifier = Modifier.padding(top = 8.dp))
                    }
                }
            }
        }
        if (item == null || over) {
            Row(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 20.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                val left = KidsSpace.remaining
                if (left != null && !over) Text("⏱ ${ceil(left / 60).toInt()} min", color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.weight(1f))
                Icon(Icons.Rounded.Lock, stringResource(R.string.kids_leave), tint = Color.White,
                    modifier = Modifier.size(46.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.2f)).clickable { asking = true }.padding(12.dp))
            }
        }
    }
    if (asking) KidsExit { asking = false }
}

/** Lecteur tout simple : pas de menu, pas de partage. */
@Composable
private fun KidsPlayer(item: KidsSpace.Item, close: () -> Unit) {
    val context = LocalContext.current
    val player = remember(item.path) {
        ExoPlayer.Builder(context).build().apply {
            setMediaItem(MediaItem.fromUri(Uri.fromFile(File(item.path))))
            prepare()
            play()
        }
    }
    DisposableEffect(player) { onDispose { player.release() } }
    LaunchedEffect(player) {
        var last = System.currentTimeMillis()
        while (true) {
            delay(1_000)
            val now = System.currentTimeMillis()
            if (player.isPlaying && KidsSpace.watched((now - last) / 1000.0)) close()
            last = now
        }
    }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        AndroidView(
            factory = {
                PlayerView(it).apply {
                    this.player = player
                    keepScreenOn = true
                    layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
                }
            },
            modifier = Modifier.fillMaxSize(),
        )
        Icon(Icons.Rounded.Home, stringResource(R.string.kids_home), tint = Color.White,
            modifier = Modifier.statusBarsPadding().padding(16.dp).size(56.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.5f)).clickable { close() }.padding(12.dp))
    }
}

@Composable
private fun CodeInput(label: String, value: String, enabled: Boolean = true, onChange: (String) -> Unit) {
    OutlinedTextField(
        value = value, onValueChange = { text -> onChange(text.filter { it in '0'..'9' }.take(8)) }, singleLine = true, enabled = enabled,
        visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
        label = { Text(label) }, modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
    )
}

@Composable
private fun KidsExit(onClose: () -> Unit) {
    val context = LocalContext.current
    var code by remember { mutableStateOf("") }
    var wrong by remember { mutableStateOf(false) }
    var blocked by remember { mutableStateOf(KidsSpace.blockedFor()) }
    LaunchedEffect(Unit) {
        while (true) {
            blocked = KidsSpace.blockedFor()
            delay(1_000)
        }
    }
    // Code oublié : le verrouillage du téléphone (code, schéma ou empreinte).
    val device = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        if (it.resultCode == Activity.RESULT_OK) KidsSpace.finish()
    }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.kids_title)) },
        text = {
            Column {
                CodeInput(stringResource(R.string.kids_code), code, blocked == 0) { code = it }
                if (blocked > 0) Text(stringResource(R.string.kids_blocked, blocked), color = Color(0xFFF97316), fontSize = 13.sp)
                else if (wrong) Text(stringResource(R.string.kids_wrong), color = Color(0xFFF97316), fontSize = 13.sp)
                @Suppress("DEPRECATION")
                val intent = (context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager)
                    ?.createConfirmDeviceCredentialIntent(stringResource(R.string.kids_title), stringResource(R.string.kids_leave))
                if (intent != null) TextButton(onClick = { runCatching { device.launch(intent) } }) { Text(stringResource(R.string.kids_forgot)) }
            }
        },
        confirmButton = {
            TextButton(enabled = KidsRules.validCode(code) && blocked == 0, onClick = {
                if (!KidsSpace.leave(code)) {
                    code = ""
                    wrong = true
                    blocked = KidsSpace.blockedFor()
                }
            }) { Text(stringResource(R.string.kids_leave)) }
        },
        dismissButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.cancel)) } },
    )
}

/** Contenu de Réglages › Espace enfant. */
@Composable
fun KidsSetup() {
    val kids = KidsSpace
    var code by remember { mutableStateOf("") }
    var again by remember { mutableStateOf("") }
    var choosing by remember { mutableStateOf(false) }
    val needsCode = !kids.hasCode || code.isNotEmpty()
    val ready = kids.items.isNotEmpty() && (!needsCode || KidsRules.validCode(code) && code == again)
    Column(Modifier.fillMaxWidth().padding(16.dp)) {
        TextButton(onClick = { choosing = true }) { Text(stringResource(R.string.kids_videos) + " (${kids.items.size})") }
        Text(stringResource(R.string.kids_limit), color = Muted, fontSize = 13.sp)
        androidx.compose.foundation.lazy.LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(vertical = 6.dp)) {
            items(listOf(15, 30, 45, 60, 90, 120, 0)) { minutes ->
                Chip(if (minutes == 0) stringResource(R.string.kids_forever) else "$minutes min", kids.limit == minutes) { kids.setLimit(minutes) }
            }
        }
        Text(stringResource(R.string.kids_only_watched), color = Muted, fontSize = 12.5.sp)
        CodeInput(stringResource(if (kids.hasCode) R.string.kids_new_code else R.string.kids_make_code), code) { code = it }
        if (needsCode) CodeInput(stringResource(R.string.kids_again), again) { again = it }
        TextButton(enabled = ready, onClick = {
            if (code.isNotEmpty()) kids.setCode(code)
            com.faxel.app.playback.AudioConnection.pause()
            kids.start()
        }) { Text(stringResource(R.string.kids_open), fontWeight = FontWeight.Bold) }
        Text(stringResource(R.string.kids_hint), color = Muted, fontSize = 12.5.sp, lineHeight = 17.sp)
    }
    if (choosing) KidsChooser { choosing = false }
}

@Composable
private fun KidsChooser(onClose: () -> Unit) {
    var search by remember { mutableStateOf("") }
    val videos = remember(Engine.entries, search) {
        val find = Find(search)
        Engine.entries.filter { it.exists && it.isVideo && find.hits(it.title) }
    }
    val chosen = KidsSpace.items.map { it.path }.toSet()
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.kids_videos)) },
        text = {
            Column {
                OutlinedTextField(search, { search = it }, singleLine = true, modifier = Modifier.fillMaxWidth(), label = { Text(stringResource(R.string.kids_search)) })
                LazyColumn(Modifier.height(380.dp)) {
                    items(videos, key = { it.path }) { entry ->
                        Row(Modifier.fillMaxWidth().clickable { KidsSpace.toggle(entry) }.padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(entry.title, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                            if (entry.path in chosen) Icon(Icons.Rounded.CheckCircle, null, tint = Color(0xFF22C55E))
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.close)) } },
    )
}
