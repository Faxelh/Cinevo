package com.faxel.app.ui

import android.content.Intent
import android.widget.Toast
import androidx.appcompat.app.AppCompatDelegate
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AddAPhoto
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.AsyncImage
import com.faxel.app.R
import com.faxel.app.data.Account
import com.faxel.app.data.Entry
import com.faxel.app.data.Member
import com.faxel.app.data.MySpace
import com.faxel.app.data.Prefs
import com.faxel.app.data.SeriesStore
import com.faxel.app.engine.Engine
import com.faxel.app.playback.AudioConnection
import com.faxel.app.playback.VideoState
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlinx.coroutines.delay
import java.util.Locale

// « Découvertes » et profil vivant (mêmes contenus que sur iPhone, calculés par insights.py).

private fun JSONArray?.objects(): List<JSONObject> = List(this?.length() ?: 0) { this!!.getJSONObject(it) }

/** Garde le dernier calcul : la page s'ouvre tout de suite, puis se met à jour. */
object InsightCenter {
    var blocks by mutableStateOf<List<JSONObject>>(emptyList())
        private set
    var level by mutableStateOf<JSONObject?>(null)
        private set

    fun refresh() {
        if (!Engine.ready) return
        val journal = MySpace.journal
        val events = JSONArray()
        journal.events.forEach {
            events.put(JSONObject().put("path", it.path).put("title", it.title).put("video", it.video).put("start", it.start).put("seconds", it.seconds))
        }
        val days = JSONObject()
        journal.days.forEach { (day, time) -> days.put(day, JSONObject().put("video", time.video).put("audio", time.audio)) }
        val reviews = JSONArray()
        MySpace.reviews.values.forEach { reviews.put(JSONObject().put("stars", it.stars).put("date", it.date)) }
        val args = JSONObject().put("events", events).put("days", days).put("reviews", reviews).put("total", journal.video + journal.audio)
            .put("goal", Prefs.prefs.getInt("dailyGoal", 30)).put("yearGoal", Prefs.prefs.getInt("yearGoal", 100)).put("months", journal.monthsJson()).put("lang", (AppCompatDelegate.getApplicationLocales()[0] ?: Locale.getDefault()).language)
        Engine.fire("insights", args) { result ->
            result.optJSONArray("blocks")?.let { list ->
                blocks = list.objects()
                level = result.optJSONObject("level")
            }
        }
    }

    /** Minutes par jour, ou heures pour l'année ([block] « year »). */
    fun goal(value: Int, block: String) {
        Prefs.prefs.edit().putInt(if (block == "year") "yearGoal" else "dailyGoal", value).apply()
        refresh()
    }
}

/** « Ma TV » : en direct ([from], en secondes) ou depuis le début ; jamais là où la vidéo avait été laissée. */
private fun playLive(context: android.content.Context, entries: List<Entry>, from: Double) {
    val first = entries.firstOrNull() ?: return
    if (first.isAudio) {
        AudioConnection.play(entries, from = (from * 1000).toLong())
    } else {
        VideoState.pendingStart = first.path to (from * 1000).toLong()
        VideoState.play(context, entries.map { File(it.path) }, 0)
    }
}

