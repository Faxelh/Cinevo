package com.faxel.app.ui

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Shader
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import android.text.TextUtils
import android.text.format.DateFormat
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Apps
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.BarChart
import androidx.compose.material.icons.rounded.Badge
import androidx.compose.material.icons.rounded.BugReport
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Code
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.Feedback
import androidx.compose.material.icons.rounded.Help
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Language
import androidx.compose.material.icons.rounded.Lightbulb
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.QueueMusic
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material.icons.rounded.StarBorder
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import com.faxel.app.R
import com.faxel.app.data.Account
import com.faxel.app.data.Entry
import com.faxel.app.data.MySpace
import com.faxel.app.data.PlayJournal
import com.faxel.app.data.Prefs
import com.faxel.app.data.str
import com.faxel.app.engine.Engine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

// Pages de « Mon espace », affichées dans les Réglages (mêmes contenus que sur iPhone).

@Composable
private fun SpaceCard(content: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 5.dp).clip(RoundedCornerShape(18.dp)).background(Surface1)) { content() }
}

@Composable
private fun SpaceTitle(text: String) {
    Text(text.uppercase(), color = Muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = 20.dp, top = 16.dp, bottom = 3.dp))
}

/** Icône dans un carré teinté, titre, explication en gris. */
@Composable
private fun SpaceRow(icon: ImageVector, title: String, detail: String = "", value: String = "", onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        SpaceIcon(icon)
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            if (detail.isNotEmpty()) Text(detail, color = Muted, fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        if (value.isNotEmpty()) Text(value, color = Muted, fontSize = 14.sp)
        Icon(Icons.Rounded.ChevronRight, null, tint = Muted, modifier = Modifier.size(22.dp))
    }
}

@Composable
private fun SpaceIcon(icon: ImageVector) {
    Box(Modifier.size(40.dp).clip(RoundedCornerShape(12.dp)).background(accent.copy(alpha = 0.14f)), contentAlignment = Alignment.Center) {
        Icon(icon, null, tint = accent, modifier = Modifier.size(21.dp))
    }
}

