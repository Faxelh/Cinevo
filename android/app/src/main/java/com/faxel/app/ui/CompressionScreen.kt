package com.faxel.app.ui

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.activity.compose.BackHandler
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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowBack
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.VideoLibrary
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.data.CompressionChoice
import com.faxel.app.data.CompressionPlan
import com.faxel.app.data.CompressionWork
import com.faxel.app.data.Entry
import com.faxel.app.data.Prefs
import com.faxel.app.data.VideoFacts
import com.faxel.app.data.str
import com.faxel.app.engine.Engine
import com.faxel.app.engine.Storage
import java.io.File
import java.util.UUID
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private enum class CompressStep { PICK, OPTIONS, RUN, DONE }

private class CompressResult(val entry: Entry, val before: Double, val output: File?, val note: String?)

private val limitSizes = listOf(8, 16, 25, 50, 100)
private val levelNames = mapOf(
    CompressionPlan.Level.LIGHT to (R.string.cp_level_light to R.string.cp_level_light_text),
    CompressionPlan.Level.BALANCED to (R.string.cp_level_balanced to R.string.cp_level_balanced_text),
    CompressionPlan.Level.HIGH to (R.string.cp_level_high to R.string.cp_level_high_text),
    CompressionPlan.Level.SAME to (R.string.cp_level_same to R.string.cp_level_same_text),
)