/** « Idées du moment » (ideas.py) : quoi lancer selon le temps libre. Avec [tv], « Ma TV » (channels.py). */
@Composable
fun IdeasPage(tv: Boolean = false, club: Boolean = false) {
    var minutes by remember { mutableIntStateOf(Prefs.prefs.getInt("ideaMinutes", 30)) }
    var seed by remember { mutableIntStateOf((1..1_000_000).random()) }
    var found by remember { mutableStateOf<JSONObject?>(null) }
    // Les programmes avancent : la page suit toutes les 30 secondes.
    if (tv) LaunchedEffect(Unit) { while (true) { delay(30_000); seed++ } }
    LaunchedEffect(Engine.ready, Engine.entries, minutes, seed) {
        if (!Engine.ready) return@LaunchedEffect
        Prefs.prefs.edit().putInt("ideaMinutes", minutes).apply()
        fun described(audio: Boolean) = JSONArray().apply {
            Engine.entries.filter { it.exists && !it.isFolder && it.isAudio == audio }.forEach {
                put(JSONObject().put("path", it.path).put("title", it.title).put("duration", it.duration ?: 0.0).put("uploader", it.uploader).put("date", it.date)
                    .put("position", if (audio) 0.0 else VideoState.savedPosition(it.path) / 1000.0).put("watched", !audio && SeriesStore.watched.contains(it.path)))
            }
        }
        val events = JSONArray()
        MySpace.journal.events.forEach {
            events.put(JSONObject().put("path", it.path).put("title", it.title).put("video", it.video).put("start", it.start).put("seconds", it.seconds))
        }
        val days = JSONObject()
        MySpace.journal.days.forEach { (day, time) -> days.put(day, JSONObject().put("video", time.video).put("audio", time.audio)) }
        val rated = JSONArray()
        MySpace.reviews.values.forEach { if (it.stars > 0) rated.put(it.date) }
        val args = JSONObject().put("do", if (tv) "tv" else if (club) "club" else "ideas").put("days", days).put("rated", rated).put("videos", described(false)).put("songs", described(true)).put("events", events).put("minutes", minutes).put("seed", seed)
            .put("lang", (AppCompatDelegate.getApplicationLocales()[0] ?: Locale.getDefault()).language)
        val asked = minutes to seed
        Engine.fire("ideas", args) { result -> if (asked == minutes to seed && result.has("blocks")) found = result }
    }
    Column {
        if (tv) Box(Modifier.padding(horizontal = 18.dp, vertical = 8.dp)) { Hint(stringResource(R.string.tv_hint)) }
        else if (club) Row(Modifier.padding(start = 18.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) { Hint(stringResource(R.string.club_hint)) }
            TextButton(onClick = { seed++ }) { Text(stringResource(R.string.club_again), fontWeight = FontWeight.Bold) }
        }
        else ProCard {
            Text(stringResource(R.string.idea_time), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold)
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                found?.optJSONArray("times").objects().forEach { time ->
                    Chip(time.optString("label"), time.optInt("minutes") == minutes) { minutes = time.optInt("minutes") }
                }
            }
            TextButton(onClick = { seed++ }) { Text(stringResource(R.string.idea_more), fontWeight = FontWeight.Bold) }
        }
        val blocks = found?.optJSONArray("blocks").objects()
        if (blocks.isEmpty()) Box(Modifier.fillMaxWidth().padding(60.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        blocks.forEach { InsightCard(it) }
        Spacer(Modifier.height(20.dp))
    }
}

@Composable
fun DiscoveriesPage() {
    var story by remember { mutableStateOf<List<JSONObject>?>(null) }
    LaunchedEffect(Engine.ready, MySpace.revision) { InsightCenter.refresh() }
    story?.let { pages -> StoryDialog(pages) { story = null } }
    Column {
        if (InsightCenter.blocks.isEmpty()) Box(Modifier.fillMaxWidth().padding(60.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        InsightCenter.blocks.forEach { block ->
            if (block.optString("kind") == "story") StoryCard(block) { story = block.optJSONArray("pages").objects() } else InsightCard(block)
        }
        Spacer(Modifier.height(20.dp))
    }
}

@Composable
private fun StoryCard(block: JSONObject, onOpen: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 6.dp).clip(RoundedCornerShape(22.dp))
            .background(Brush.linearGradient(listOf(accent, Color(0xFF7C3AED)))).clickable(onClick = onOpen).padding(18.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(block.optString("title"), color = Color.White, fontSize = 21.sp, lineHeight = 26.sp, fontWeight = FontWeight.Black)
            Text(block.optString("text"), color = Color.White.copy(alpha = 0.9f), fontSize = 14.sp, lineHeight = 18.sp)
        }
        Icon(Icons.Rounded.PlayCircle, null, tint = Color.White, modifier = Modifier.size(42.dp))
    }
}

@Composable
private fun InsightCard(block: JSONObject) = ProCard {
    val context = LocalContext.current
    val items = remember(block) { block.optJSONArray("items").objects() }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(block.optString("title"), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        if (block.optBoolean("playall")) IconButton(onClick = {
            val paths = items.map { it.optString("path") }
            val entries = paths.mapNotNull { path -> Engine.entries.firstOrNull { it.path == path && it.exists } }
            if (block.optString("kind") == "live") playLive(context, entries, items.first().let { if (it.optString("path") == entries.firstOrNull()?.path) it.optDouble("at", 0.0) else 0.0 })
            else if (entries.isNotEmpty() && entries.all { it.isVideo }) VideoState.play(context, entries.map { File(it.path) }, 0)
            else if (entries.isNotEmpty()) AudioConnection.play(entries)
        }) { Icon(Icons.Rounded.PlayCircle, stringResource(R.string.di_play_all), tint = accent, modifier = Modifier.size(34.dp)) }
    }
    val big = block.optString("big")
    if (big.isNotEmpty()) Text(big, color = Ink, fontSize = 20.sp, lineHeight = 25.sp, fontWeight = FontWeight.Bold)
    val value = block.optDouble("value", 0.0).toFloat().coerceIn(0f, 1f)
    if (block.optString("kind") == "live") LinearProgressIndicator(progress = { value }, color = Color(0xFFEF4444), trackColor = Surface2, modifier = Modifier.fillMaxWidth())
    when (block.optString("kind")) {
        "meter" -> LinearProgressIndicator(progress = { value }, color = accent, trackColor = Surface2, modifier = Modifier.fillMaxWidth())
        "goal" -> {
            LinearProgressIndicator(progress = { value }, color = accent, trackColor = Surface2, modifier = Modifier.fillMaxWidth())
            val choices = block.optJSONArray("choices")
            val labels = block.optJSONArray("labels")
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                for (k in 0 until (choices?.length() ?: 0)) {
                    val minutes = choices!!.optInt(k)
                    Chip(labels?.optString(k) ?: "$minutes", minutes == block.optInt("goal")) { InsightCenter.goal(minutes, block.optString("id")) }
                }
            }
        }
        "badges" -> Badges(items)
        "quiz" -> Quiz(block, items)
        "bars" -> Hours(block)
        "grid" -> Weeks(block.optJSONArray("cells"))
        "rows" -> items.forEach { item ->
            Row {
                Text(item.optString("label"), color = Ink, fontSize = 15.sp, modifier = Modifier.weight(1f))
                Spacer(Modifier.width(12.dp))
                Text(item.optString("value"), color = Ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.End, modifier = Modifier.weight(1f))
            }
        }
        "titles", "live" -> items.forEach { item ->
            val path = item.optString("path")
            val entry = remember(path, Engine.entries) { Engine.entries.firstOrNull { it.path == path && it.exists } }
            Row(
                Modifier.fillMaxWidth().clickable(enabled = entry != null) { entry?.let { if (block.optString("kind") == "live") playLive(context, listOf(it), 0.0) else openEntry(context, it, listOf(it)) {} } }.padding(vertical = 3.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                SpaceCover(entry, item.optBoolean("video"))
                Column(Modifier.padding(start = 12.dp)) {
                    Text(item.optString("title"), color = if (entry == null) Muted else Ink, fontSize = 15.sp, lineHeight = 19.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Hint(item.optString("detail"))
                }
            }
        }
    }
    if (block.optString("text").isNotEmpty()) Hint(block.optString("text"))
    if (block.optString("note").isNotEmpty()) Text(block.optString("note"), color = Muted, fontSize = 11.sp, lineHeight = 15.sp)
}

/** Une réponse, puis la bonne s'allume. */
@Composable
private fun Quiz(block: JSONObject, items: List<JSONObject>) {
    var chosen by remember(block.optString("id")) { mutableIntStateOf(-1) }
    items.forEachIndexed { k, item ->
        val right = item.optBoolean("done")
        val shown = chosen >= 0 && (right || k == chosen)
        Text(
            (if (!shown) "" else if (right) "✓  " else "✗  ") + item.optString("title"),
            color = if (shown) Color.White else Ink, fontSize = 15.sp, lineHeight = 19.sp, fontWeight = FontWeight.Medium, maxLines = 2, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                .background(if (!shown) Surface2 else if (right) Color(0xFF16A34A) else Color(0xFFDC2626))
                .clickable(enabled = chosen < 0) { chosen = k }.padding(horizontal = 14.dp, vertical = 11.dp),
        )
    }
    if (chosen in items.indices) Text(block.optJSONArray("labels")?.optString(if (items[chosen].optBoolean("done")) 0 else 1).orEmpty(), color = Ink, fontSize = 15.sp, fontWeight = FontWeight.Bold)
}

@Composable
private fun Badges(items: List<JSONObject>) {
    var opened by remember { mutableStateOf<JSONObject?>(null) }
    opened?.let { item ->
        AlertDialog(
            onDismissRequest = { opened = null },
            title = { Text(item.optString("emoji") + "  " + item.optString("title")) },
            text = { Text(item.optString("text") + " · ${(item.optDouble("value", 0.0) * 100).toInt()} %") },
            confirmButton = { TextButton(onClick = { opened = null }) { Text(stringResource(R.string.close)) } },
        )
    }
    items.chunked(4).forEach { line ->
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            line.forEach { item ->
                val done = item.optBoolean("done")
                Column(Modifier.weight(1f).clip(RoundedCornerShape(12.dp)).clickable { opened = item }.padding(vertical = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Box(Modifier.size(54.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(progress = { item.optDouble("value", 0.0).toFloat() }, color = accent, trackColor = Surface2, strokeWidth = 4.dp, modifier = Modifier.fillMaxSize())
                        Text(item.optString("emoji"), fontSize = 23.sp, modifier = Modifier.alpha(if (done) 1f else 0.35f))
                    }
                    Text(item.optString("title"), color = if (done) Ink else Muted, fontSize = 11.sp, lineHeight = 14.sp, maxLines = 2, minLines = 2,
                        textAlign = TextAlign.Center, modifier = Modifier.padding(top = 5.dp))
                }
            }
            repeat(4 - line.size) { Spacer(Modifier.weight(1f)) }
        }
    }
}

@Composable
private fun Hours(block: JSONObject) {
    val values = block.optJSONArray("values").let { list -> List(list?.length() ?: 0) { list!!.optDouble(it, 0.0) } }
    val most = maxOf(1.0, values.maxOrNull() ?: 1.0)
    Row(Modifier.fillMaxWidth().height(84.dp), horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.Bottom) {
        values.forEachIndexed { hour, value ->
            Box(Modifier.weight(1f).height(maxOf(4.0, 80 * value / most).dp).clip(RoundedCornerShape(3.dp))
                .background(if (hour == block.optInt("peak", -1)) accent else accent.copy(alpha = if (value > 0) 0.45f else 0.12f)))
        }
    }
    Row(Modifier.fillMaxWidth()) {
        val labels = block.optJSONArray("labels")
        for (k in 0 until (labels?.length() ?: 0)) Text(labels!!.optString(k), color = Muted, fontSize = 11.sp, modifier = Modifier.weight(1f))
    }
}

/** Une colonne par semaine, du lundi au dimanche. */
@Composable
private fun Weeks(cells: JSONArray?) {
    val list = List(cells?.length() ?: 0) { cells!!.optInt(it) }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        list.chunked(7).forEach { week ->
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                week.forEach { level ->
                    val color = if (level < 0) Color.Transparent else if (level == 0) Surface2 else accent.copy(alpha = 0.25f + 0.1875f * level)
                    Box(Modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(4.dp)).background(color))
                }
            }
        }
    }
}