/** Le profil, en grand : photo, nom, pseudo et bio. */
@Composable
fun SpaceHeader(size: Dp, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        ProfilePhoto(size)
        Spacer(Modifier.width(15.dp))
        Column(Modifier.weight(1f)) {
            Text(Prefs.profileName.value.ifBlank { stringResource(R.string.your_name) }, color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (Prefs.profilePseudo.value.isNotBlank()) Text("@" + Prefs.profilePseudo.value, color = accent, fontSize = 14.sp, fontWeight = FontWeight.Medium, maxLines = 1)
            if (Prefs.profileBio.value.isNotBlank()) Text(Prefs.profileBio.value, color = Muted, fontSize = 13.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
fun MySpacePage() {
    fun library(section: Section) {
        LibraryModel.show(section)
        TabReturn.library = Tab.Settings
        SpaceNav.library = true
    }
    Column {
        SpaceCard {
            LiveProfileHeader(Modifier.padding(16.dp))
            SpaceRow(Icons.Rounded.Edit, stringResource(R.string.ms_edit), stringResource(R.string.ms_edit_text)) { SettingsNav.open(SettingsPage.Profile) }
        }
        LaunchedEffect(Engine.ready) { if (Engine.ready) Account.restore() }
        SpaceTitle(stringResource(R.string.pro_name))
        SpaceCard {
            SpaceRow(Icons.Rounded.Language, stringResource(R.string.pro_row), Account.profile?.let { "@" + it.handle } ?: stringResource(R.string.pro_row_text), count(Account.requests)) {
                SettingsNav.open(SettingsPage.AccountPro)
            }
        }
        SpaceTitle(stringResource(R.string.ms_contents))
        SpaceCard {
            SpaceRow(Icons.Rounded.Favorite, stringResource(R.string.favorites), stringResource(R.string.ms_fav_text), count(Engine.favorites.size)) { library(Section.Favorites) }
            SpaceRow(Icons.Rounded.QueueMusic, stringResource(R.string.ms_playlists), stringResource(R.string.ms_playlists_text), count(Engine.playlists.size)) { library(Section.Playlists) }
            SpaceRow(Icons.Rounded.History, stringResource(R.string.ms_history), stringResource(R.string.ms_history_text)) { SettingsNav.open(SettingsPage.PlayHistory) }
            SpaceRow(Icons.Rounded.Star, stringResource(R.string.ms_reviews), stringResource(R.string.ms_reviews_text), count(MySpace.reviews.size)) { SettingsNav.open(SettingsPage.Reviews) }
        }
        SpaceTitle(stringResource(R.string.ms_figures))
        SpaceCard {
            SpaceRow(Icons.Rounded.PlayCircle, stringResource(R.string.tv_title), stringResource(R.string.tv_text)) { SettingsNav.open(SettingsPage.MyTv) }
            SpaceRow(Icons.Rounded.Star, stringResource(R.string.club_title), stringResource(R.string.club_text)) { SettingsNav.open(SettingsPage.Club) }
            SpaceRow(Icons.Rounded.Lightbulb, stringResource(R.string.idea_title), stringResource(R.string.idea_text)) { SettingsNav.open(SettingsPage.Ideas) }
            SpaceRow(Icons.Rounded.AutoAwesome, stringResource(R.string.di_title), stringResource(R.string.di_text)) { SettingsNav.open(SettingsPage.Discover) }
            SpaceRow(Icons.Rounded.BarChart, stringResource(R.string.ms_stats), stringResource(R.string.ms_stats_text)) { SettingsNav.open(SettingsPage.Stats) }
            SpaceRow(Icons.Rounded.Badge, stringResource(R.string.ms_card), stringResource(R.string.ms_card_text)) { SettingsNav.open(SettingsPage.ShareCard) }
        }
        SpaceTitle(stringResource(R.string.ms_privacy))
        SpaceCard {
            Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.ms_keep), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                Switch(Prefs.keepHistory.value, { Prefs.keepHistory.value = it })
            }
            Text(stringResource(R.string.ms_keep_text), color = Muted, fontSize = 13.sp, modifier = Modifier.padding(start = 14.dp, end = 14.dp, bottom = 12.dp))
        }
        SpaceTitle(stringResource(R.string.ms_help_title))
        SpaceCard { HelpRows() }
    }
}

private fun count(n: Int) = if (n > 0) "$n" else ""

@Composable
fun HelpRows() {
    SpaceRow(Icons.Rounded.Help, stringResource(R.string.ms_faq), stringResource(R.string.ms_faq_text)) { SettingsNav.open(SettingsPage.Faq) }
    SpaceRow(Icons.Rounded.Favorite, stringResource(R.string.chk_title), stringResource(R.string.chk_detail)) { SettingsNav.open(SettingsPage.Checkup) }
    SpaceRow(Icons.Rounded.Feedback, stringResource(R.string.ms_feedback), stringResource(R.string.ms_feedback_text)) { SettingsNav.open(SettingsPage.Feedback) }
    SpaceRow(Icons.Rounded.Info, stringResource(R.string.ms_about), stringResource(R.string.ms_about_text)) { SettingsNav.open(SettingsPage.About) }
}

/** Demande d'ouvrir la Bibliothèque depuis « Mon espace » (suivie par l'écran principal). */
object SpaceNav {
    var library by mutableStateOf(false)
}

/** L'onglet d'où l'on est venu : « retour » y ramène, au lieu de rester dans l'onglet ouvert. */
object TabReturn {
    var library by mutableStateOf<Tab?>(null)
    var settings by mutableStateOf<Tab?>(null)
    /** Onglet demandé ; Root l'affiche. */
    var request by mutableStateOf<Tab?>(null)

    fun fromLibrary() { request = library; library = null }

    /** Un autre onglet est affiché : ce qui n'a plus de sens est oublié. */
    fun shown(tab: Tab) {
        if (tab != Tab.Library) library = null
        if (tab != Tab.Settings && !(tab == Tab.Library && library == Tab.Settings)) settings = null
    }
}

// MARK: Historique

@Composable
internal fun SpaceCover(entry: Entry?, video: Boolean) {
    val modifier = Modifier.size(width = if (video) 74.dp else 44.dp, height = 44.dp).clip(RoundedCornerShape(8.dp))
    if (entry != null) Thumb(entry.thumbnail, entry.path, modifier = modifier) else Box(modifier.background(Surface2))
}

@Composable
fun PlayHistoryPage() {
    val context = LocalContext.current
    var filter by remember { mutableIntStateOf(0) }
    var most by remember { mutableIntStateOf(60) }
    var confirm by remember { mutableStateOf(false) }
    val revision = MySpace.revision
    val events = remember(revision, filter, most) { MySpace.journal.events.filter { it.seconds >= 8 && (filter == 0 || it.video == (filter == 1)) } }
    if (confirm) AlertDialog(
        onDismissRequest = { confirm = false },
        title = { Text(stringResource(R.string.ms_clear_title)) },
        confirmButton = { TextButton(onClick = { MySpace.clearJournal(); confirm = false }) { Text(stringResource(R.string.wm_clear)) } },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text(stringResource(R.string.cancel)) } },
    )
    Column {
        Row(Modifier.padding(horizontal = 14.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Chip(stringResource(R.string.ms_all), filter == 0) { filter = 0 }
            Chip(stringResource(R.string.videos), filter == 1) { filter = 1 }
            Chip(stringResource(R.string.music), filter == 2) { filter = 2 }
            Spacer(Modifier.weight(1f))
            if (events.isNotEmpty()) IconButton(onClick = { confirm = true }) { Icon(Icons.Rounded.Delete, stringResource(R.string.wm_clear), tint = Muted) }
        }
        if (events.isEmpty()) EmptyState(stringResource(R.string.ms_nothing), stringResource(R.string.ms_nothing_text), Icons.Rounded.History)
        val day = remember { SimpleDateFormat("EEEE d MMMM", Locale.getDefault()) }
        val hour = remember { DateFormat.getTimeFormat(context) }
        events.take(most).groupBy { day.format(Date((it.start * 1000).toLong())) }.forEach { (title, list) ->
            SpaceTitle(title)
            SpaceCard { list.forEach { event -> HistoryRow(event, hour.format(Date((event.start * 1000).toLong()))) } }
        }
        if (events.size > most) TextButton(onClick = { most += 100 }, modifier = Modifier.align(Alignment.CenterHorizontally)) { Text(stringResource(R.string.ms_more)) }
    }
}

@Composable
private fun HistoryRow(event: PlayJournal.Event, hour: String) {
    val context = LocalContext.current
    val entry = remember(event.path, Engine.entries) { Engine.entries.firstOrNull { it.path == event.path && it.exists } }
    Row(
        Modifier.fillMaxWidth().clickable(enabled = entry != null) { entry?.let { openEntry(context, it, listOf(it)) {} } }.padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SpaceCover(entry, event.video)
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(event.title, color = if (entry == null) Muted else Ink, fontSize = 15.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(hour + " · " + MySpace.spent(event.seconds), color = Muted, fontSize = 12.sp)
        }
        IconButton(onClick = { MySpace.forget(event) }) { Icon(Icons.Rounded.Close, stringResource(R.string.delete), tint = Muted, modifier = Modifier.size(18.dp)) }
    }
}

// MARK: Notes et avis

@Composable
private fun Stars(value: Int, size: Dp, pick: ((Int) -> Unit)? = null) {
    Row(horizontalArrangement = Arrangement.spacedBy(if (pick == null) 1.dp else 6.dp)) {
        (1..5).forEach { n ->
            Icon(
                if (n <= value) Icons.Rounded.Star else Icons.Rounded.StarBorder, if (pick == null) null else "$n/5", tint = if (n <= value) Color(0xFFFFC107) else Muted,
                modifier = Modifier.size(size).then(if (pick == null) Modifier else Modifier.clickable { pick(if (n == value) 0 else n) }),
            )
        }
    }
}

@Composable
fun ReviewsPage() {
    var choosing by remember { mutableStateOf(false) }
    if (choosing) ChooseEntry(onClose = { choosing = false }) { choosing = false; MySpace.reviewing = it }
    Column {
        OutlinedButton(onClick = { choosing = true }, modifier = Modifier.padding(horizontal = 14.dp, vertical = 6.dp)) {
            Icon(Icons.Rounded.Add, null)
            Spacer(Modifier.width(6.dp))
            Text(stringResource(R.string.ms_rate_one))
        }
        val list = MySpace.reviews.entries.sortedByDescending { it.value.date }
        if (list.isEmpty()) EmptyState(stringResource(R.string.ms_no_review), stringResource(R.string.ms_no_review_text), Icons.Rounded.Star)
        else SpaceCard {
            list.forEach { (path, review) ->
                val entry = remember(path, Engine.entries) { Engine.entries.firstOrNull { it.path == path } }
                Row(Modifier.fillMaxWidth().clickable(enabled = entry != null) { MySpace.reviewing = entry }.padding(horizontal = 14.dp, vertical = 10.dp)) {
                    SpaceCover(entry, entry?.isAudio != true)
                    Column(Modifier.weight(1f).padding(horizontal = 12.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text(review.title, color = Ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        if (review.stars > 0) Stars(review.stars, 15.dp)
                        if (review.text.isNotEmpty()) Text(review.text, color = Muted, fontSize = 14.sp, maxLines = 4, overflow = TextOverflow.Ellipsis)
                    }
                    IconButton(onClick = { MySpace.review(path, "", 0, "") }) { Icon(Icons.Rounded.Close, stringResource(R.string.delete), tint = Muted, modifier = Modifier.size(18.dp)) }
                }
            }
        }
    }
}

@Composable
private fun ChooseEntry(onClose: () -> Unit, onPick: (Entry) -> Unit) {
    var search by remember { mutableStateOf("") }
    val all = remember(Engine.entries) { Engine.entries.filter { it.exists && !it.isFolder } }
    val found = remember(search, all) { all.filter { search.isBlank() || it.title.contains(search.trim(), ignoreCase = true) }.take(40) }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.ms_rate_one)) },
        text = {
            Column(Modifier.heightIn(max = 420.dp)) {
                OutlinedTextField(search, { search = it }, modifier = Modifier.fillMaxWidth(), singleLine = true)
                Spacer(Modifier.height(8.dp))
                androidx.compose.foundation.lazy.LazyColumn {
                    items(found.size) { k ->
                        val entry = found[k]
                        Row(Modifier.fillMaxWidth().clickable { onPick(entry) }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                            SpaceCover(entry, !entry.isAudio)
                            Text(entry.title, fontSize = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(start = 10.dp))
                        }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.close)) } },
    )
}