/** Compresse une ou plusieurs vidéos : choisir, régler, regarder avancer, garder. */
@Composable
fun CompressionScreen(onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var step by remember { mutableStateOf(CompressStep.PICK) }
    var photos by remember { mutableStateOf(true) }
    var picked by remember { mutableStateOf<List<Entry>>(emptyList()) }
    var chosen by remember { mutableStateOf<List<Entry>>(emptyList()) }
    var preparing by remember { mutableStateOf(false) }
    var facts by remember { mutableStateOf<Map<String, VideoFacts>>(emptyMap()) }
    var choice by remember { mutableStateOf<CompressionChoice>(CompressionChoice.Quality(CompressionPlan.Level.BALANCED)) }
    var limit by remember { mutableStateOf(Prefs.prefs.getInt("compressionLimit", 16)) }
    var hevc by remember { mutableStateOf(Prefs.prefs.getBoolean("compressionHEVC", true)) }
    var job by remember { mutableStateOf<Job?>(null) }
    var current by remember { mutableStateOf(0) }
    var progress by remember { mutableFloatStateOf(0f) }
    var results by remember { mutableStateOf<List<CompressResult>>(emptyList()) }
    var saved by remember { mutableStateOf<Boolean?>(null) }
    var measured by remember { mutableStateOf(false) }

    // Copies laissées par une fois précédente : la place est rendue.
    LaunchedEffect(Unit) { withContext(Dispatchers.IO) { File(context.cacheDir, "FaxelCompression").deleteRecursively() } }

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(20)) { uris ->
        if (uris.isNotEmpty()) scope.launch {
            preparing = true
            val found = withContext(Dispatchers.IO) { uris.mapNotNull { copyPickedVideo(context, it) } }
            preparing = false
            picked = picked + found
            chosen = chosen + found
        }
    }

    fun back() {
        when (step) {
            CompressStep.PICK -> onClose()
            CompressStep.OPTIONS -> step = CompressStep.PICK
            CompressStep.RUN -> { job?.cancel(); job = null; step = CompressStep.OPTIONS }
            CompressStep.DONE -> onClose()
        }
    }
    BackHandler { back() }
    KeepScreenOn(step == CompressStep.RUN)

    fun estimate(value: CompressionChoice): Triple<Double, Boolean, Boolean> {
        var size = 0.0
        var useful = false
        var possible = false
        for (entry in chosen) {
            val source = facts[entry.path]?.source ?: continue
            val plan = value.plan(source, hevc)
            size += if (plan.useful) plan.bytes else source.bytes
            useful = useful || plan.useful
            possible = possible || plan.possible
        }
        return Triple(size, useful, possible)
    }

    LaunchedEffect(step, chosen) {
        if (step != CompressStep.OPTIONS) return@LaunchedEffect
        measured = false
        val missing = chosen.filter { it.path !in facts }
        if (missing.isNotEmpty()) facts = facts + withContext(Dispatchers.IO) { missing.mapNotNull { e -> VideoFacts.of(File(e.path))?.let { e.path to it } } }
        // On propose d'emblée le premier choix qui fait vraiment gagner de la place.
        if (!estimate(choice).second) listOf(CompressionPlan.Level.SAME, CompressionPlan.Level.LIGHT)
            .firstOrNull { estimate(CompressionChoice.Quality(it)).second }?.let { choice = CompressionChoice.Quality(it) }
        measured = true
    }

    fun start() {
        val list = chosen.filter { it.path in facts }
        chosen = list
        results = emptyList()
        saved = null
        step = CompressStep.RUN
        job = scope.launch {
            for ((k, entry) in list.withIndex()) {
                current = k
                progress = 0f
                val file = File(entry.path)
                val target = compressedTarget(file)
                val before = file.length().toDouble()
                val outcome = runCatching { CompressionWork.run(context, file, target, choice, hevc) { progress = it } }
                val error = outcome.exceptionOrNull()
                if (error is CancellationException) throw error
                results = results + CompressResult(
                    entry, before, target.takeIf { outcome.getOrNull() == CompressionWork.Outcome.DONE },
                    when (outcome.getOrNull()) {
                        CompressionWork.Outcome.DONE -> null
                        CompressionWork.Outcome.ALREADY_LIGHT -> str(R.string.cp_already_light)
                        CompressionWork.Outcome.TOO_LONG -> str(R.string.cp_too_long)
                        null -> error?.localizedMessage ?: str(R.string.cp_failed)
                    },
                )
            }
            job = null
            if (!photos) {
                if (Storage.isPublic) results.forEach { r -> r.output?.let { Storage.scan(context, it.absolutePath) } }
                Engine.rescan()
            }
            step = CompressStep.DONE
        }
    }

    Column(Modifier.fillMaxSize().background(Bg).blockTouches().statusBarsPadding().navigationBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { back() }) { Icon(Icons.Rounded.ArrowBack, null, tint = Ink) }
            Text(stringResource(R.string.home_compress), color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        }
        when (step) {
            CompressStep.PICK -> {
                Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    CompressionSourceTab("Photos", photos, Modifier.weight(1f)) { if (!photos) { photos = true; chosen = picked } }
                    CompressionSourceTab(str(R.string.cp_app_videos), !photos, Modifier.weight(1f)) { if (photos) { photos = false; chosen = emptyList() } }
                }
                if (photos) {
                    OutlinedButton(
                        onClick = { picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.VideoOnly)) }, enabled = !preparing,
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
                    ) {
                        if (preparing) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp) else Icon(Icons.Rounded.VideoLibrary, null)
                        Spacer(Modifier.size(8.dp))
                        Text(str(R.string.cp_pick_many))
                    }
                }
                Text(str(R.string.cp_pick_hint), color = Muted, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
                val videos = if (photos) picked else Engine.entries.filter { it.isVideo && it.exists }
                if (videos.isEmpty()) {
                    Box(Modifier.weight(1f)) {
                        if (!photos) EmptyState(stringResource(R.string.no_videos), stringResource(R.string.no_videos_hint))
                        else Text(str(R.string.cp_none_selected), color = Muted, modifier = Modifier.padding(16.dp))
                    }
                } else {
                    LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(videos, key = { it.path }) { entry ->
                            val on = chosen.any { it.path == entry.path }
                            Row(
                                Modifier.fillMaxWidth().padding(horizontal = 14.dp).clip(RoundedCornerShape(14.dp)).background(if (on) Surface2 else Surface1)
                                    .clickable { chosen = if (on) chosen.filter { it.path != entry.path } else chosen + entry }.padding(10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Thumb(entry.thumbnail, entry.path, modifier = Modifier.size(width = 112.dp, height = 63.dp).clip(RoundedCornerShape(9.dp)))
                                Column(Modifier.weight(1f).padding(start = 11.dp)) {
                                    Text(entry.title, color = Ink, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                    Text(formatSize(remember(entry.path) { File(entry.path).length().toDouble() }), color = Muted, fontSize = 12.sp)
                                }
                                if (on) Icon(Icons.Rounded.CheckCircle, null, tint = accent, modifier = Modifier.size(22.dp))
                            }
                        }
                    }
                }
                CompressBar(str(R.string.cp_next, chosen.size), chosen.isNotEmpty()) { step = CompressStep.OPTIONS }
            }

            CompressStep.OPTIONS -> {
                val before = chosen.sumOf { facts[it.path]?.source?.bytes ?: 0.0 }
                Column(
                    Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 6.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Text(
                        if (chosen.size == 1) chosen[0].title else str(R.string.cp_count, chosen.size), color = Ink, fontSize = 16.sp,
                        fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis,
                    )
                    if (before > 0) Text(formatSize(before), color = Muted, fontSize = 13.sp)
                    if (!measured) CircularProgressIndicator(Modifier.size(26.dp), color = accent) else {
                        levelNames.forEach { (level, names) ->
                            val value = CompressionChoice.Quality(level)
                            CompressRow(str(names.first), str(names.second), estimate(value), before, choice == value) { choice = value }
                        }
                        Text(str(R.string.cp_limit_title), color = Muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 6.dp))
                        val bound = CompressionChoice.Limit(limit * 1e6)
                        CompressRow(str(R.string.cp_limit_row, limit), str(R.string.cp_limit_text), estimate(bound), before, choice == bound) { choice = bound }
                        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            limitSizes.forEach { size ->
                                Chip(str(R.string.cp_mb, size), limit == size) {
                                    limit = size
                                    choice = CompressionChoice.Limit(size * 1e6)
                                    Prefs.prefs.edit().putInt("compressionLimit", size).apply()
                                }
                            }
                        }
                        Row(
                            Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Surface1).padding(12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(Modifier.weight(1f)) {
                                Text(str(R.string.cp_hevc), color = Ink, fontWeight = FontWeight.SemiBold)
                                Text(str(R.string.cp_hevc_text), color = Muted, fontSize = 12.sp)
                            }
                            Switch(hevc, { hevc = it; Prefs.prefs.edit().putBoolean("compressionHEVC", it).apply() })
                        }
                    }
                }
                CompressBar(str(R.string.cp_start, chosen.size), measured && estimate(choice).second) { start() }
            }

            CompressStep.RUN -> Column(
                Modifier.weight(1f).fillMaxWidth().padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
            ) {
                if (chosen.size > 1) Text(str(R.string.cp_which, current + 1, chosen.size), color = Muted, fontSize = 14.sp)
                Text("${(progress * 100).toInt()} %", color = Ink, fontSize = 44.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(12.dp))
                LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth(), color = accent)
                Spacer(Modifier.height(12.dp))
                Text(str(R.string.cp_awake), color = Muted, fontSize = 13.sp)
                TextButton(onClick = { back() }) { Text(stringResource(R.string.cancel)) }
            }

            CompressStep.DONE -> {
                val made = results.filter { it.output != null }
                val old = made.sumOf { it.before }
                val new = made.sumOf { it.output!!.length().toDouble() }
                Column(
                    Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    if (made.isNotEmpty()) {
                        Text(str(R.string.cp_done_title), color = Ink, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                        Text("${formatSize(old)}  →  ${formatSize(new)}", color = Ink, fontSize = 19.sp, fontWeight = FontWeight.SemiBold)
                        Text(str(R.string.cp_saving, formatSize(old - new), ((1 - new / old) * 100).roundToInt()), color = Color(0xFF34C759), fontWeight = FontWeight.SemiBold)
                        if (!photos) Text(str(R.string.cp_kept), color = Muted)
                    }
                    results.filter { it.note != null }.forEach { result ->
                        Column {
                            if (results.size > 1) Text(result.entry.title, color = Ink, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(result.note.orEmpty(), color = Muted, fontSize = 14.sp)
                        }
                    }
                    if (saved == false) Text(str(R.string.cp_save_failed), color = Color(0xFFFF6B6B))
                    if (made.isNotEmpty()) {
                        if (photos) Button(
                            onClick = { scope.launch { saved = withContext(Dispatchers.IO) { made.map { saveVideoToGallery(context, it.output!!) }.all { it } } } },
                            enabled = saved != true, colors = ButtonDefaults.buttonColors(containerColor = accent), modifier = Modifier.fillMaxWidth(),
                        ) { Text(str(if (saved == true) R.string.cp_saved_photos else R.string.cp_save_photos)) }
                        OutlinedButton(onClick = { Exporter.share(context, made.mapNotNull { it.output }) }, modifier = Modifier.fillMaxWidth()) {
                            Text(stringResource(R.string.share))
                        }
                    }
                }
                CompressBar(str(R.string.cp_finished), true, onClose)
            }
        }
    }
}