/** Le bilan de l'année : un toucher avance, à gauche on revient. */
@Composable
private fun StoryDialog(pages: List<JSONObject>, onClose: () -> Unit) {
    var page by remember { mutableIntStateOf(0) }
    val colors = listOf(0xFF0D9488 to 0xFF4338CA, 0xFFF97316 to 0xFFDB2777, 0xFF7C3AED to 0xFF2563EB, 0xFF0F766E to 0xFF16A34A, 0xFFDC2626 to 0xFF7C3AED, 0xFF1D4ED8 to 0xFF020617)
    val shown = pages.getOrNull(page) ?: return
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        val (from, to) = colors[page % colors.size]
        Box(Modifier.fillMaxSize().background(Brush.linearGradient(listOf(Color(from), Color(to))))) {
            Column(Modifier.fillMaxSize().padding(32.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                Text(shown.optString("emoji"), fontSize = 80.sp)
                Spacer(Modifier.height(20.dp))
                Text(shown.optString("big"), color = Color.White, fontSize = 34.sp, lineHeight = 41.sp, fontWeight = FontWeight.Black, textAlign = TextAlign.Center, maxLines = 5, overflow = TextOverflow.Ellipsis)
                Spacer(Modifier.height(16.dp))
                Text(shown.optString("small"), color = Color.White.copy(alpha = 0.9f), fontSize = 18.sp, lineHeight = 24.sp, textAlign = TextAlign.Center)
            }
            Row(Modifier.fillMaxSize()) {
                Box(Modifier.weight(1f).fillMaxSize().clickable { if (page > 0) page-- })
                Box(Modifier.weight(2f).fillMaxSize().clickable { if (page < pages.size - 1) page++ else onClose() })
            }
            Row(Modifier.align(Alignment.BottomCenter).padding(bottom = 48.dp), horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                pages.indices.forEach { Box(Modifier.size(8.dp).clip(CircleShape).background(Color.White.copy(alpha = if (it == page) 1f else 0.4f))) }
            }
            IconButton(onClick = onClose, modifier = Modifier.align(Alignment.TopEnd).padding(top = 40.dp, end = 12.dp)) {
                Icon(Icons.Rounded.Close, stringResource(R.string.close), tint = Color.White)
            }
        }
    }
}