/** « Ma note » : étoiles et commentaire. */
@Composable
fun ReviewDialog(entry: Entry, onClose: () -> Unit) {
    val known = MySpace.reviews[entry.path]
    var stars by remember(entry.path) { mutableIntStateOf(known?.stars ?: 0) }
    var text by remember(entry.path) { mutableStateOf(known?.text.orEmpty()) }
    var share by remember(entry.path) { mutableStateOf(false) }
    val context = LocalContext.current
    LaunchedEffect(Unit) { Account.restore() }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.ms_my_review)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(entry.title, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Stars(stars, 36.dp) { stars = it }
                OutlinedTextField(text, { text = it.take(1000) }, modifier = Modifier.fillMaxWidth().heightIn(min = 110.dp), placeholder = { Text(stringResource(R.string.ms_review_hint)) })
                Text("${text.length}/1000 · " + stringResource(if (share) R.string.pro_share_on else R.string.ms_review_private), color = Muted, fontSize = 12.sp)
                if (Account.profile != null && "/.coffre/" !in entry.path) Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.pro_share), modifier = Modifier.weight(1f))
                    Switch(share, { share = it })
                }
            }
        },
        confirmButton = {
            TextButton(enabled = stars > 0 || text.isNotBlank(), onClick = {
                MySpace.review(entry.path, entry.title, stars, text)
                if (share) Account.share(entry.title, !entry.isAudio, stars, text) { message ->
                    android.widget.Toast.makeText(context, message ?: context.getString(R.string.pro_shared_ok), android.widget.Toast.LENGTH_LONG).show()
                }
                onClose()
            }) { Text(stringResource(R.string.ms_save)) }
        },
        dismissButton = {
            Row {
                if (known != null) TextButton(onClick = { MySpace.review(entry.path, "", 0, ""); onClose() }) { Text(stringResource(R.string.ms_review_remove)) }
                TextButton(onClick = onClose) { Text(stringResource(R.string.cancel)) }
            }
        },
    )
}