@Composable
private fun CompressBar(text: String, enabled: Boolean, onClick: () -> Unit) {
    Box(Modifier.fillMaxWidth().background(Surface1).padding(horizontal = 16.dp, vertical = 10.dp), contentAlignment = Alignment.Center) {
        Button(
            onClick = onClick, enabled = enabled, shape = RoundedCornerShape(14.dp), colors = ButtonDefaults.buttonColors(containerColor = accent),
            modifier = Modifier.widthIn(max = 560.dp).fillMaxWidth().height(50.dp),
        ) { Text(text, fontWeight = FontWeight.Bold) }
    }
}

@Composable
private fun CompressRow(title: String, detail: String, found: Triple<Double, Boolean, Boolean>, before: Double, selected: Boolean, onClick: () -> Unit) {
    val (size, useful, possible) = found
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Surface1)
            .border(2.dp, if (selected) accent else Color.Transparent, RoundedCornerShape(14.dp)).clickable(onClick = onClick).padding(13.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, color = Ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            Text(detail, color = Muted, fontSize = 12.sp)
        }
        Column(horizontalAlignment = Alignment.End) {
            if (useful) {
                Text("≈ " + formatSize(size), color = Ink, fontWeight = FontWeight.SemiBold)
                Text("−${((1 - size / before) * 100).roundToInt()} %", color = Color(0xFF34C759), fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            } else {
                Text(str(if (possible) R.string.cp_no_gain else R.string.cp_impossible), color = Muted, fontSize = 13.sp)
            }
        }
    }
}

