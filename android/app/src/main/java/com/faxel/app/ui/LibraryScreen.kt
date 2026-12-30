package com.faxel.app.ui

import android.content.Context
import com.faxel.app.data.str
import android.content.Intent
import androidx.activity.compose.BackHandler
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material.icons.rounded.Checklist
import androidx.compose.material.icons.rounded.ManageSearch
import androidx.compose.material.icons.rounded.PhotoLibrary
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import com.faxel.app.data.SeriesStore
import com.faxel.app.data.IntroFinder
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.AutoFixHigh
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FavoriteBorder
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.DropdownMenu
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Shuffle
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import coil.compose.AsyncImage
import com.faxel.app.R
import com.faxel.app.data.Entry
import com.faxel.app.data.Subtitles
import com.faxel.app.engine.Engine
import com.faxel.app.playback.AudioConnection
import com.faxel.app.playback.VideoState
import java.io.File

enum class Section(val label: Int) {
    Videos(R.string.videos), Series(R.string.series), Films(R.string.films), Music(R.string.music), Favorites(R.string.favorites),
    Playlists(R.string.playlists), Photos(R.string.photos)
}

object LibraryModel {
    var section by mutableStateOf(Section.Videos)
    var folder by mutableStateOf<String?>(null)
    /** Série ouverte dans l'onglet Séries. */
    var series by mutableStateOf<String?>(null)
    var playlist by mutableStateOf<String?>(null)
    var gallery by mutableStateOf<String?>(null)
    var watermark by mutableStateOf<String?>(null)
    var clipEdit by mutableStateOf<String?>(null)
    var query by mutableStateOf("")
    var searching by mutableStateOf(false)
    var videoLayout by mutableStateOf("grid2")
    var videoSort by mutableStateOf("recent")
    /** Sélection de plusieurs éléments (clé = chemin du fichier). */
    val selection = SelectionState()

    /** Ouvre une rubrique depuis son début. */
    fun show(wanted: Section) {
        folder = null; playlist = null; series = null; gallery = null
        query = ""; searching = false
        section = wanted
    }
}

/** Fichiers à exporter pour un élément (les photos d'une publication sont dans un dossier). */
private fun filesOf(entry: Entry): List<File> =
    if (entry.isFolder) {
        File(entry.path).listFiles()?.filter { it.isFile && it.extension.lowercase() in setOf("jpg", "jpeg", "png", "webp", "gif", "mp4") }
            ?.sortedBy { it.name } ?: emptyList()
    } else {
        listOf(File(entry.path)).filter { it.isFile }
    }

/** Ouvre un élément : vidéo (avec les épisodes du même dossier), son (avec la liste), photos. */
fun openEntry(context: Context, entry: Entry, list: List<Entry>, onAudio: () -> Unit) {
    when {
        entry.isFolder -> LibraryModel.gallery = entry.path
        entry.isAudio -> {
            val sounds = list.filter { it.isAudio && it.exists }
            AudioConnection.play(sounds.ifEmpty { listOf(entry) }, sounds.indexOfFirst { it.path == entry.path }.coerceAtLeast(0))
            onAudio()
        }
        else -> {
            val file = File(entry.path)
            val videos = Engine.entries.filter { it.exists && it.isVideo }
            val group = SeriesStore.groups(videos).firstOrNull { g -> g.episodes.any { it.entry.path == entry.path } }
            val files = when {
                // Épisode : la file d'attente, ce sont les épisodes de la série, saison par saison.
                group != null -> group.episodes.map { File(it.entry.path) }
                // Film : il est lu seul, sans les autres vidéos du dossier.
                com.faxel.app.data.FilmStore.isFilm(entry) -> listOf(file)
                else -> {
                    // Vidéo simple : les autres vidéos simples du même dossier.
                    val apart = SeriesStore.episodePaths(videos) + com.faxel.app.data.FilmStore.films(videos).map { it.path }
                    (file.parentFile?.listFiles()?.filter {
                        it.isFile && it.extension.lowercase() in com.faxel.app.data.VIDEO_EXT && it.absolutePath !in apart
                    }?.sortedWith { a, b -> Subtitles.episodeOrder(a, b) } ?: emptyList()).ifEmpty { listOf(file) }
                }
            }
            VideoState.play(context, files, files.indexOfFirst { it.absolutePath == file.absolutePath }.coerceAtLeast(0))
        }
    }
}