// MARK: Statistiques

@Composable
fun StatsPage() {
    val revision = MySpace.revision
    val journal = MySpace.journal
    val recent = remember(revision) { MySpace.recentDays(7) }
    val week = remember(revision) { recent.map { journal.days[it]?.total ?: 0.0 } }
    val streak = remember(revision) { journal.streak(MySpace.recentDays(366)) }
    val stars = MySpace.reviews.values.map { it.stars }.filter { it > 0 }
    Column {
        Row(Modifier.padding(horizontal = 14.dp, vertical = 5.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Tile(MySpace.spent(journal.video + journal.audio), stringResource(R.string.ms_total), Modifier.weight(1f))
            Tile(MySpace.spent(week.sum()), stringResource(R.string.ms_week), Modifier.weight(1f))
        }
        Row(Modifier.padding(horizontal = 14.dp, vertical = 5.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Tile(stringResource(R.string.ms_days, streak), stringResource(R.string.ms_streak), Modifier.weight(1f))
            Tile(if (stars.isEmpty()) "—" else String.format(Locale.getDefault(), "%.1f/5", stars.average()), stringResource(R.string.ms_average), Modifier.weight(1f))
        }
        SpaceTitle(stringResource(R.string.ms_this_week))
        SpaceCard {
            val most = maxOf(week.maxOrNull() ?: 0.0, 60.0)
            Row(Modifier.fillMaxWidth().height(150.dp).padding(14.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.Bottom) {
                for (k in recent.indices.reversed()) {
                    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(if (week[k] >= 60) "${(week[k] / 60).toInt()}" else "", color = Muted, fontSize = 10.sp)
                        Box(Modifier.fillMaxWidth().height((5 + 80 * week[k] / most).dp).clip(RoundedCornerShape(5.dp)).background(if (week[k] > 0) accent else Surface2))
                        Spacer(Modifier.height(5.dp))
                        Text(weekday(k), color = Muted, fontSize = 11.sp, maxLines = 1)
                    }
                }
            }
        }
        Tops(remember(revision) { journal.top(5, true) }, stringResource(R.string.ms_top_videos))
        Tops(remember(revision) { journal.top(5, false) }, stringResource(R.string.ms_top_songs))
        SpaceCard { SpaceRow(Icons.Rounded.Badge, stringResource(R.string.ms_card), stringResource(R.string.ms_card_text)) { SettingsNav.open(SettingsPage.ShareCard) } }
    }
}

private fun weekday(ago: Int): String =
    SimpleDateFormat("EEE", Locale.getDefault()).format(Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, -ago) }.time)