@Composable
private fun CompressionSourceTab(text: String, selected: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Box(
        modifier = modifier.height(54.dp).clip(RoundedCornerShape(15.dp))
            .background(if (selected) accent else Surface2)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Text(text, color = Ink, fontSize = 14.sp, fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** « Ma vidéo (compressée).mp4 » à côté de l'original, sans écraser un fichier existant. */
private fun compressedTarget(file: File): File {
    val stem = file.nameWithoutExtension + str(R.string.cp_suffix)
    var target = File(file.parentFile, "$stem.mp4")
    var n = 2
    while (target.exists()) target = File(file.parentFile, "$stem ${n++}.mp4")
    return target
}

private fun copyPickedVideo(context: Context, uri: Uri): Entry? = runCatching {
    val id = UUID.randomUUID().toString()
    val name = context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
        ?.substringBeforeLast('.')?.replace(Regex("[/\\\\:*?\"<>|]"), " ")?.trim()?.ifBlank { null } ?: str(R.string.cp_from_photos)
    val folder = File(File(context.cacheDir, "FaxelCompression"), id).apply { mkdirs() }
    val output = File(folder, "$name.mp4")
    context.contentResolver.openInputStream(uri)?.use { input ->
        output.outputStream().use { stream -> input.copyTo(stream) }
    } ?: return null
    Entry(
        uid = "photo-$id", path = output.absolutePath, title = name,
        duration = null, filesize = output.length().toDouble(), thumbnail = null, date = "", uploader = "",
        platformName = "Photos", sourceUrl = uri.toString(), mediaType = "video", isFolder = false, exists = true,
    )
}.getOrNull()

private fun saveVideoToGallery(context: Context, file: File): Boolean = runCatching {
    val resolver = context.contentResolver
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, file.name)
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            put(MediaStore.Video.Media.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/Faxel")
            put(MediaStore.Video.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values) ?: return false
        try {
            resolver.openOutputStream(uri)?.use { output -> file.inputStream().use { it.copyTo(output) } }
                ?: throw IllegalStateException(str(R.string.cp_no_gallery))
            values.clear(); values.put(MediaStore.Video.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        } catch (error: Throwable) {
            resolver.delete(uri, null, null)
            throw error
        }
    } else {
        val directory = context.getExternalFilesDir(Environment.DIRECTORY_MOVIES) ?: return false
        val copy = File(directory, file.name)
        file.copyTo(copy, overwrite = true)
        android.media.MediaScannerConnection.scanFile(context, arrayOf(copy.absolutePath), arrayOf("video/mp4"), null)
    }
    true
}.getOrDefault(false)