fun share(context: Context, entry: Entry) {
    runCatching {
        val uri = FileProvider.getUriForFile(context, context.packageName + ".files", File(entry.path))
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = if (entry.isAudio) "audio/*" else "video/*"
            putExtra(Intent.EXTRA_STREAM, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        context.startActivity(Intent.createChooser(intent, entry.title))
    }
}

@Composable
fun LibraryScreen(onOpenAudio: () -> Unit) {
    val model = LibraryModel
    val context = LocalContext.current
    val selection = model.selection
    BackHandler(
        enabled = model.folder != null || model.playlist != null || model.gallery != null ||
            model.series != null || selection.active || TabReturn.library != null,
    ) {
        when {
            selection.active -> selection.finish()
            model.gallery != null -> model.gallery = null
            model.playlist != null -> model.playlist = null
            model.series != null -> model.series = null
            model.folder != null -> model.folder = null
            else -> TabReturn.fromLibrary()
        }
    }
    model.gallery?.let { path ->
        Gallery(path) { model.gallery = null }
        return
    }
    model.clipEdit?.let { path ->
        VideoEditDialog(file = File(path)) { model.clipEdit = null }
    }
    model.watermark?.let { path ->
        WatermarkScreen(File(path)) { model.watermark = null }
        return
    }

    val query = model.query.trim()
    LaunchedEffect(Unit) { if (model.videoLayout == "grid8") model.videoLayout = "grid6" }
    // Filtré seulement quand la bibliothèque ou la recherche change (pas à chaque recomposition).
    val entries = Engine.entries
    val tags = com.faxel.app.data.AudioTags
    LaunchedEffect(entries, model.section, query.isEmpty()) { if (query.isNotEmpty() || model.section == Section.Music) tags.read(entries) }
    val all = remember(entries, query, if (query.isEmpty()) 0 else tags.revision) {
        val find = com.faxel.app.data.Find(query)
        entries.filter { it.exists && (find.isEmpty || find.hits(it.title, it.uploader, it.folder, File(it.path).name, tags.of(it))) }
    }
    val minCell = if (Layout.wide) 200.dp else 160.dp
    val gridCells = when {
        model.section == Section.Films -> GridCells.Fixed(1)
        model.section != Section.Videos -> GridCells.Adaptive(minCell)
        model.videoLayout == "list" || model.videoLayout == "detail" -> GridCells.Fixed(1)
        model.videoLayout == "grid4" -> GridCells.Fixed(4)
        model.videoLayout == "grid6" -> GridCells.Fixed(6)
        else -> GridCells.Fixed(2)
    }

    // Ce que « Tout sélectionner » prend dans la vue actuelle.
    val selectable = when (model.section) {
        Section.Videos -> all.filter { it.isVideo && (model.folder == null || it.folderPath == model.folder) }
        Section.Series -> {
            val groups = SeriesStore.groups(all.filter { it.isVideo })
            groups.firstOrNull { it.name == model.series }?.episodes?.map { it.entry } ?: emptyList()
        }
        Section.Films -> com.faxel.app.data.FilmStore.films(all.filter { it.isVideo })
        Section.Music -> all.filter { it.isAudio }
        Section.Favorites -> all.filter { it.path in Engine.favorites }
        Section.Playlists -> model.playlist?.let { id ->
            val byPath = all.associateBy { it.path }
            Engine.playlists.firstOrNull { it.id == id }?.paths?.mapNotNull { byPath[it] }
        } ?: emptyList()
        Section.Photos -> all.filter { it.isFolder }
    }
    LaunchedEffect(model.section, model.folder, model.playlist) { selection.finish() }

    var game by remember { mutableStateOf<SongGame?>(null) }
    Box(Modifier.fillMaxSize()) {
    val grid = androidx.compose.foundation.lazy.grid.rememberLazyGridState()
    LazyVerticalGrid(
        gridCells,
        Modifier.fillMaxSize().sweepSelection(grid, selection) { selectable.mapTo(HashSet()) { it.path } },
        state = grid,
        contentPadding = PaddingValues(start = 12.dp, end = 12.dp, bottom = if (selection.active) 150.dp else 48.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        full { Header(context, canSelect = selectable.isNotEmpty()) }
        when (model.section) {
            Section.Videos -> videos(all, context)
            Section.Series -> series(all, context)
            Section.Films -> films(all, context)
            Section.Music -> {
                // Jeux sur vos sons (repris de Music) : Duel et Blind test.
                if (all.count { it.isAudio } >= 2) full { SongGamesRow { game = it } }
                list(all.filter { it.isAudio }, context, onOpenAudio, showPlayAll = true)
            }
            Section.Favorites -> list(all.filter { it.path in Engine.favorites }, context, onOpenAudio, showPlayAll = false)
            Section.Playlists -> playlists(all, context, onOpenAudio)
            Section.Photos -> photos(all)
        }
    }
    if (selection.active) {
        LibrarySelectionBar(selectable, model.section == Section.Favorites, Modifier.align(Alignment.BottomCenter))
    }
    GameHost(game, all.filter { it.isAudio }) { game = null }
    }
}

/** Barre de sélection de la bibliothèque : Galerie, Dossier, Partager, Supprimer. */
@Composable
private fun LibrarySelectionBar(selectable: List<Entry>, favoritesOnly: Boolean, modifier: Modifier) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val selection = LibraryModel.selection
    val chosen = selectable.filter { selection.isSelected(it.path) }
    var confirm by remember { mutableStateOf(false) }
    val galleryDone = stringResource(R.string.sel_gallery_done)
    val folderDone = stringResource(R.string.sel_folder_done)
    val working = stringResource(R.string.sel_working)
    val folderPicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { tree ->
        if (tree != null) {
            val files = chosen.flatMap { filesOf(it) }
            Toast.makeText(context, working, Toast.LENGTH_SHORT).show()
            scope.launch {
                val count = Exporter.toFolder(context, tree, files)
                Toast.makeText(context, folderDone.format(count), Toast.LENGTH_LONG).show()
                selection.finish()
            }
        }
    }
    Box(modifier) {
        SelectionBar(
            count = chosen.size,
            total = selectable.size,
            onAll = { selection.setAll(selectable.map { it.path }, it) },
            onDone = { selection.finish() },
            actions = listOf(
                SelectionAction(stringResource(R.string.sel_gallery), Icons.Rounded.PhotoLibrary, enabled = chosen.isNotEmpty()) {
                    val files = chosen.flatMap { filesOf(it) }
                    Toast.makeText(context, working, Toast.LENGTH_SHORT).show()
                    scope.launch {
                        val count = Exporter.toGallery(context, files)
                        Toast.makeText(context, galleryDone.format(count), Toast.LENGTH_LONG).show()
                        selection.finish()
                    }
                },
                SelectionAction(stringResource(R.string.sel_folder), Icons.Rounded.Folder, enabled = chosen.isNotEmpty()) {
                    folderPicker.launch(null)
                },
                SelectionAction(stringResource(R.string.sel_share), Icons.Rounded.Share, enabled = chosen.isNotEmpty()) {
                    Exporter.share(context, chosen.flatMap { filesOf(it) })
                },
                SelectionAction(stringResource(R.string.sel_delete), Icons.Rounded.Delete, enabled = chosen.isNotEmpty(), destructive = true) {
                    confirm = true
                },
            ),
        )
    }
    if (confirm) {
        AlertDialog(
            onDismissRequest = { confirm = false },
            title = { Text(if (favoritesOnly) "Retirer ${chosen.size} favori(s) ?" else stringResource(R.string.sel_delete_title, chosen.size)) },
            text = { Text(if (favoritesOnly) str(R.string.lb_stay) else stringResource(R.string.sel_delete_text)) },
            confirmButton = {
                TextButton(onClick = {
                    if (favoritesOnly) chosen.forEach { Engine.toggleFavorite(it) } else chosen.forEach { Engine.delete(it) }
                    Toast.makeText(context, if (favoritesOnly) str(R.string.lb_fav_removed) else context.getString(R.string.sel_deleted, chosen.size), Toast.LENGTH_SHORT).show()
                    confirm = false
                    selection.finish()
                }) { Text(stringResource(R.string.sel_delete), color = Color(0xFFFF5252)) }
            },
            dismissButton = { TextButton(onClick = { confirm = false }) { Text(stringResource(R.string.cancel)) } },
        )
    }
}

private fun LazyGridScope.full(content: @Composable () -> Unit) {
    item(span = { GridItemSpan(maxLineSpan) }) { content() }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Header(context: Context, canSelect: Boolean) {
    val model = LibraryModel
    var layoutMenu by remember { mutableStateOf(false) }
    var phraseSearch by remember { mutableStateOf(false) }
    if (phraseSearch) PhraseSearchDialog { phraseSearch = false }
    Column {
        val title = when {
            model.series != null -> model.series.orEmpty()
            model.folder != null -> File(model.folder.orEmpty()).name
            model.playlist != null -> Engine.playlists.firstOrNull { it.id == model.playlist }?.name ?: ""
            else -> stringResource(R.string.tab_library)
        }
        Row(Modifier.fillMaxWidth().statusBarsPadding().padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            val inside = model.folder != null || model.playlist != null || model.series != null
            if (inside || TabReturn.library != null) {
                IconButton(onClick = {
                    if (inside) { model.folder = null; model.playlist = null; model.series = null } else TabReturn.fromLibrary()
                }) {
                    Icon(Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.set_back), tint = accent)
                }
            }
            Text(title, color = Ink, fontSize = 26.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f).padding(start = 4.dp))
            IconButton(onClick = { model.searching = !model.searching; if (!model.searching) model.query = "" }) {
                Icon(Icons.Rounded.Search, null, tint = accent)
            }
            if (model.section == Section.Videos) {
                Box {
                    IconButton(onClick = { layoutMenu = true }) { Icon(Icons.Rounded.MoreVert, null, tint = accent) }
                }
            }
            if (canSelect || model.selection.active) {
                IconButton(onClick = { if (model.selection.active) model.selection.finish() else model.selection.start() }) {
                    Icon(if (model.selection.active) Icons.Rounded.Close else Icons.Rounded.Checklist, null, tint = accent)
                }
            }
            // Trouver une réplique dans les sous-titres de toutes les vidéos.
            IconButton(onClick = { phraseSearch = true }) { Icon(Icons.Rounded.ManageSearch, null, tint = accent) }
            IconButton(onClick = { Engine.rescan() }) { Icon(Icons.Rounded.Refresh, null, tint = accent) }
        }
        // Dans Musique, le champ est toujours là : titre, artiste ou album.
        if (model.searching || model.section == Section.Music || model.query.isNotEmpty()) {
            OutlinedTextField(
                value = model.query, onValueChange = { model.query = it }, singleLine = true,
                placeholder = { Text(stringResource(if (model.section == Section.Music) R.string.search_songs else R.string.search_library)) },
                leadingIcon = { Icon(Icons.Rounded.Search, null, tint = Muted) },
                trailingIcon = {
                    if (model.searching || model.query.isNotEmpty()) IconButton(onClick = { model.query = ""; model.searching = false }) { Icon(Icons.Rounded.Close, null) }
                },
                shape = RoundedCornerShape(14.dp),
                colors = OutlinedTextFieldDefaults.colors(unfocusedContainerColor = Surface1, focusedContainerColor = Surface1),
                modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp),
            )
        }
        if (model.folder == null && model.playlist == null) {
            Row(Modifier.horizontalScroll(rememberScrollState()).padding(vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Section.entries.forEach { section ->
                    Chip(stringResource(section.label), model.section == section) { model.section = section }
                }
            }
        }
    }
    if (layoutMenu) {
        ModalBottomSheet(onDismissRequest = { layoutMenu = false }, containerColor = Surface1) {
            Column(Modifier.fillMaxWidth().heightIn(max = 560.dp).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp)) {
                Text(str(R.string.lb_sort_by), color = Ink, fontSize = 19.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(vertical = 8.dp))
                listOf("recent" to str(R.string.lb_recent), "title" to "Titre", "size" to "Taille", "duration" to str(R.string.lb_duration)).forEach { (sort, label) ->
                    Text("${if (model.videoSort == sort) "✓  " else "    "}$label", color = if (model.videoSort == sort) accent else Ink,
                        fontSize = 16.sp, modifier = Modifier.fillMaxWidth().clickable { model.videoSort = sort; layoutMenu = false }.padding(vertical = 15.dp))
                }
                Text(stringResource(R.string.lib_display), color = Ink, fontSize = 19.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 12.dp, bottom = 8.dp))
                listOf("grid2", "grid4", "grid6", "list", "detail").forEach { mode ->
                    val label = when (mode) {
                        "grid4" -> stringResource(R.string.layout_grid4)
                        "grid6" -> stringResource(R.string.layout_grid6)
                        "list" -> stringResource(R.string.layout_list)
                        "detail" -> stringResource(R.string.layout_detail)
                        else -> stringResource(R.string.layout_grid2)
                    }
                    Text("${if (model.videoLayout == mode) "✓  " else "    "}$label", color = if (model.videoLayout == mode) accent else Ink,
                        fontSize = 16.sp, modifier = Modifier.fillMaxWidth().clickable { model.videoLayout = mode; layoutMenu = false }.padding(vertical = 15.dp))
                }
            }
        }
    }
}