@Composable
private fun Tile(value: String, label: String, modifier: Modifier) {
    Column(modifier.clip(RoundedCornerShape(16.dp)).background(Surface1).padding(14.dp)) {
        Text(value, color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(label, color = Muted, fontSize = 12.sp, maxLines = 2)
    }
}

@Composable
private fun Tops(list: List<PlayJournal.Top>, title: String) {
    if (list.isEmpty()) return
    SpaceTitle(title)
    SpaceCard {
        list.forEachIndexed { k, item ->
            Row(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("${k + 1}", color = accent, fontSize = 17.sp, fontWeight = FontWeight.Bold, modifier = Modifier.width(26.dp))
                Text(item.title, color = Ink, fontSize = 15.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                Spacer(Modifier.width(8.dp))
                Text(MySpace.spent(item.seconds), color = Muted, fontSize = 13.sp)
            }
        }
    }
}

// MARK: Carte à partager

@Composable
fun ShareCardPage() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var titles by remember { mutableStateOf(false) }
    var card by remember { mutableStateOf<Bitmap?>(null) }
    val brand = accent.toArgb()
    val videos = remember(Engine.entries) { Engine.entries.count { it.isVideo && it.exists } }
    val songs = remember(Engine.entries) { Engine.entries.count { it.isAudio && it.exists } }
    LaunchedEffect(titles, brand, videos, songs) {
        val journal = MySpace.journal
        val figures = listOf(
            MySpace.spent(journal.video + journal.audio) to str(R.string.ms_total), str(R.string.ms_days, journal.streak(MySpace.recentDays(366))) to str(R.string.ms_streak),
            "$videos" to str(R.string.ms_videos), "$songs" to str(R.string.ms_songs),
        )
        val favorite = if (titles) journal.top(1).firstOrNull()?.title else null
        card = withContext(Dispatchers.Default) { runCatching { drawCard(context, brand, figures, favorite) }.getOrNull() }
    }
    Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        card?.let { image ->
            Image(
                image.asImageBitmap(), stringResource(R.string.ms_card), contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxWidth().aspectRatio(image.width.toFloat() / image.height).clip(RoundedCornerShape(22.dp)),
            )
        }
        Button(
            enabled = card != null, modifier = Modifier.fillMaxWidth().height(48.dp),
            onClick = {
                val image = card ?: return@Button
                scope.launch {
                    val file = withContext(Dispatchers.IO) {
                        File(shareFolder(context), "Ma carte Cinevo.png").also { f -> f.outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) } }
                    }
                    Exporter.share(context, listOf(file))
                }
            },
        ) { Text(stringResource(R.string.ms_share_card), fontWeight = FontWeight.Bold) }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.ms_show_title), color = Ink, modifier = Modifier.weight(1f))
            Switch(titles, { titles = it })
        }
        Text(stringResource(R.string.ms_card_private), color = Muted, fontSize = 13.sp)
    }
}

/** Dossier que les autres applications peuvent lire, seulement pour le fichier partagé. */
private fun shareFolder(context: Context) = File(context.filesDir, "partage").apply { mkdirs() }