// MARK: Profil vivant

/** La photo de profil réagit : un toucher propose de l'agrandir, de la changer ou de la retirer. */
@Composable
fun EditablePhoto(size: Dp, progress: Float? = null) {
    val context = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    var large by remember { mutableStateOf(false) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) {
            runCatching { context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            Prefs.profilePhoto.value = uri.toString()
        }
    }
    val photo = Prefs.profilePhoto.value
    if (large) Dialog(onDismissRequest = { large = false }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize().background(Color.Black).clickable { large = false }, contentAlignment = Alignment.Center) {
            AsyncImage(photo, null, contentScale = ContentScale.Fit, modifier = Modifier.fillMaxSize())
        }
    }
    Box(Modifier.size(size + 10.dp), contentAlignment = Alignment.Center) {
        if (progress != null) CircularProgressIndicator(progress = { progress }, color = accent, trackColor = accent.copy(alpha = 0.22f), strokeWidth = 3.5.dp, modifier = Modifier.fillMaxSize())
        else Box(Modifier.fillMaxSize().border(3.dp, accent, CircleShape))
        Box(Modifier.clip(CircleShape).clickable { menu = true }) { ProfilePhoto(size) }
        Icon(Icons.Rounded.AddAPhoto, stringResource(R.string.pf_choose), tint = Color.White,
            modifier = Modifier.align(Alignment.BottomEnd).clip(CircleShape).background(accent).padding(5.dp).size(size * 0.18f))
        DropdownMenu(menu, onDismissRequest = { menu = false }) {
            if (photo.isNotBlank()) DropdownMenuItem(text = { Text(stringResource(R.string.pf_enlarge)) }, onClick = { menu = false; large = true })
            DropdownMenuItem(text = { Text(stringResource(R.string.pf_choose)) }, onClick = {
                menu = false
                picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
            })
            if (photo.isNotBlank()) DropdownMenuItem(text = { Text(stringResource(R.string.profile_remove_photo)) }, onClick = { menu = false; Prefs.profilePhoto.value = "" })
        }
    }
}