// MARK: Vidéos rangées par dossier

/** Onglet Séries : les séries reconnues au nom du fichier, puis leurs saisons et épisodes. */
/** Repère le générique commun à deux épisodes, comme le « Passer l'intro » de Netflix. */
@Composable
private fun IntroRow(name: String, files: List<File>) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var searching by remember(name) { mutableStateOf(false) }
    var intro by remember(name) { mutableStateOf(SeriesStore.intro(name)) }
    Row(
        Modifier.fillMaxWidth().padding(top = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val label = when {
            searching -> stringResourceSafe(R.string.intro_searching)
            intro != null -> intro?.let { stringResourceSafe(R.string.intro_found, fmtClock(it.first), fmtClock(it.second)) }.orEmpty()
            else -> stringResourceSafe(R.string.intro_search)
        }
        TextButton(
            enabled = !searching && files.size >= 2,
            onClick = {
                searching = true
                scope.launch {
                    val found = withContext(Dispatchers.IO) {
                        var result: LongArray? = null
                        for (pair in 0 until minOf(3, files.size - 1)) {
                            result = IntroFinder.common(files[pair], files[pair + 1])
                            if (result != null) break
                        }
                        result
                    }
                    searching = false
                    if (found != null) {
                        SeriesStore.setIntro(name, found[0], found[1])
                        intro = SeriesStore.intro(name)
                        Toast.makeText(context, context.getString(R.string.intro_ok, fmtClock(found[0]), fmtClock(found[1])), Toast.LENGTH_LONG).show()
                    } else {
                        Toast.makeText(context, context.getString(R.string.intro_none), Toast.LENGTH_LONG).show()
                    }
                }
            },
        ) { Text(label, color = accent, fontSize = 13.sp) }
        if (intro != null && !searching) {
            TextButton(onClick = {
                SeriesStore.forgetIntro(name)
                intro = null
            }) { Text(stringResourceSafe(R.string.intro_forget), color = Muted, fontSize = 13.sp) }
        }
    }
}