/** L'image partagée : taille fixe, lisible dans une conversation. */
private fun drawCard(context: Context, brand: Int, figures: List<Pair<String, String>>, favorite: String?): Bitmap {
    val width = 1080
    val margin = 72f
    fun paint(size: Float, bold: Boolean, alpha: Int = 255) = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        textSize = size
        color = android.graphics.Color.WHITE
        this.alpha = alpha
        typeface = Typeface.create(Typeface.SANS_SERIF, if (bold) Typeface.BOLD else Typeface.NORMAL)
    }
    fun layout(text: String, paint: TextPaint, room: Int, lines: Int): StaticLayout =
        StaticLayout.Builder.obtain(text, 0, text.length, paint, room).setMaxLines(lines).setEllipsize(TextUtils.TruncateAt.END).setAlignment(Layout.Alignment.ALIGN_NORMAL).build()

    val room = (width - 2 * margin).toInt()
    val name = Prefs.profileName.value.ifBlank { "Cinevo" }
    val pseudo = Prefs.profilePseudo.value
    val bio = Prefs.profileBio.value.takeIf { it.isNotBlank() }?.let { layout(it, paint(42f, false, 230), room, 3) }
    val best = favorite?.let { layout(it, paint(48f, true), room, 2) }
    val height = (72 + 230 + 54 + (bio?.let { it.height + 48 } ?: 0) + 2 * 190 + 30 + (best?.let { it.height + 110 } ?: 0) + 130).toInt()
    val image = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(image)
    canvas.drawRect(0f, 0f, width.toFloat(), height.toFloat(), Paint().apply {
        shader = LinearGradient(0f, 0f, width.toFloat(), height.toFloat(), brand, android.graphics.Color.rgb(13, 18, 41), Shader.TileMode.CLAMP)
    })
    // Photo ronde
    val radius = 115f
    val cx = margin + radius
    val cy = 72f + radius
    val photo = Prefs.profilePhoto.value.takeIf { it.isNotBlank() }?.let { link ->
        runCatching { context.contentResolver.openInputStream(Uri.parse(link))?.use { BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = 2 }) } }.getOrNull()
    }
    if (photo != null) {
        val scale = 2 * radius / minOf(photo.width, photo.height)
        val fit = Matrix().apply { setScale(scale, scale); postTranslate(cx - photo.width * scale / 2, cy - photo.height * scale / 2) }
        canvas.drawCircle(cx, cy, radius, Paint(Paint.ANTI_ALIAS_FLAG).apply { shader = BitmapShader(photo, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply { setLocalMatrix(fit) } })
    } else {
        canvas.drawCircle(cx, cy, radius, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = android.graphics.Color.WHITE; alpha = 50 })
        val letter = paint(120f, true)
        canvas.drawText(name.take(1).uppercase(), cx - letter.measureText(name.take(1).uppercase()) / 2, cy + 42, letter)
    }
    canvas.drawCircle(cx, cy, radius, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = android.graphics.Color.WHITE; style = Paint.Style.STROKE; strokeWidth = 7f })
    val left = cx + radius + 42
    canvas.save()
    canvas.translate(left, cy - if (pseudo.isBlank()) 44f else 72f)
    layout(name, paint(72f, true), (width - margin - left).toInt(), 1).draw(canvas)
    canvas.restore()
    if (pseudo.isNotBlank()) canvas.drawText("@$pseudo", left, cy + 62, paint(42f, true, 215))
    var y = 72f + 230 + 54
    if (bio != null) { canvas.save(); canvas.translate(margin, y); bio.draw(canvas); canvas.restore(); y += bio.height + 48 }
    val box = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = android.graphics.Color.WHITE; alpha = 36 }
    val half = (room - 30) / 2f
    figures.forEachIndexed { k, (value, label) ->
        val x = margin + (k % 2) * (half + 30)
        val top = y + (k / 2) * 190
        canvas.drawRoundRect(x, top, x + half, top + 160, 42f, 42f, box)
        canvas.save()
        canvas.translate(x + 36, top + 22)
        layout(value, paint(56f, true), (half - 60).toInt(), 1).draw(canvas)
        canvas.restore()
        canvas.drawText(label, x + 36, top + 130, paint(36f, false, 215))
    }
    y += 2 * 190 + 30
    if (best != null) {
        canvas.drawText(str(R.string.ms_best), margin, y + 34, paint(36f, true, 205))
        canvas.save(); canvas.translate(margin, y + 52); best.draw(canvas); canvas.restore()
        y += best.height + 110
    }
    canvas.drawText("Cinevo · github.com/Faxelh/Cinevo", margin, y + 40, paint(36f, true, 215))
    return image
}

// MARK: Centre d'aide

@Composable
fun FaqPage() {
    val items = listOf(
        R.string.faq_download to R.string.faq_download_a, R.string.faq_subtitles to R.string.faq_subtitles_a, R.string.faq_watermark to R.string.faq_watermark_a,
        R.string.faq_compress to R.string.faq_compress_a, R.string.faq_fail to R.string.faq_fail_a, R.string.faq_private to R.string.faq_private_a,
    )
    var open by remember { mutableIntStateOf(-1) }
    Column {
        SpaceCard {
            items.forEachIndexed { k, (question, answer) ->
                Column(Modifier.fillMaxWidth().clickable { open = if (open == k) -1 else k }.padding(16.dp)) {
                    Text(stringResource(question), color = if (open == k) accent else Ink, fontSize = 16.sp, fontWeight = FontWeight.Medium)
                    if (open == k) Text(stringResource(answer), color = Muted, fontSize = 15.sp, lineHeight = 21.sp, modifier = Modifier.padding(top = 8.dp))
                }
            }
        }
        SpaceCard { SpaceRow(Icons.Rounded.Feedback, stringResource(R.string.ms_feedback), stringResource(R.string.ms_faq_missing)) { SettingsNav.open(SettingsPage.Feedback) } }
    }
}