/** En haut de « Mon espace » : la photo, le nom, le @pseudo et le niveau se touchent. */
@Composable
fun LiveProfileHeader(modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val level = InsightCenter.level
    LaunchedEffect(Engine.ready, MySpace.revision) { InsightCenter.refresh() }
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        EditablePhoto(76.dp, level?.optDouble("value", 0.0)?.toFloat()?.coerceIn(0.02f, 1f))
        Spacer(Modifier.width(13.dp))
        Column(Modifier.weight(1f)) {
            Row(Modifier.clip(RoundedCornerShape(8.dp)).clickable { SettingsNav.open(SettingsPage.Profile) }.padding(vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(Prefs.profileName.value.ifBlank { stringResource(R.string.your_name) }, color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                Icon(Icons.Rounded.Edit, stringResource(R.string.ms_edit), tint = Muted, modifier = Modifier.padding(start = 6.dp).size(15.dp))
            }
            val pseudo = Prefs.profilePseudo.value
            if (pseudo.isNotBlank()) Text("@$pseudo", color = accent, fontSize = 14.sp, fontWeight = FontWeight.Medium, maxLines = 1,
                modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable {
                    clipboard.setText(AnnotatedString("@$pseudo"))
                    Toast.makeText(context, context.getString(R.string.pf_copied), Toast.LENGTH_SHORT).show()
                }.padding(vertical = 2.dp))
            if (Prefs.profileBio.value.isNotBlank()) Text(Prefs.profileBio.value, color = Muted, fontSize = 13.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
            if (level != null) Text("★ " + level.optString("name") + " · " + level.optString("rank"), color = accent, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1,
                modifier = Modifier.padding(top = 5.dp).clip(CircleShape).background(accent.copy(alpha = 0.14f)).clickable { SettingsNav.open(SettingsPage.Discover) }.padding(horizontal = 10.dp, vertical = 5.dp))
        }
    }
}

// MARK: Entre amis (visible seulement si le serveur le propose)

internal val reactions = listOf("love" to "❤️", "fire" to "🔥", "clap" to "👏", "laugh" to "😂", "wow" to "😮")
private val moods = listOf("🎧", "😍", "🔥", "🎬", "🕺", "😴", "😢", "💪")

@Composable
internal fun ReactionBar(post: String, report: (String?) -> Unit) {
    val social = Account.social ?: return
    val known = social.optJSONObject("reactions")?.optJSONObject(post)
    val mine = if (known == null || known.isNull("mine")) "" else known.optString("mine")
    Row(Modifier.horizontalScroll(rememberScrollState()).padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        reactions.forEach { (kind, emoji) ->
            val count = known?.optJSONObject("counts")?.optInt(kind) ?: 0
            Text(if (count > 0) "$emoji $count" else emoji, color = Ink, fontSize = 13.sp,
                modifier = Modifier.clip(CircleShape).background(if (mine == kind) accent.copy(alpha = 0.3f) else Surface2)
                    .clickable { Account.exchange("react", JSONObject().put("item", post).put("kind", if (mine == kind) "" else kind), report) }
                    .padding(horizontal = 9.dp, vertical = 6.dp))
        }
    }
}

/** Humeur, conseils reçus et classement, en haut du fil. */
@Composable
internal fun SocialSections(report: (String?) -> Unit) {
    val social = Account.social ?: return
    val mine = Account.profile?.let { social.optJSONObject("moods")?.optJSONObject(it.id) }
    var text by remember { mutableStateOf(mine?.optString("text").orEmpty()) }
    fun mood(emoji: String) = Account.exchange("mood", JSONObject().put("emoji", emoji).put("text", text), report)
    ProCard {
        Text(stringResource(R.string.so_mood), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
        OutlinedTextField(text, { text = it.take(60) }, singleLine = true, label = { Text(stringResource(R.string.so_words)) }, modifier = Modifier.fillMaxWidth())
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            moods.forEach { emoji ->
                Box(Modifier.size(46.dp).clip(CircleShape).background(if (mine?.optString("emoji") == emoji) accent.copy(alpha = 0.3f) else Surface2).clickable { mood(emoji) },
                    contentAlignment = Alignment.Center) { Text(emoji, fontSize = 23.sp) }
            }
        }
        Hint(stringResource(R.string.so_mood_text))
        if (mine != null) TextButton(onClick = { text = ""; mood("") }) { Text(stringResource(R.string.so_mood_off)) }
    }
    val inbox = social.optJSONArray("inbox").objects()
    if (inbox.isNotEmpty()) ProCard {
        Text(stringResource(R.string.so_inbox), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
        inbox.forEach { item ->
            val author = remember(item) { Member(item.getJSONObject("author")) }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Photo(author, 38.dp)
                Column(Modifier.weight(1f).padding(start = 12.dp)) {
                    Hint(stringResource(R.string.so_advises, author.name))
                    Text(item.optString("title"), color = Ink, fontSize = 15.sp, lineHeight = 19.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    if (item.optString("note").isNotEmpty()) Hint(item.optString("note"))
                }
                IconButton(onClick = {
                    SearchModel.query = item.optString("title")
                    SearchModel.run()
                    com.faxel.app.update.ChangeNavigator.request = "rechercher"
                }) { Icon(Icons.Rounded.Search, stringResource(R.string.pro_find), tint = accent) }
                IconButton(onClick = { Account.exchange("dismiss", JSONObject().put("item", item.optString("id")), report) }) { Icon(Icons.Rounded.Close, stringResource(R.string.delete), tint = Muted) }
            }
        }
    }
    val ranking = social.optJSONArray("ranking").objects()
    if (ranking.size > 1) ProCard {
        Text(stringResource(R.string.so_ranking), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
        ranking.forEachIndexed { index, person ->
            val me = person.optBoolean("mine")
            Row {
                Text(listOf("🥇", "🥈", "🥉").getOrNull(index) ?: "${index + 1}", color = Ink, fontSize = 16.sp, modifier = Modifier.width(34.dp))
                Text(if (me) stringResource(R.string.so_you) else person.optString("name"), color = Ink, fontSize = 15.sp, fontWeight = if (me) FontWeight.Bold else FontWeight.Medium, maxLines = 1, modifier = Modifier.weight(1f))
                Text(MySpace.spent(person.optDouble("seconds", 0.0)), color = Muted, fontSize = 14.sp)
            }
        }
    }
}

/** « Conseiller un titre » : choisi dans ce qu'on a lu récemment, avec un petit mot. */
@Composable
internal fun AdviseDialog(person: Member, onClose: () -> Unit) {
    val context = LocalContext.current
    var note by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    val recent = remember { MySpace.journal.events.filter { it.seconds >= 8 }.distinctBy { it.title }.take(60) }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.so_advise)) },
        confirmButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.cancel)) } },
        text = {
            Column {
                OutlinedTextField(note, { note = it.take(140) }, label = { Text(stringResource(R.string.so_note)) }, modifier = Modifier.fillMaxWidth())
                error?.let { Hint(it, Color(0xFFF59E0B)) }
                Column(Modifier.heightIn(max = 340.dp).verticalScroll(rememberScrollState())) {
                    recent.forEach { event ->
                        Text((if (event.video) "▶  " else "♫  ") + event.title, color = Ink, fontSize = 15.sp, maxLines = 2, overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.fillMaxWidth().clickable {
                                Account.exchange("suggest", JSONObject().put("id", person.id).put("title", event.title).put("video", event.video).put("note", note)) { message ->
                                    error = message
                                    if (message == null) {
                                        Toast.makeText(context, context.getString(R.string.so_advised), Toast.LENGTH_SHORT).show()
                                        onClose()
                                    }
                                }
                            }.padding(vertical = 11.dp))
                    }
                }
            }
        },
    )
}
