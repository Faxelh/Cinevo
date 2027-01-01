package com.faxel.app.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import com.faxel.app.data.str
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Build
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.VideoLibrary
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.io.File
import com.faxel.app.R
import com.faxel.app.data.Prefs
import com.faxel.app.data.Entry
import com.faxel.app.engine.Engine
import coil.compose.AsyncImage

@Composable
fun HomeScreen(onNavigate: (Tab) -> Unit, onSearch: () -> Unit, onCompression: () -> Unit, onConvert: (Entry) -> Unit, onOpenAudio: () -> Unit) {
    val context = LocalContext.current
    var editing by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    var phrase by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    var recognize by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    // L'outil qui attend la vidéo choisie, puis celui qui travaille dessus.
    var waiting by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(HomeTool.Convert) }
    var clip by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<File?>(null) }
    var watermark by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf<File?>(null) }
    watermark?.let { file ->
        WatermarkScreen(file) { watermark = null }
        return
    }
    clip?.let { file -> VideoEditDialog(file = file) { clip = null } }
    if (editing) HomeToolsEditor { editing = false }
    if (phrase) PhraseSearchDialog { phrase = false }
    if (recognize) SongRecognitionDialog(onClose = { recognize = false })
    var chooseVideo by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    var cleanup by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    if (cleanup) CleanupDialog(onClose = { cleanup = false })
    var conversionSearch by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf("") }
    // Le regroupement des dossiers était recalculé à chaque frappe dans la
    // recherche (et à chaque recomposition). Garder l'index tant que la
    // bibliothèque ne change pas rend le sélecteur fluide avec de gros médias.
    val videos = androidx.compose.runtime.remember(Engine.entries) { Engine.entries.filter { it.isVideo && it.exists } }
    val folders = androidx.compose.runtime.remember(videos) {
        videos.groupBy { File(it.path).parentFile?.absolutePath.orEmpty() }
            .toSortedMap().map { (path, entries) ->
                val folder = File(path)
                Triple(path, folder.name.ifBlank { "Racine" }, entries)
            }
    }
    // Vidéos lourdes : on propose de les alléger depuis l'accueil.
    val heavyVideos = androidx.compose.runtime.remember(videos) { videos.filter { (it.filesize ?: 0.0) > 150_000_000.0 } }
    val searchIndex = androidx.compose.runtime.remember(videos) {
        videos.associate { it.path to "${it.title} ${it.path}".lowercase() }
    }
    val query = conversionSearch.trim().lowercase()
    val conversionGroups = androidx.compose.runtime.remember(folders, searchIndex, query) {
        if (query.isBlank()) folders else folders.mapNotNull { (path, name, entries) ->
            val folderTerm = name.lowercase().contains(query)
            val matching = entries.filter { folderTerm || searchIndex[it.path]?.contains(query) == true }
            if (matching.isEmpty()) null else Triple(path, name, matching)
        }
    }
    val season = SeasonCenter.current(context)

    fun run(tool: HomeTool) {
        val available = Engine.entries.filter { it.exists && !it.isFolder }
        when (tool) {
            HomeTool.Download -> onNavigate(Tab.Download)
            HomeTool.Library -> onNavigate(Tab.Library)
            HomeTool.Browser -> onNavigate(Tab.Browser)
            HomeTool.Settings -> onNavigate(Tab.Settings)
            HomeTool.Compress -> onCompression()
            HomeTool.Cleanup -> cleanup = true
            HomeTool.Phrase -> phrase = true
            HomeTool.Recognize -> recognize = true
            HomeTool.Convert, HomeTool.Watermark, HomeTool.Clip -> {
                waiting = tool
                conversionSearch = ""
                chooseVideo = true
            }
            HomeTool.Surprise -> videos.randomOrNull()?.let { openEntry(context, it, listOf(it), onOpenAudio) }
            HomeTool.Newest -> available.firstOrNull()?.let { openEntry(context, it, listOf(it), onOpenAudio) }
            else -> tool.page?.let { page ->
                SettingsNav.pages = listOf(page)
                TabReturn.settings = Tab.Home
                onNavigate(Tab.Settings)
            }
        }
    }
    LazyColumn(
        Modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item {
            Column(Modifier.fillMaxWidth().padding(top = 8.dp, bottom = 4.dp)) {
                // La date a sa propre ligne : plus rien ne vient la serrer.
                Text(
                    SimpleDateFormat("EEEE d MMMM", Locale.getDefault()).format(Date()).uppercase(Locale.getDefault()),
                    color = Muted, fontSize = 12.sp, fontWeight = FontWeight.Bold,
                )
                Spacer(Modifier.size(6.dp))
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    val hour = java.util.Calendar.getInstance().get(java.util.Calendar.HOUR_OF_DAY)
                    val greetingRes = when {
                        hour < 5 || hour >= 18 -> R.string.home_greeting_evening
                        hour >= 12 -> R.string.home_greeting_afternoon
                        else -> R.string.home_greeting_morning
                    }
                    val greeting = stringResource(season?.hello ?: greetingRes).trimEnd(',', ' ')
                    val displayName = Prefs.profileName.value.trim()
                    val size = Prefs.homeTitleSize.value
                    Text(
                        if (displayName.isBlank()) greeting else "$greeting, $displayName",
                        color = Ink,
                        fontSize = size.sp,
                        lineHeight = (size * 1.2f).sp,
                        fontWeight = FontWeight.Bold,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f).padding(end = 8.dp),
                    )
                    IconButton(onClick = onSearch, modifier = Modifier.size(44.dp).clip(CircleShape).background(Surface2)) {
                        Icon(Icons.Rounded.Search, stringResource(R.string.search_title), tint = Ink, modifier = Modifier.size(22.dp))
                    }
                    Spacer(Modifier.size(8.dp))
                    Box(Modifier.size(44.dp).clip(CircleShape).background(Surface2).clickable { SettingsNav.pages = listOf(SettingsPage.Space); TabReturn.settings = Tab.Home; onNavigate(Tab.Settings) }, contentAlignment = Alignment.Center) {
                        if (Prefs.profilePhoto.value.isNotBlank()) AsyncImage(Prefs.profilePhoto.value, null, contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize().clip(CircleShape))
                        else Icon(Icons.Rounded.Person, null, tint = Muted, modifier = Modifier.size(26.dp))
                    }
                }
            }
        }
        if (season != null && SeasonCenter.hidden != season.today) item { SeasonBanner(season) }
        // Des tuiles colorées, deux par ligne, choisies par l'utilisateur (un appui long ouvre aussi la liste).
        items(HomeTool.shown.chunked(2)) { pair ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                pair.forEach { tool -> HomeTile(tool.icon, stringResource(tool.title), tool.colors, Modifier.weight(1f), { editing = true }) { run(tool) } }
            }
        }
        item {
            TextButton(onClick = { editing = true }, modifier = Modifier.fillMaxWidth()) {
                Icon(Icons.Rounded.Build, null, tint = Muted, modifier = Modifier.size(16.dp))
                Text(stringResource(R.string.home_edit), color = Muted, fontSize = 13.sp, modifier = Modifier.padding(start = 8.dp))
            }
        }
    }
    if (chooseVideo) {
        AlertDialog(
            onDismissRequest = { chooseVideo = false },
            title = { Text(str(R.string.hm_choose_video)) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = conversionSearch,
                        onValueChange = { conversionSearch = it },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        label = { Text(str(R.string.hm_search_video)) },
                        leadingIcon = { Icon(Icons.Rounded.Search, null) },
                    )
                    if (videos.isEmpty()) {
                        Text(str(R.string.hm_no_video))
                    } else if (conversionGroups.isEmpty()) {
                        Text(str(R.string.hm_no_result), color = Muted)
                    } else {
                        LazyColumn(Modifier.heightIn(max = 360.dp)) {
                            conversionGroups.forEach { (folderPath, folderName, entries) ->
                                val folder = File(folderPath)
                                val parent = folder.parentFile?.name.orEmpty()
                                item(key = "folder:$folderPath") {
                                    Column(Modifier.fillMaxWidth().padding(top = 8.dp, bottom = 2.dp)) {
                                        Text("📁 $folderName", color = accent, fontWeight = FontWeight.Bold)
                                        if (parent.isNotBlank()) Text("$parent › ${folder.name}", color = Muted, fontSize = 11.sp)
                                        Text(str(R.string.hm_videos_count, entries.size), color = Muted, fontSize = 11.sp)
                                    }
                                }
                                items(entries, key = { it.key }) { entry ->
                                    Row(
                                        Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).clickable {
                                            chooseVideo = false
                                            conversionSearch = ""
                                            when (waiting) {
                                                HomeTool.Watermark -> watermark = File(entry.path)
                                                HomeTool.Clip -> clip = File(entry.path)
                                                else -> onConvert(entry)
                                            }
                                        }.padding(vertical = 13.dp, horizontal = 8.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Icon(Icons.Rounded.VideoLibrary, null, tint = accent, modifier = Modifier.padding(end = 10.dp))
                                        Column(Modifier.weight(1f)) {
                                            Text(entry.title, color = Ink, fontWeight = FontWeight.SemiBold, maxLines = 2)
                                            Text(File(entry.path).name, color = Muted, fontSize = 12.sp, maxLines = 1)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { chooseVideo = false }) { Text(str(R.string.hm_close)) } },
        )
    }
}

/** Tuile colorée de l'accueil : une icône, un titre, un dégradé. */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun HomeTile(
    icon: ImageVector,
    title: String,
    colors: List<Color>,
    modifier: Modifier = Modifier,
    onLong: () -> Unit,
    onClick: () -> Unit,
) {
    Column(
        modifier
            .clip(RoundedCornerShape(20.dp))
            .background(Brush.linearGradient(colors))
            .combinedClickable(onLongClick = onLong, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 18.dp),
        verticalArrangement = Arrangement.spacedBy(28.dp),
    ) {
        Icon(icon, null, tint = Color.White, modifier = Modifier.size(26.dp))
        Text(title, color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.Bold,
             maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}