// MARK: Avis

@Composable
fun FeedbackPage() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val prefs = remember { context.getSharedPreferences("rating", Context.MODE_PRIVATE) }
    val kinds = listOf(R.string.fb_bug to Icons.Rounded.BugReport, R.string.fb_idea to Icons.Rounded.Lightbulb, R.string.fb_thanks to Icons.Rounded.Favorite, R.string.fb_other to Icons.Rounded.MoreHoriz)
    var kind by remember { mutableIntStateOf(1) }
    var stars by remember { mutableIntStateOf(prefs.getInt("stars", 0)) }
    var text by remember { mutableStateOf(prefs.getString("draft", "").orEmpty()) }
    var shot by remember { mutableStateOf<File?>(null) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            shot = withContext(Dispatchers.IO) {
                runCatching {
                    File(shareFolder(context), "capture.jpg").also { file -> context.contentResolver.openInputStream(uri)!!.use { input -> file.outputStream().use { input.copyTo(it) } } }
                }.getOrNull()
            }
        }
    }
    val subject = "Cinevo · " + stringResource(kinds[kind].first) + if (stars > 0) " · $stars/5" else ""
    val message = (if (stars > 0) "★".repeat(stars) + "☆".repeat(5 - stars) + "\n\n" else "") + text + "\n\n— Cinevo " + FaxelApps.version(context) + " · " +
        Build.MANUFACTURER + " " + Build.MODEL + ", Android " + Build.VERSION.RELEASE
    val ready = stars > 0 || text.isNotBlank()

    fun mail() {
        val image = shot
        val intent = if (image == null) Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:" + FaxelApps.FEEDBACK_MAIL + "?subject=" + Uri.encode(subject) + "&body=" + Uri.encode(message)))
        else {
            val link = FileProvider.getUriForFile(context, context.packageName + ".files", image)
            Intent(Intent.ACTION_SEND).setType("image/jpeg").putExtra(Intent.EXTRA_EMAIL, arrayOf(FaxelApps.FEEDBACK_MAIL)).putExtra(Intent.EXTRA_SUBJECT, subject)
                .putExtra(Intent.EXTRA_TEXT, message).putExtra(Intent.EXTRA_STREAM, link).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION).apply {
                    clipData = ClipData.newRawUri(null, link)
                    // Seulement les applications d'e-mail.
                    selector = Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:"))
                }
        }
        runCatching { context.startActivity(intent) }.onSuccess { prefs.edit().remove("draft").apply() }
    }

    Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(stringResource(R.string.fb_what), color = Muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        for (line in kinds.indices.chunked(2)) Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            for (k in line) {
                val on = k == kind
                Row(
                    Modifier.weight(1f).clip(RoundedCornerShape(13.dp)).background(if (on) accent else Surface1).clickable { kind = k }.padding(horizontal = 12.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(kinds[k].second, null, tint = if (on) Color.White else accent, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(9.dp))
                    Text(stringResource(kinds[k].first), color = if (on) Color.White else Ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 2)
                }
            }
        }
        OutlinedTextField(
            text, { text = it.take(1000); prefs.edit().putString("draft", text).apply() }, modifier = Modifier.fillMaxWidth().heightIn(min = 140.dp),
            placeholder = { Text(stringResource(R.string.rate_hint)) },
        )
        Text("${text.length}/1000", color = Muted, fontSize = 12.sp)
        Stars(stars, 36.dp) { stars = it; prefs.edit().putInt("stars", it).apply() }
        OutlinedButton(onClick = { picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }, modifier = Modifier.fillMaxWidth()) {
            Text(stringResource(if (shot == null) R.string.fb_shot else R.string.fb_shot_change))
        }
        if (shot != null) Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.fb_shot_ok), color = Ink, fontSize = 14.sp, modifier = Modifier.weight(1f))
            TextButton(onClick = { shot?.delete(); shot = null }) { Text(stringResource(R.string.delete)) }
        }
        Text(stringResource(R.string.fb_shot_text), color = Muted, fontSize = 12.sp)
        Button(onClick = { mail() }, enabled = ready, modifier = Modifier.fillMaxWidth().height(48.dp)) { Text(stringResource(R.string.rate_mail), fontWeight = FontWeight.Bold) }
        OutlinedButton(
            onClick = { FaxelApps.open(context, "https://github.com/" + FaxelApps.ME_REPO + "/issues/new?title=" + Uri.encode(subject) + "&body=" + Uri.encode(message)) },
            enabled = ready, modifier = Modifier.fillMaxWidth(),
        ) { Text(stringResource(R.string.rate_github)) }
        OutlinedButton(
            onClick = { runCatching { context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, subject + "\n\n" + message), subject)) } },
            enabled = ready, modifier = Modifier.fillMaxWidth(),
        ) { Text(stringResource(R.string.rate_share)) }
        Text(stringResource(R.string.fb_private), color = Muted, fontSize = 12.sp)
    }
}