/** Minutes:secondes à partir de millisecondes. */
private fun fmtClock(ms: Long): String {
    val total = (ms / 1000).toInt()
    return "%d:%02d".format(total / 60, total % 60)
}

private fun LazyGridScope.series(all: List<Entry>, context: Context) {
    val model = LibraryModel
    val videos = all.filter { it.isVideo }
    val groups = SeriesStore.groups(videos)
    if (groups.isEmpty()) {
        full { EmptyState(stringResourceSafe(R.string.no_series), stringResourceSafe(R.string.no_series_hint)) }
        return
    }
    val open = groups.firstOrNull { it.name == model.series }
    if (open == null) {
        items(groups, key = { "s-" + it.name }) { group ->
            Column(
                Modifier.clip(RoundedCornerShape(14.dp)).clickable { model.series = group.name },
            ) {
                Box {
                    val first = group.episodes.first().entry
                    Thumb(group.poster, first.path, modifier = Modifier.fillMaxWidth().aspectRatio(16f / 10f))
                    Row(
                        Modifier.align(Alignment.BottomEnd).padding(6.dp).clip(RoundedCornerShape(8.dp))
                            .background(Color.Black.copy(alpha = 0.6f)).padding(horizontal = 8.dp, vertical = 3.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            stringResourceSafe(R.string.episodes_count, group.episodes.size),
                            color = Ink, fontSize = 12.sp,
                        )
                    }
                }
                Spacer(Modifier.height(6.dp))
                Text(group.name, color = Ink, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
        return
    }
    // Une série ouverte : la vignette suit l'épisode choisi, et les saisons sont des pastilles.
    val seasons = open.seasons
    // Série vidée pendant qu'elle est ouverte (épisodes supprimés) : rien à afficher.
    if (seasons.isEmpty() || open.episodes.isEmpty()) return
    full {
        var season by remember(open.name) { mutableStateOf(seasons.first()) }
        var preview by remember(open.name) { mutableStateOf(open.episodes.first().entry) }
        Column(Modifier.fillMaxWidth()) {
            Thumb(preview.thumbnail, preview.path, modifier = Modifier.fillMaxWidth().aspectRatio(16f / 9f))
            Spacer(Modifier.height(8.dp))
            Text(preview.title, color = Ink, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            IntroRow(open.name, open.episodes.map { File(it.entry.path) })
            if (seasons.size > 1) {
                Spacer(Modifier.height(8.dp))
                LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(seasons) { value ->
                        val on = value == season
                        Text(
                            stringResourceSafe(R.string.season_number, value),
                            color = if (on) Ink else Muted,
                            fontSize = 13.sp,
                            modifier = Modifier.clip(RoundedCornerShape(50))
                                .background(if (on) accent else Ink.copy(alpha = 0.10f))
                                .clickable {
                                    season = value
                                    open.episodes(value).firstOrNull()?.let { preview = it.entry }
                                }
                                .padding(horizontal = 14.dp, vertical = 6.dp),
                        )
                    }
                }
            }
            // Suivi : ce qu'il reste à voir dans la saison affichée.
            val left = open.episodes(season).filter { it.entry.path !in SeriesStore.watched }
            val leftSeconds = left.sumOf { it.entry.duration ?: 0.0 }
            Spacer(Modifier.height(8.dp))
            Text(
                if (left.isEmpty()) str(R.string.sr_done)
                else str(R.string.sr_left, left.size, seriesHours(leftSeconds)),
                color = accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
            )
            Spacer(Modifier.height(10.dp))
            open.episodes(season).forEach { episode ->
                val seen = episode.entry.path in SeriesStore.watched
                val fresh = !seen && isRecent(episode.entry.date)
                Row(
                    // Un seul toucher montre l'épisode ; le bouton Lire le lance.
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                        .clickable { preview = episode.entry }
                        .padding(vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        if (seen) "✓" else "${episode.number}",
                        color = if (seen) Muted else accent,
                        fontWeight = FontWeight.Bold,
                        modifier = Modifier.width(34.dp)
                            .clickable { SeriesStore.markWatched(episode.entry.path, !seen) },
                    )
                    Text(
                        episode.entry.title,
                        color = if (seen) Muted else Ink,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    if (fresh) {
                        Text(
                            str(R.string.sr_new), color = Ink, fontSize = 10.sp, fontWeight = FontWeight.Bold,
                            modifier = Modifier.padding(end = 6.dp).clip(RoundedCornerShape(50))
                                .background(Color(0xFFE53935)).padding(horizontal = 6.dp, vertical = 2.dp),
                        )
                    }
                    Text(
                        stringResourceSafe(R.string.v_play),
                        color = accent,
                        fontSize = 13.sp,
                        modifier = Modifier.clip(RoundedCornerShape(50))
                            .background(Ink.copy(alpha = 0.10f))
                            .clickable {
                                SeriesStore.markWatched(episode.entry.path)
                                openEntry(context, episode.entry, open.episodes(season).map { it.entry }) {}
                            }
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                    )
                }
            }
        }
    }
}

/**
 * Vidéos simples (sans épisodes de séries ni films), gardées tant que la bibliothèque et la liste
 * des films ne changent pas : la grille n'est plus recalculée à chaque défilement ou toucher.
 */
/**
 * Résultat gardé tant que ses entrées ne changent pas. Les listes sont comparées par identité :
 * la bibliothèque en crée une nouvelle à chaque changement.
 */
private class Kept<T : Any> {
    private var key: List<Any?>? = null
    private var value: T? = null

    fun get(vararg inputs: Any?, make: () -> T): T {
        val previous = key
        val same = previous != null && previous.size == inputs.size &&
            inputs.indices.all { i -> if (inputs[i] is List<*>) previous[i] === inputs[i] else previous[i] == inputs[i] }
        value?.let { if (same) return it }
        return make().also { value = it; key = inputs.toList() }
    }
}

private val sortedVideosKept = Kept<List<Entry>>()
private val filmsKept = Kept<List<Entry>>()

/**
 * Tri de la grille. La date ou la taille de chaque fichier est lue une seule fois : avant, elle était relue sur
 * le disque à chaque comparaison et à chaque redessin (lenteurs), et un fichier modifié pendant le tri faisait
 * planter l'app (« Comparison method violates its general contract »).
 */
private fun sortVideos(videos: List<Entry>, sort: String): List<Entry> = when (sort) {
    "title" -> videos.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.title })
    "size" -> videos.map { it to (it.filesize ?: File(it.path).length().toDouble()) }.sortedByDescending { it.second }.map { it.first }
    "duration" -> videos.sortedByDescending { it.duration ?: 0.0 }
    else -> videos.map { it to File(it.path).lastModified() }.sortedByDescending { it.second }.map { it.first }
}

private var plainKey: Triple<List<Entry>, Set<String>, Set<String>>? = null
private var plainValue: List<Entry> = emptyList()

private fun plainVideos(all: List<Entry>): List<Entry> {
    val key = Triple(all, com.faxel.app.data.FilmStore.added, com.faxel.app.data.FilmStore.removed)
    val previous = plainKey
    if (previous != null && previous.first === all && previous.second == key.second && previous.third == key.third) return plainValue
    val episodes = SeriesStore.episodePaths(all.filter { it.isVideo })
    plainValue = all.filter { it.isVideo && it.path !in episodes && !com.faxel.app.data.FilmStore.isFilm(it) }
    plainKey = key
    return plainValue
}

private fun LazyGridScope.videos(all: List<Entry>, context: Context) {
    // Les épisodes de séries ont leur propre onglet : on ne les répète pas ici.
    // Les films ont aussi leur onglet.
    val videos = plainVideos(all)
    val model = LibraryModel
    if (videos.isEmpty()) {
        full { EmptyState(stringResourceSafe(R.string.no_videos), stringResourceSafe(R.string.no_videos_hint)) }
        return
    }
    val folders = videos.groupBy { it.folderPath }
    val open = model.folder
    if (open == null && folders.size > 1 && model.query.isBlank()) {
        items(folders.entries.sortedByDescending { e -> e.value.maxOf { it.added } }.toList(), key = { "f-" + it.key }) { (path, list) ->
            Column(Modifier.clip(RoundedCornerShape(14.dp)).clickable { model.folder = path }) {
                Box {
                    val first = list.first()
                    Thumb(first.thumbnail, first.path, modifier = Modifier.fillMaxWidth().aspectRatio(16f / 10f))
                    Row(
                        Modifier.align(Alignment.BottomEnd).padding(6.dp).clip(RoundedCornerShape(8.dp)).background(Color.Black.copy(alpha = 0.6f))
                            .padding(horizontal = 8.dp, vertical = 3.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Rounded.Folder, null, tint = Ink, modifier = Modifier.size(14.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("${list.size}", color = Ink, fontSize = 12.sp)
                    }
                }
                Spacer(Modifier.height(6.dp))
                Text(File(path).name, color = Ink, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        return
    }
    val sort = model.videoSort
    val shown = sortedVideosKept.get(videos, open, sort) {
        sortVideos(if (open != null) videos.filter { it.folderPath == open } else videos, sort)
    }
    items(shown, key = { "v-" + it.path }) { entry -> VideoCard(entry, shown, context) }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun VideoCard(entry: Entry, list: List<Entry>, context: Context) {
    var menu by remember { mutableStateOf(false) }
    val selection = LibraryModel.selection
    val listMode = LibraryModel.videoLayout == "list" || LibraryModel.videoLayout == "detail"
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).combinedClickable(
            onClick = { if (selection.active) selection.toggle(entry.path) else openEntry(context, entry, list) {} },
            onLongClick = { if (selection.active) selection.toggle(entry.path) else selection.start(entry.path) },
        ),
    ) {
        if (listMode) {
            Row(Modifier.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.width(108.dp)) {
                    Thumb(entry.thumbnail, entry.path, modifier = Modifier.fillMaxWidth().aspectRatio(16f / 9f).clip(RoundedCornerShape(10.dp)))
                    if (selection.active) SelectionCheck(selection.isSelected(entry.path), Modifier.align(Alignment.TopStart).padding(5.dp))
                }
                Column(Modifier.weight(1f).padding(start = 10.dp)) {
                    Text(entry.title, color = Ink, fontSize = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(listOf(entry.platformName, formatSize(entry.filesize)).filter { it.isNotBlank() }.joinToString(" · "), color = Muted, fontSize = 12.sp, maxLines = 1)
                    if (LibraryModel.videoLayout == "detail") Text(entry.path, color = Muted, fontSize = 11.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                Box {
                    IconButton(onClick = { menu = true }, modifier = Modifier.size(36.dp)) { Icon(Icons.Rounded.MoreVert, null, tint = Muted) }
                    EntryMenu(entry, menu) { menu = false }
                }
            }
        } else {
        Box {
            Thumb(entry.thumbnail, entry.path, modifier = Modifier.fillMaxWidth().aspectRatio(16f / 9f))
            if (selection.active) {
                SelectionCheck(selection.isSelected(entry.path), Modifier.align(Alignment.TopStart).padding(6.dp))
            }
            entry.duration?.takeIf { it > 0 }?.let {
                Text(
                    formatTime(it), color = Ink, fontSize = 11.sp,
                    modifier = Modifier.align(Alignment.BottomEnd).padding(6.dp).clip(RoundedCornerShape(6.dp))
                        .background(Color.Black.copy(alpha = 0.65f)).padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
            if (entry.path in Engine.favorites) {
                Icon(Icons.Rounded.Favorite, null, tint = accent, modifier = Modifier.align(Alignment.TopEnd).padding(6.dp).size(18.dp))
            }
        }
        Row(verticalAlignment = Alignment.Top) {
            Column(Modifier.weight(1f).padding(top = 6.dp)) {
                Text(entry.title, color = Ink, fontSize = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                val sub = listOf(entry.platformName, formatSize(entry.filesize)).filter { it.isNotBlank() }.joinToString(" · ")
                if (sub.isNotBlank()) Text(sub, color = Muted, fontSize = 12.sp, maxLines = 1)
            }
            Box {
                IconButton(onClick = { menu = true }, modifier = Modifier.size(32.dp)) { Icon(Icons.Rounded.MoreVert, null, tint = Muted) }
                EntryMenu(entry, menu) { menu = false }
            }
        }
        }
    }
}

// MARK: Listes (musique, favoris, playlist)

private fun LazyGridScope.list(entries: List<Entry>, context: Context, onAudio: () -> Unit, showPlayAll: Boolean, playlistId: String? = null) {
    if (entries.isEmpty()) {
        full { EmptyState(stringResourceSafe(if (LibraryModel.query.isBlank()) R.string.nothing_here else R.string.no_results), "", Icons.Rounded.MusicNote) }
        return
    }
    val sounds = entries.filter { it.isAudio }
    if (showPlayAll && sounds.isNotEmpty()) {
        full {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Button(
                    onClick = { AudioConnection.play(sounds); onAudio() }, modifier = Modifier.weight(1f), shape = RoundedCornerShape(14.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = Surface2, contentColor = accent),
                ) { Icon(Icons.Rounded.PlayArrow, null); Spacer(Modifier.width(4.dp)); Text(stringResourceSafe(R.string.play_all)) }
                Button(
                    onClick = { AudioConnection.play(sounds, shuffled = true); onAudio() }, modifier = Modifier.weight(1f), shape = RoundedCornerShape(14.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = Surface2, contentColor = accent),
                ) { Icon(Icons.Rounded.Shuffle, null); Spacer(Modifier.width(4.dp)); Text(stringResourceSafe(R.string.shuffle)) }
            }
        }
    }
    items(entries, key = { "l-" + it.path }, span = { GridItemSpan(maxLineSpan) }) { entry ->
        EntryRow(entry, entries, context, onAudio, playlistId)
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun EntryRow(entry: Entry, list: List<Entry>, context: Context, onAudio: () -> Unit, playlistId: String?) {
    var menu by remember { mutableStateOf(false) }
    val playing = AudioConnection.currentPath == entry.path
    val selection = LibraryModel.selection
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).combinedClickable(
            onClick = { if (selection.active) selection.toggle(entry.path) else openEntry(context, entry, list, onAudio) },
            onLongClick = { if (selection.active) selection.toggle(entry.path) else selection.start(entry.path) },
        ).padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (selection.active) {
            SelectionCheck(selection.isSelected(entry.path))
            Spacer(Modifier.width(10.dp))
        }
        Thumb(entry.thumbnail, entry.path, modifier = Modifier.width(if (entry.isAudio) 52.dp else 92.dp).aspectRatio(if (entry.isAudio) 1f else 16f / 9f), audio = entry.isAudio)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(entry.title, color = if (playing) accent else Ink, fontWeight = if (playing) FontWeight.Bold else FontWeight.Medium,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            val sub = listOf(entry.uploader, entry.duration?.takeIf { it > 0 }?.let { formatTime(it) } ?: "", formatSize(entry.filesize))
                .filter { it.isNotBlank() }.joinToString(" · ")
            Text(sub, color = Muted, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (entry.path in Engine.favorites) Icon(Icons.Rounded.Favorite, null, tint = accent, modifier = Modifier.size(16.dp))
        Box {
            IconButton(onClick = { menu = true }) { Icon(Icons.Rounded.MoreVert, null, tint = Muted) }
            EntryMenu(entry, menu, playlistId) { menu = false }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun EntryMenu(entry: Entry, open: Boolean, playlistId: String? = null, onClose: () -> Unit) {
    val context = LocalContext.current
    var picking by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var convertRequested by remember { mutableStateOf(false) }
    var converting by remember { mutableStateOf(false) }
    var editRequested by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf(false) }
    var ringtoneRequested by remember { mutableStateOf(false) }
    var ringtone by remember { mutableStateOf(false) }
    LaunchedEffect(ringtoneRequested, open) {
        if (ringtoneRequested && !open) {
            delay(250)
            ringtone = true
            ringtoneRequested = false
        }
    }
    LaunchedEffect(convertRequested, open) {
        if (convertRequested && !open) {
            delay(250)
            converting = true
            convertRequested = false
        }
    }
    LaunchedEffect(editRequested, open) {
        if (editRequested && !open) {
            delay(250)
            editing = true
            editRequested = false
        }
    }
    if (open) {
        ModalBottomSheet(onDismissRequest = onClose, containerColor = Surface1) {
            Column(Modifier.fillMaxWidth().heightIn(max = 560.dp).verticalScroll(rememberScrollState()).padding(horizontal = 20.dp)) {
                Text(entry.title, color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold, maxLines = 2,
                    overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(bottom = 8.dp))
                if (entry.isAudio) MenuAction(stringResource(R.string.play_next)) { AudioConnection.playNext(entry); onClose() }
                if (entry.isAudio) MenuAction(str(R.string.lb_edit_audio)) { editRequested = true; onClose() }
                MenuAction(stringResource(R.string.rt_title)) { ringtoneRequested = true; onClose() }
                val fav = entry.path in Engine.favorites
                MenuAction(stringResource(if (fav) R.string.remove_favorite else R.string.add_favorite)) { Engine.toggleFavorite(entry); onClose() }
                MenuAction(stringResource(R.string.add_to_playlist)) { picking = true; onClose() }
                if (playlistId != null) MenuAction(stringResource(R.string.remove_from_playlist)) { Engine.removeFromPlaylist(playlistId, entry.path); onClose() }
                if (!entry.isFolder) MenuAction(stringResource(R.string.ms_my_review)) { com.faxel.app.data.MySpace.reviewing = entry; onClose() }
                MenuAction(stringResource(R.string.share)) { share(context, entry); onClose() }
                if (!entry.isFolder && com.faxel.app.data.Prefs.nearSend.value) MenuAction(stringResource(R.string.near_to_phone)) { NearSend.offer(listOf(entry)); onClose() }
                if (entry.isVideo) MenuAction(str(R.string.lb_to_audio)) { convertRequested = true; onClose() }
                if (entry.isVideo) {
                    val isFilm = com.faxel.app.data.FilmStore.isFilm(entry)
                    MenuAction(stringResource(if (isFilm) R.string.films_remove else R.string.films_add)) {
                        com.faxel.app.data.FilmStore.setFilm(entry, !isFilm); onClose()
                    }
                }
                if (entry.isVideo) MenuAction(str(R.string.ve_title) + "…") { LibraryModel.clipEdit = entry.path; onClose() }
                if (entry.isVideo) MenuAction(stringResource(R.string.wm_title) + "…") { LibraryModel.watermark = entry.path; onClose() }
                MenuAction(stringResource(R.string.delete), Color(0xFFFF6B6B)) { deleting = true; onClose() }
                Spacer(Modifier.height(18.dp))
            }
        }
    }
    if (converting) VideoAudioConversion(entry) { converting = false }
    if (editing) AudioEdit(entry) { editing = false }
    if (ringtone) {
        // Durée réelle du fichier si la bibliothèque ne la connaît pas.
        val durationMs = remember(entry.path) {
            entry.duration?.takeIf { it > 0 }?.let { (it * 1000).toLong() } ?: runCatching {
                val r = android.media.MediaMetadataRetriever()
                try {
                    r.setDataSource(entry.path)
                    r.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 30_000L
                } finally { runCatching { r.release() } }
            }.getOrDefault(30_000L)
        }
        RingtoneDialog(android.net.Uri.fromFile(java.io.File(entry.path)), entry.title, durationMs) { ringtone = false }
    }
    if (picking) PlaylistPicker(entry) { picking = false }
    if (deleting) {
        AlertDialog(
            onDismissRequest = { deleting = false },
            title = { Text(stringResource(R.string.delete_title)) },
            text = { Text(entry.title) },
            confirmButton = { TextButton(onClick = { Engine.delete(entry); deleting = false }) { Text(stringResource(R.string.delete), color = Color(0xFFFF6B6B)) } },
            dismissButton = { TextButton(onClick = { deleting = false }) { Text(stringResource(R.string.cancel)) } },
        )
    }
}

@Composable
private fun MenuAction(label: String, color: Color = Ink, action: () -> Unit) {
    Text(label, color = color, fontSize = 16.sp, modifier = Modifier.fillMaxWidth().clickable(onClick = action).padding(vertical = 16.dp))
}

@Composable
private fun PlaylistPicker(entry: Entry, onDismiss: () -> Unit) {
    var creating by remember { mutableStateOf(false) }
    if (creating) {
        NameDialog(stringResource(R.string.new_playlist), "", onDismiss) { name ->
            Engine.createPlaylist(name) { id -> if (id.isNotBlank()) Engine.addToPlaylist(id, entry) }
            onDismiss()
        }
        return
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.add_to_playlist)) },
        text = {
            Column {
                Text("+ " + stringResource(R.string.new_playlist), color = accent, fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.fillMaxWidth().clickable { creating = true }.padding(vertical = 10.dp))
                Engine.playlists.forEach { list ->
                    Text(list.name, modifier = Modifier.fillMaxWidth().clickable { Engine.addToPlaylist(list.id, entry); onDismiss() }.padding(vertical = 10.dp))
                }
            }
        },
        confirmButton = {},
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } },
    )
}

// MARK: Playlists

private fun LazyGridScope.playlists(all: List<Entry>, context: Context, onAudio: () -> Unit) {
    val model = LibraryModel
    val open = model.playlist
    if (open != null) {
        val chosen = Engine.playlists.firstOrNull { it.id == open }
        if (chosen == null) {
            full { EmptyState(stringResourceSafe(R.string.nothing_here)) }
            return
        }
        full { PlaylistActions(chosen.id, chosen.name) }
        val byPath = all.associateBy { it.path }
        list(chosen.paths.mapNotNull { byPath[it] }, context, onAudio, showPlayAll = true, playlistId = chosen.id)
        return
    }
    full { NewPlaylistRow() }
    if (Engine.playlists.isEmpty()) {
        full { EmptyState(stringResourceSafe(R.string.no_playlists), "", Icons.Rounded.MusicNote) }
        return
    }
    items(Engine.playlists, key = { "p-" + it.id }) { list ->
        val first = list.paths.firstOrNull()?.let { path -> all.firstOrNull { it.path == path } }
        Column(Modifier.clip(RoundedCornerShape(14.dp)).clickable { model.playlist = list.id }) {
            Thumb(first?.thumbnail, first?.path, modifier = Modifier.fillMaxWidth().aspectRatio(1f), audio = first?.isAudio ?: true)
            Spacer(Modifier.height(6.dp))
            Text(list.name, color = Ink, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(stringResourceSafe(R.string.n_items, list.paths.size), color = Muted, fontSize = 12.sp)
        }
    }
}

@Composable
private fun NewPlaylistRow() {
    var creating by remember { mutableStateOf(false) }
    Text("+ " + stringResource(R.string.new_playlist), color = accent, fontWeight = FontWeight.SemiBold,
        modifier = Modifier.clickable { creating = true }.padding(vertical = 8.dp))
    if (creating) NameDialog(stringResource(R.string.new_playlist), "", { creating = false }) { Engine.createPlaylist(it); creating = false }
}

@Composable
private fun PlaylistActions(id: String, name: String) {
    var renaming by remember { mutableStateOf(false) }
    Row {
        TextButton(onClick = { renaming = true }) { Icon(Icons.Rounded.Edit, null); Spacer(Modifier.width(4.dp)); Text(stringResource(R.string.rename)) }
        TextButton(onClick = { Engine.deletePlaylist(id); LibraryModel.playlist = null }) {
            Icon(Icons.Rounded.Delete, null); Spacer(Modifier.width(4.dp)); Text(stringResource(R.string.delete))
        }
    }
    if (renaming) NameDialog(stringResource(R.string.rename), name, { renaming = false }) { Engine.renamePlaylist(id, it); renaming = false }
}

// MARK: Photos (publications TikTok, Instagram…)

private fun LazyGridScope.photos(all: List<Entry>) {
    val folders = all.filter { it.isFolder }
    if (folders.isEmpty()) {
        full { EmptyState(stringResourceSafe(R.string.no_photos)) }
        return
    }
    items(folders, key = { "ph-" + it.path }) { entry ->
        // Lu une fois par dossier, pas à chaque recomposition de la grille.
        val first = remember(entry.path) {
            File(entry.path).listFiles()?.filter { it.extension.lowercase() in setOf("jpg", "jpeg", "png", "webp") }?.minByOrNull { it.name }
        }
        val selection = LibraryModel.selection
        Column(Modifier.clip(RoundedCornerShape(14.dp)).clickable {
            if (selection.active) selection.toggle(entry.path) else LibraryModel.gallery = entry.path
        }) {
            Box {
                if (first != null) {
                    AsyncImage(first, null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxWidth().aspectRatio(1f).clip(RoundedCornerShape(12.dp)))
                } else {
                    Thumb(entry.thumbnail, null, modifier = Modifier.fillMaxWidth().aspectRatio(1f), folder = true)
                }
                if (selection.active) {
                    SelectionCheck(selection.isSelected(entry.path), Modifier.align(Alignment.TopStart).padding(6.dp))
                }
            }
            Spacer(Modifier.height(6.dp))
            Text(entry.title, color = Ink, fontSize = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun Gallery(path: String, onClose: () -> Unit) {
    val images = remember(path) {
        File(path).listFiles()?.filter { it.extension.lowercase() in setOf("jpg", "jpeg", "png", "webp", "gif") }?.sortedBy { it.name } ?: emptyList()
    }
    var zoom by remember { mutableStateOf<File?>(null) }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.statusBarsPadding().padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onClose) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, null, tint = accent) }
            Text(File(path).name, color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        LazyVerticalGrid(GridCells.Adaptive(120.dp), contentPadding = PaddingValues(8.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            itemsIndexed(images, key = { _, f -> f.absolutePath }) { _, file ->
                AsyncImage(file, null, contentScale = ContentScale.Crop,
                    modifier = Modifier.aspectRatio(1f).clip(RoundedCornerShape(8.dp)).clickable { zoom = file })
            }
        }
    }
    zoom?.let { file ->
        Box(Modifier.fillMaxSize().background(Color.Black).clickable { zoom = null }, contentAlignment = Alignment.Center) {
            AsyncImage(file, null, contentScale = ContentScale.Fit, modifier = Modifier.fillMaxSize())
        }
    }
}

/** stringResource utilisable depuis les constructeurs de grilles (appelé dans un item composable). */
@Composable
fun stringResourceSafe(id: Int, vararg args: Any): String = stringResource(id, *args)


/** « 2 h 05 » ou « 45 min ». */
private fun seriesHours(seconds: Double): String {
    val minutes = (seconds / 60).toInt()
    return if (minutes >= 60) "${minutes / 60} h %02d".format(minutes % 60) else "${maxOf(1, minutes)} min"
}

/** Vrai si la date (« 2026-12-12 … ») date de moins de trois jours. */
private fun isRecent(date: String): Boolean = runCatching {
    val day = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).parse(date.take(10)) ?: return false
    System.currentTimeMillis() - day.time < 3L * 86_400_000L
}.getOrDefault(false)

/** Onglet Films : Reprendre, À voir, Vus ; une grande ligne par film. */
private fun LazyGridScope.films(all: List<Entry>, context: Context) {
    // Date de chaque fichier lue une seule fois (avant : à chaque comparaison du tri).
    val films = filmsKept.get(all, com.faxel.app.data.FilmStore.added, com.faxel.app.data.FilmStore.removed) {
        com.faxel.app.data.FilmStore.films(all.filter { it.isVideo })
            .map { it to File(it.path).lastModified() }.sortedByDescending { it.second }.map { it.first }
    }
    if (films.isEmpty()) {
        full { EmptyState(stringResourceSafe(R.string.no_films), stringResourceSafe(R.string.no_films_hint)) }
        return
    }
    fun fraction(entry: Entry): Float {
        val total = (entry.duration ?: 0.0) * 1000
        if (total <= 0) return 0f
        return (VideoState.savedPosition(entry.path) / total).toFloat().coerceIn(0f, 1f)
    }
    val seen = films.filter { it.path in SeriesStore.watched }
    val watching = films.filter { it.path !in SeriesStore.watched && fraction(it) > 0.02f }
    val toWatch = films.filter { it.path !in SeriesStore.watched && fraction(it) <= 0.02f }
    listOf(R.string.films_resume to watching, R.string.films_to_watch to toWatch, R.string.films_seen to seen).forEach { (label, list) ->
        if (list.isEmpty()) return@forEach
        full {
            Text("${stringResourceSafe(label)} · ${list.size}", color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold,
                modifier = Modifier.padding(top = 10.dp, bottom = 2.dp))
        }
        items(list, key = { "film-" + it.path }) { entry -> FilmRow(entry, fraction(entry), context) }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun FilmRow(entry: Entry, fraction: Float, context: Context) {
    var menu by remember { mutableStateOf(false) }
    val watched = entry.path in SeriesStore.watched
    Box {
        Row(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Surface1)
                .combinedClickable(onClick = { openEntry(context, entry, listOf(entry)) {} }, onLongClick = { menu = true })
                .padding(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.width(150.dp).aspectRatio(16f / 9f).clip(RoundedCornerShape(10.dp))) {
                Thumb(entry.thumbnail, entry.path, modifier = Modifier.fillMaxSize())
                if (fraction > 0.02f) {
                    Box(Modifier.align(Alignment.BottomStart).fillMaxWidth().height(3.dp).background(Color.White.copy(alpha = 0.3f)))
                    Box(Modifier.align(Alignment.BottomStart).fillMaxWidth(fraction).height(3.dp).background(accent))
                }
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(entry.title, color = Ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
                Spacer(Modifier.height(4.dp))
                val total = entry.duration ?: 0.0
                val text = when {
                    watched -> stringResourceSafe(R.string.films_seen_one)
                    fraction > 0.02f -> stringResourceSafe(R.string.films_left).format(fmtMinutes(total * (1 - fraction)))
                    total > 0 -> fmtMinutes(total)
                    else -> ""
                }
                if (text.isNotEmpty()) Text(text, color = if (fraction > 0.02f && !watched) accent else Ink.copy(alpha = 0.6f), fontSize = 12.sp)
            }
            Icon(Icons.Rounded.PlayCircle, null, tint = accent, modifier = Modifier.size(34.dp))
        }
        DropdownMenu(menu, onDismissRequest = { menu = false }) {
            DropdownMenuItem(
                text = { Text(stringResourceSafe(if (watched) R.string.films_mark_unseen else R.string.films_mark_seen)) },
                onClick = { SeriesStore.markWatched(entry.path, !watched); menu = false },
            )
            DropdownMenuItem(
                text = { Text(stringResourceSafe(R.string.films_remove)) },
                onClick = { com.faxel.app.data.FilmStore.setFilm(entry, false); menu = false },
            )
        }
    }
}

private fun fmtMinutes(seconds: Double): String {
    val minutes = (seconds / 60).toInt()
    return if (minutes >= 60) "${minutes / 60} h ${"%02d".format(minutes % 60)}" else "$minutes min"
}