// MARK: À propos

@Composable
fun AboutPage() {
    val context = LocalContext.current
    var apps by remember { mutableStateOf(false) }
    if (apps) OtherAppDialog { apps = false }
    Column {
        Column(Modifier.fillMaxWidth().padding(vertical = 14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Image(androidx.compose.ui.res.painterResource(R.drawable.app_cinevo), null, Modifier.size(100.dp).clip(RoundedCornerShape(24.dp)))
            Spacer(Modifier.height(10.dp))
            Text(com.faxel.app.update.AppName.get(context), color = Ink, fontSize = 28.sp, fontWeight = FontWeight.Bold)
            Text(com.faxel.app.update.Updater.currentVersion, color = Muted, fontSize = 15.sp)
            Text(stringResource(R.string.by_author), color = Muted, fontSize = 14.sp)
        }
        for (line in listOf(
            listOf(R.string.ab_get to R.string.ab_get_text, R.string.ab_watch to R.string.ab_watch_text),
            listOf(R.string.ab_edit to R.string.ab_edit_text, R.string.ab_own to R.string.ab_own_text),
        )) Row(Modifier.padding(horizontal = 14.dp, vertical = 5.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            for ((title, detail) in line) Column(Modifier.weight(1f).heightIn(min = 96.dp).clip(RoundedCornerShape(16.dp)).background(Surface1).padding(14.dp)) {
                Text(stringResource(title), color = accent, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                Text(stringResource(detail), color = Muted, fontSize = 13.sp)
            }
        }
        SpaceTitle(stringResource(R.string.ab_follow))
        SpaceCard {
            SpaceRow(Icons.Rounded.Code, "GitHub", "github.com/" + FaxelApps.ME_REPO) { FaxelApps.open(context, "https://github.com/" + FaxelApps.ME_REPO) }
            SpaceRow(Icons.Rounded.Language, stringResource(R.string.ab_site), "faxelh.github.io") { FaxelApps.open(context, "https://faxelh.github.io") }
            SpaceRow(Icons.Rounded.Apps, stringResource(R.string.apps_title), "Cinevo, Fremote, Music, Nyx Downloader") { apps = true }
        }
        SpaceCard {
            SpaceRow(Icons.Rounded.Description, stringResource(R.string.ab_legal), stringResource(R.string.ab_legal_text)) { SettingsNav.open(SettingsPage.Legal) }
            com.faxel.app.update.ChangelogRow()
        }
        SpaceCard {
            Column(Modifier.padding(16.dp)) {
                Text("Python ${Engine.python} · yt-dlp ${Engine.ytdlp}", color = Muted, fontSize = 13.sp)
                Text(stringResource(R.string.js_engine) + " : " + stringResource(if (Engine.javascript) R.string.yes else R.string.no), color = Muted, fontSize = 13.sp)
            }
        }
        Text(
            "© 2026 Faxel Kwadio\n" + stringResource(R.string.ab_passion), color = Muted, fontSize = 13.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
            modifier = Modifier.fillMaxWidth().padding(16.dp),
        )
    }
}

/** Conditions d'utilisation et confidentialité, en mots simples. */
@Composable
fun LegalPage() {
    val parts = listOf(
        R.string.lg_keep to R.string.lg_keep_text, R.string.pro_legal_title to R.string.pro_legal_text, R.string.lg_out to R.string.lg_out_text, R.string.lg_login to R.string.lg_login_text,
        R.string.lg_load to R.string.lg_load_text, R.string.lg_mark to R.string.lg_mark_text, R.string.lg_none to R.string.lg_none_text,
    )
    Column {
        for ((title, text) in parts) {
            SpaceTitle(stringResource(title))
            SpaceCard { Text(stringResource(text), color = Ink.copy(alpha = 0.85f), fontSize = 15.sp, lineHeight = 21.sp, modifier = Modifier.padding(16.dp)) }
        }
    }
}
