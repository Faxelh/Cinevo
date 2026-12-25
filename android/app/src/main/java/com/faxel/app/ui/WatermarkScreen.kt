package com.faxel.app.ui

import android.graphics.Bitmap
import android.graphics.RectF
import androidx.activity.compose.BackHandler
import androidx.annotation.OptIn
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AutoFixHigh
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.TouchApp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Slider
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
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.Effect
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import com.faxel.app.R
import com.faxel.app.data.CompressionPlan
import com.faxel.app.data.Prefs
import com.faxel.app.data.VideoPipe
import com.faxel.app.data.WatermarkCleaner
import com.faxel.app.data.WatermarkEffect
import com.faxel.app.data.WatermarkLook
import com.faxel.app.data.WatermarkMode
import com.faxel.app.engine.Engine
import com.faxel.app.engine.Storage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.math.max
import kotlin.math.min

private const val MAX_ZONES = 8

/** Une zone à traiter, en proportions de l'image (0…1, origine en haut à gauche). */
private data class WmZone(val rect: RectF, val id: Long = System.nanoTime()) {
    /** Gauche, haut, droite, bas. */
    val box get() = floatArrayOf(rect.left, rect.top, rect.right, rect.bottom)
}

// MARK: Zones types par plateforme

/** Endroits où chaque plateforme pose son logo ou son pseudo : un point de départ, les zones restent modifiables. */
private class WmPreset(val name: String, val rects: List<RectF>)

@Composable
private fun platformPresets(): List<WmPreset> = listOf(
    WmPreset("TikTok", listOf(RectF(0.03f, 0.04f, 0.45f, 0.15f), RectF(0.55f, 0.83f, 0.97f, 0.94f))),
    WmPreset("Instagram", listOf(RectF(0.02f, 0.03f, 0.48f, 0.11f), RectF(0.02f, 0.80f, 0.54f, 0.88f))),
    WmPreset("Facebook", listOf(RectF(0.60f, 0.02f, 0.98f, 0.11f), RectF(0.02f, 0.86f, 0.50f, 0.95f))),
    WmPreset("YouTube Shorts", listOf(RectF(0.02f, 0.80f, 0.54f, 0.88f))),
    WmPreset("Snapchat", listOf(RectF(0.72f, 0.03f, 0.98f, 0.15f))),
    WmPreset("CapCut", listOf(RectF(0.28f, 0.86f, 0.72f, 0.96f))),
    WmPreset("Kwai / Likee", listOf(RectF(0.58f, 0.84f, 0.98f, 0.95f), RectF(0.03f, 0.03f, 0.37f, 0.13f))),
    WmPreset("Triller / Zoomerang", listOf(RectF(0.60f, 0.03f, 0.97f, 0.13f))),
    WmPreset("Pinterest", listOf(RectF(0.02f, 0.02f, 0.38f, 0.11f))),
    WmPreset(stringResource(R.string.wm_tv), listOf(RectF(0.72f, 0.04f, 0.98f, 0.16f), RectF(0f, 0.80f, 1f, 1f))),
    WmPreset(stringResource(R.string.wm_stock), listOf(RectF(0.18f, 0.40f, 0.82f, 0.60f))),
)

@Composable
private fun positionPresets(): List<WmPreset> = listOf(
    WmPreset(stringResource(R.string.wm_top_left), listOf(RectF(0.02f, 0.03f, 0.32f, 0.15f))),
    WmPreset(stringResource(R.string.wm_top_right), listOf(RectF(0.68f, 0.03f, 0.98f, 0.15f))),
    WmPreset(stringResource(R.string.wm_bottom_left), listOf(RectF(0.02f, 0.85f, 0.32f, 0.97f))),
    WmPreset(stringResource(R.string.wm_bottom_right), listOf(RectF(0.68f, 0.85f, 0.98f, 0.97f))),
    WmPreset(stringResource(R.string.wm_band_top), listOf(RectF(0f, 0f, 1f, 0.14f))),
    WmPreset(stringResource(R.string.wm_band_bottom), listOf(RectF(0f, 0.86f, 1f, 1f))),
    WmPreset(stringResource(R.string.wm_center), listOf(RectF(0.2f, 0.42f, 0.8f, 0.58f))),
    WmPreset(
        stringResource(R.string.wm_four_corners),
        listOf(
            RectF(0.02f, 0.03f, 0.32f, 0.14f), RectF(0.68f, 0.03f, 0.98f, 0.14f),
            RectF(0.02f, 0.86f, 0.32f, 0.97f), RectF(0.68f, 0.86f, 0.98f, 0.97f),
        ),
    ),
)

/** Les zones de la dernière copie créée, pour enchaîner plusieurs vidéos d'une même source. */
private object WatermarkMemory {
    private const val KEY = "watermarkLastZones"

    fun remember(zones: List<WmZone>) {
        val text = zones.take(MAX_ZONES).joinToString(";") { z -> "${z.rect.left},${z.rect.top},${z.rect.right},${z.rect.bottom}" }
        Prefs.prefs.edit().putString(KEY, text).apply()
    }

    fun last(): List<RectF> = runCatching {
        (Prefs.prefs.getString(KEY, "") ?: "").split(";").filter { it.isNotBlank() }.mapNotNull { part ->
            val v = part.split(",").mapNotNull { it.toFloatOrNull() }
            if (v.size == 4) RectF(v[0], v[1], v[2], v[3]) else null
        }
    }.getOrDefault(emptyList())
}

/** « Ma vidéo (sans filigrane).mp4 » à côté de l'original. */
private fun targetFile(source: File, suffix: String): File {
    val folder = source.parentFile ?: source.absoluteFile.parentFile
    val base = source.nameWithoutExtension + " ($suffix)"
    var candidate = File(folder, "$base.mp4")
    var n = 2
    while (candidate.exists()) {
        candidate = File(folder, "$base $n.mp4")
        n++
    }
    return candidate
}

// MARK: Écran

private enum class WmPhase { SEARCHING, LEARNING, READY, UNREADABLE }

private fun cornerPoint(rect: RectF, index: Int, w: Float, h: Float): Offset = when (index) {
    0 -> Offset(rect.left * w, rect.top * h)
    1 -> Offset(rect.right * w, rect.top * h)
    2 -> Offset(rect.left * w, rect.bottom * h)
    else -> Offset(rect.right * w, rect.bottom * h)
}

private fun contains(rect: RectF, nx: Float, ny: Float) = nx >= rect.left && nx <= rect.right && ny >= rect.top && ny <= rect.bottom

/**
 * Cherche le logo dès l'ouverture, l'apprend, et montre l'image avant et après. Un seul calcul à la fois : le plus
 * récent remplace les autres, le téléphone ne chauffe pas pour rien.
 */
@OptIn(UnstableApi::class)
@Composable
fun WatermarkScreen(file: File, onClose: () -> Unit) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
    var phase by remember { mutableStateOf(WmPhase.SEARCHING) }
    var look by remember { mutableStateOf<WatermarkLook?>(null) }
    var cleaner by remember { mutableStateOf<WatermarkCleaner?>(null) }
    var percent by remember { mutableFloatStateOf(0f) }
    var zones by remember { mutableStateOf<List<WmZone>>(emptyList()) }
    var mode by remember { mutableStateOf(WatermarkMode.ERASE) }
    var strength by remember { mutableFloatStateOf(0.5f) }
    var again by remember { mutableStateOf(0) }
    var moment by remember { mutableStateOf(0) }
    var after by remember { mutableStateOf<Bitmap?>(null) }
    var showBefore by remember { mutableStateOf(false) }
    var selectedId by remember { mutableStateOf<Long?>(null) }
    var drawing by remember { mutableStateOf<RectF?>(null) }
    var advanced by remember { mutableStateOf(false) }
    var note by remember { mutableStateOf<String?>(null) }
    var copying by remember { mutableStateOf<Job?>(null) }
    var progress by remember { mutableFloatStateOf(0f) }
    var result by remember { mutableStateOf<File?>(null) }
    var failed by remember { mutableStateOf<String?>(null) }
    val suffix = stringResource(R.string.wm_suffix)

    // Retour pendant une copie : on demande d'abord, au lieu de tout perdre d'un geste.
    var confirmLeave by remember { mutableStateOf(false) }
    fun leave() { if (copying != null) confirmLeave = true else onClose() }
    BackHandler { leave() }
    if (confirmLeave) {
        AlertDialog(
            onDismissRequest = { confirmLeave = false },
            title = { Text(stringResource(R.string.wm_leave_title)) },
            text = { Text(stringResource(R.string.wm_leave_text)) },
            confirmButton = { TextButton(onClick = { confirmLeave = false }) { Text(stringResource(R.string.wm_leave_stay)) } },
            dismissButton = {
                TextButton(onClick = {
                    confirmLeave = false
                    copying?.cancel()
                    onClose()
                }) { Text(stringResource(R.string.wm_leave_quit)) }
            },
        )
    }

    // 1. Regarder la vidéo et chercher le logo.
    LaunchedEffect(file, again) {
        phase = WmPhase.SEARCHING
        percent = 0f
        val seen = look ?: runCatching { WatermarkLook.open(context, file) { percent = it } }
            .onFailure { if (it is CancellationException) throw it }.getOrNull()
        look = seen
        if (seen == null) {
            phase = WmPhase.UNREADABLE
            return@LaunchedEffect
        }
        val found = withContext(Dispatchers.Default) { seen.finder.detect() }
        // L'image montrée est une image où le logo est bien là.
        moment = found.firstOrNull()?.let { best -> seen.moments.indexOfFirst { best.on.getOrElse(it.index) { false } } }?.coerceAtLeast(0) ?: 0
        selectedId = null
        if (found.isNotEmpty()) zones = found.map { WmZone(RectF(it.box[0], it.box[1], it.box[2], it.box[3])) }
        else phase = WmPhase.READY
    }

    // 2. Apprendre chaque zone, un instant après le dernier geste.
    LaunchedEffect(look, zones, mode, if (mode == WatermarkMode.ERASE) 0f else strength) {
        val seen = look ?: return@LaunchedEffect
        cleaner = null
        after = null
        if (zones.isEmpty()) {
            if (phase != WmPhase.SEARCHING) phase = WmPhase.READY
            return@LaunchedEffect
        }
        phase = WmPhase.LEARNING
        percent = 0f
        delay(450)
        val learned = runCatching {
            withContext(Dispatchers.Default) { WatermarkCleaner.learn(context, seen, zones.map { it.box }, mode, strength) { percent = it } }
        }.onFailure { if (it is CancellationException) throw it }.getOrNull()
        cleaner = learned
        phase = if (learned == null) WmPhase.UNREADABLE else WmPhase.READY
    }

    // 3. L'image « après » de l'instant choisi.
    LaunchedEffect(cleaner, moment) {
        val ready = cleaner
        val seen = look
        after = if (ready == null || seen == null) null else withContext(Dispatchers.Default) {
            runCatching { seen.moments.getOrNull(moment)?.let { ready.preview(seen, it) } }.getOrNull()
        }
    }

    KeepScreenOn(copying != null || phase == WmPhase.SEARCHING)

    fun addZones(new: List<RectF>) {
        val room = MAX_ZONES - zones.size
        if (room <= 0) {
            note = context.getString(R.string.wm_max)
            return
        }
        note = null
        showBefore = false
        val added = new.take(room).mapIndexed { i, rect -> WmZone(RectF(rect), System.nanoTime() + i) }
        zones = zones + added
        selectedId = added.lastOrNull()?.id
    }

    fun update(id: Long, rect: RectF) {
        zones = zones.map { if (it.id == id) it.copy(rect = rect) else it }
    }

    fun export() {
        val ready = cleaner ?: return
        val seen = look ?: return
        val target = targetFile(file, suffix)
        failed = null
        result = null
        progress = 0f
        selectedId = null
        copying = scope.launch {
            // Même définition, même format, et assez de débit pour ne rien perdre au passage.
            val source = seen.facts.source
            val floor = CompressionPlan.need(source.width * source.height, source.fps, source.hevc)
            val video = min(max(source.video * 1.15, floor), floor * 4).toInt()
            suspend fun copy(hevc: Boolean, reduced: Boolean) {
                val effects = buildList<Effect> {
                    add(WatermarkEffect(ready))
                    if (reduced) add(Presentation.createForHeight(min(1080, source.height)))
                }
                VideoPipe.copy(context, file, target, seen.facts, VideoPipe.Plan(video, hevc), effects) { progress = it }
            }
            val done = runCatching {
                runCatching { copy(source.hevc, false) }.onFailure {
                    if (it is CancellationException) throw it
                    // Second essai : H.264, 1080p au plus (vidéos 4K ou HDR que le téléphone n'arrive pas à réencoder).
                    copy(false, true)
                }
            }
            copying = null
            val error = done.exceptionOrNull()
            if (error is CancellationException) throw error
            if (error != null) {
                failed = error.message ?: context.getString(R.string.cp_failed)
            } else {
                result = target
                WatermarkMemory.remember(zones)
                if (Storage.isPublic) Storage.scan(context, target.absolutePath)
                Engine.rescan()
            }
        }
    }

    val shown = look?.moments?.getOrNull(moment)?.image
    val busy = phase == WmPhase.SEARCHING || phase == WmPhase.LEARNING

    Column(Modifier.fillMaxSize().background(Color(0xFF0B0B0F)).blockTouches().statusBarsPadding().navigationBarsPadding()) {
        Row(Modifier.fillMaxWidth().padding(4.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { leave() }) { Icon(Icons.Rounded.Close, stringResource(R.string.cancel), tint = Color.White) }
            Text(stringResource(R.string.wm_title), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        }
        Column(
            Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            val image = if (showBefore) shown else (after ?: shown)
            val ratio = (image?.let { it.width.toFloat() / it.height.coerceAtLeast(1) } ?: (16f / 9f)).coerceIn(0.4f, 3f)
            val tallest = (LocalConfiguration.current.screenHeightDp * 0.5f).dp
            Box(Modifier.widthIn(max = 760.dp).fillMaxWidth(), contentAlignment = Alignment.Center) {
                BoxWithConstraints(
                    Modifier.heightIn(max = tallest).aspectRatio(ratio, matchHeightConstraintsFirst = ratio < 1f)
                        .clip(RoundedCornerShape(14.dp)).background(Color.Black),
                ) {
                    val w = constraints.maxWidth.toFloat()
                    val h = constraints.maxHeight.toFloat()
                    val slop = 28f * density.density
                    if (image != null) Image(image.asImageBitmap(), null, contentScale = ContentScale.FillBounds, modifier = Modifier.fillMaxSize())
                    if (look != null && copying == null) Box(
                        Modifier.fillMaxSize()
                            .pointerInput(w, h) {
                                detectTapGestures { offset ->
                                    val nx = offset.x / w
                                    val ny = offset.y / h
                                    val hit = zones.lastOrNull { contains(it.rect, nx, ny) }
                                    when {
                                        hit != null -> selectedId = hit.id
                                        selectedId != null -> selectedId = null
                                        // Un toucher sur le logo suffit : seul ce qui ne bouge pas dans la zone sera effacé.
                                        phase != WmPhase.SEARCHING -> {
                                            val bw = if (h > w) 0.44f else 0.26f
                                            val bh = if (h > w) 0.11f else 0.16f
                                            val left = (nx - bw / 2).coerceIn(0f, 1f - bw)
                                            val top = (ny - bh / 2).coerceIn(0f, 1f - bh)
                                            addZones(listOf(RectF(left, top, left + bw, top + bh)))
                                        }
                                    }
                                }
                            }
                            .pointerInput(w, h) {
                                // 0 = dessin d'une nouvelle zone, 1 = déplacement, 2 = redimensionnement
                                var kind = 0
                                var movingId = -1L
                                var origin = RectF()
                                var start = Offset.Zero
                                var end = Offset.Zero
                                var anchor = Offset.Zero
                                detectDragGestures(
                                    onDragStart = { pos ->
                                        start = pos
                                        end = pos
                                        val current = zones.firstOrNull { it.id == selectedId }
                                        val corner = current?.let { zone ->
                                            (0..3).minByOrNull { (cornerPoint(zone.rect, it, w, h) - pos).getDistance() }
                                                ?.takeIf { (cornerPoint(zone.rect, it, w, h) - pos).getDistance() < slop }
                                        }
                                        if (current != null && corner != null) {
                                            kind = 2
                                            movingId = current.id
                                            anchor = cornerPoint(current.rect, 3 - corner, w, h)
                                        } else {
                                            val hit = zones.lastOrNull { contains(it.rect, pos.x / w, pos.y / h) }
                                            if (hit != null) {
                                                kind = 1
                                                movingId = hit.id
                                                origin = RectF(hit.rect)
                                                selectedId = hit.id
                                            } else {
                                                kind = 0
                                            }
                                        }
                                    },
                                    onDragEnd = {
                                        if (kind == 0) {
                                            val rect = normalize(start, end, w, h)
                                            drawing = null
                                            if (rect.width() > 0.03f && rect.height() > 0.015f && phase != WmPhase.SEARCHING) addZones(listOf(rect))
                                        }
                                    },
                                    onDragCancel = { drawing = null },
                                ) { change, amount ->
                                    change.consume()
                                    end += amount
                                    when (kind) {
                                        0 -> drawing = normalize(start, end, w, h)
                                        1 -> {
                                            val bw = origin.width()
                                            val bh = origin.height()
                                            val left = (origin.left + (end.x - start.x) / w).coerceIn(0f, 1f - bw)
                                            val top = (origin.top + (end.y - start.y) / h).coerceIn(0f, 1f - bh)
                                            update(movingId, RectF(left, top, left + bw, top + bh))
                                        }
                                        else -> {
                                            val rect = normalize(anchor, end, w, h)
                                            if (rect.width() > 0.02f && rect.height() > 0.015f) update(movingId, rect)
                                        }
                                    }
                                }
                            },
                    )
                    zones.forEach { zone ->
                        ZoneBox(zone.rect, w, h, density.density, if (zone.id == selectedId) accent else Color.White.copy(alpha = 0.7f), zone.id == selectedId)
                    }
                    drawing?.let { ZoneBox(it, w, h, density.density, Color.Yellow, false) }
                    if (busy) Row(
                        Modifier.align(Alignment.Center).clip(RoundedCornerShape(24.dp)).background(Color.Black.copy(alpha = 0.7f)).padding(horizontal = 16.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        CircularProgressIndicator(Modifier.size(18.dp), color = Color.White, strokeWidth = 2.dp)
                        Spacer(Modifier.size(10.dp))
                        Text(
                            stringResource(if (phase == WmPhase.SEARCHING) R.string.wm_searching else R.string.wm_learning, (percent * 100).toInt()),
                            color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                        )
                    }
                }
            }

            look?.let { seen ->
                Spacer(Modifier.height(10.dp))
                // Quelques instants de la vidéo : un toucher montre le résultat à cet endroit.
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    seen.moments.forEachIndexed { k, one ->
                        Image(
                            remember(one) { one.image.asImageBitmap() }, formatMs((one.seconds * 1000).toLong()), contentScale = ContentScale.Crop,
                            modifier = Modifier.size(46.dp).clip(RoundedCornerShape(9.dp))
                                .border(if (k == moment) 2.dp else 0.dp, if (k == moment) accent else Color.Transparent, RoundedCornerShape(9.dp))
                                .clickable { moment = k },
                        )
                    }
                }
                Spacer(Modifier.height(10.dp))
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Chip(stringResource(R.string.wm_before), showBefore) { showBefore = true }
                    Chip(stringResource(R.string.wm_after), !showBefore) { showBefore = false }
                    Spacer(Modifier.weight(1f))
                    if (selectedId != null) TextButton(onClick = {
                        zones = zones.filter { it.id != selectedId }
                        selectedId = null
                    }) {
                        Icon(Icons.Rounded.Delete, null, tint = Color(0xFFFF453A), modifier = Modifier.size(18.dp))
                        Spacer(Modifier.size(5.dp))
                        Text(stringResource(R.string.wm_remove_zone), color = Color(0xFFFF453A))
                    }
                }
            }
            Spacer(Modifier.height(12.dp))

            val warn = Color(0xFFFF9F0A)
            when {
                phase == WmPhase.SEARCHING -> Status(Icons.Rounded.AutoFixHigh, accent, stringResource(R.string.wm_auto_title), stringResource(R.string.wm_auto_text))
                phase == WmPhase.UNREADABLE -> Status(Icons.Rounded.Info, warn, stringResource(R.string.wm_unreadable), "")
                zones.isEmpty() -> Status(Icons.Rounded.TouchApp, warn, stringResource(R.string.wm_none_title), stringResource(R.string.wm_none_text))
                (cleaner?.unsure ?: 0) > 0 -> Status(Icons.Rounded.Info, warn, stringResource(R.string.wm_unsure_title), stringResource(R.string.wm_unsure_text))
                zones.size > 1 -> Status(Icons.Rounded.CheckCircle, Good, stringResource(R.string.wm_many_title, zones.size), stringResource(R.string.wm_many_text))
                else -> Status(Icons.Rounded.CheckCircle, Good, stringResource(R.string.wm_one_title), stringResource(R.string.wm_one_text))
            }
            note?.let {
                Spacer(Modifier.height(8.dp))
                Text(it, color = Color(0xFF9A9AA8), fontSize = 13.sp)
            }

            if (look != null) {
                Spacer(Modifier.height(10.dp))
                Column(Modifier.widthIn(max = 760.dp).fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Color.White.copy(alpha = 0.05f))) {
                    Text(
                        stringResource(R.string.wm_advanced), color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.fillMaxWidth().clickable { advanced = !advanced }.padding(14.dp),
                    )
                    if (advanced) Column(Modifier.padding(start = 14.dp, end = 14.dp, bottom = 14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Chip(stringResource(R.string.wm_erase), mode == WatermarkMode.ERASE) { mode = WatermarkMode.ERASE }
                            Chip(stringResource(R.string.wm_blur), mode == WatermarkMode.BLUR) { mode = WatermarkMode.BLUR }
                            Chip(stringResource(R.string.wm_pixels), mode == WatermarkMode.PIXELS) { mode = WatermarkMode.PIXELS }
                        }
                        if (mode != WatermarkMode.ERASE) {
                            Text(stringResource(R.string.wm_strength), color = Color.White, fontSize = 14.sp)
                            Slider(strength, { strength = it })
                        }
                        val platforms = platformPresets()
                        val positions = positionPresets()
                        Text(stringResource(R.string.wm_platforms), color = Color(0xFF9A9AA8), fontSize = 12.sp)
                        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            platforms.forEach { preset -> Chip(preset.name, false) { addZones(preset.rects) } }
                        }
                        Text(stringResource(R.string.wm_positions), color = Color(0xFF9A9AA8), fontSize = 12.sp)
                        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            positions.forEach { preset -> Chip(preset.name, false) { addZones(preset.rects) } }
                            val last = remember { WatermarkMemory.last() }
                            if (last.isNotEmpty()) Chip(stringResource(R.string.wm_last_zones), false) { addZones(last) }
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedButton(onClick = { again++ }) { Text(stringResource(R.string.wm_search_again)) }
                            if (zones.isNotEmpty()) OutlinedButton(onClick = {
                                zones = emptyList()
                                selectedId = null
                            }) { Text(stringResource(R.string.wm_clear)) }
                        }
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
        }

        // Le bouton principal reste toujours sous le pouce.
        Column(Modifier.fillMaxWidth().background(Color(0xFF15151B)).padding(horizontal = 16.dp, vertical = 12.dp)) {
            when {
                copying != null -> {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(R.string.wm_working, (progress * 100).toInt()), color = Color.White, modifier = Modifier.weight(1f))
                        TextButton(onClick = { copying?.cancel(); copying = null }) { Text(stringResource(R.string.cancel)) }
                    }
                    LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
                }
                result != null -> {
                    Text(stringResource(R.string.wm_done, result?.name.orEmpty()), color = Good, fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.height(8.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        OutlinedButton(onClick = { result?.let { Exporter.share(context, listOf(it)) } }, modifier = Modifier.weight(1f)) { Text(stringResource(R.string.share)) }
                        Button(onClick = onClose, modifier = Modifier.weight(1f)) { Text(stringResource(R.string.ok)) }
                    }
                }
                else -> {
                    failed?.let {
                        Text(it, color = Color(0xFFFF9F0A), fontSize = 13.sp)
                        Spacer(Modifier.height(6.dp))
                    }
                    Button(
                        onClick = { export() }, enabled = cleaner != null,
                        modifier = Modifier.fillMaxWidth().height(50.dp), shape = RoundedCornerShape(14.dp),
                    ) {
                        Icon(Icons.Rounded.AutoFixHigh, null)
                        Spacer(Modifier.size(6.dp))
                        Text(stringResource(R.string.wm_create), fontWeight = FontWeight.Bold)
                    }
                    Spacer(Modifier.height(6.dp))
                    Text(stringResource(R.string.wm_keep), color = Color(0xFF9A9AA8), fontSize = 12.sp)
                }
            }
        }
    }
}

private val Good = Color(0xFF34C759)

@Composable
private fun Status(icon: ImageVector, color: Color, title: String, detail: String) {
    Row(Modifier.widthIn(max = 760.dp).fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Color.White.copy(alpha = 0.07f)).padding(13.dp)) {
        Icon(icon, null, tint = color, modifier = Modifier.size(24.dp))
        Spacer(Modifier.size(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            if (detail.isNotEmpty()) Text(detail, color = Color(0xFF9A9AA8), fontSize = 13.sp)
        }
    }
}

private fun normalize(a: Offset, b: Offset, w: Float, h: Float): RectF {
    val x0 = (minOf(a.x, b.x) / w).coerceIn(0f, 1f)
    val y0 = (minOf(a.y, b.y) / h).coerceIn(0f, 1f)
    val x1 = (maxOf(a.x, b.x) / w).coerceIn(0f, 1f)
    val y1 = (maxOf(a.y, b.y) / h).coerceIn(0f, 1f)
    return RectF(x0, y0, x1, y1)
}

@Composable
private fun ZoneBox(rect: RectF, w: Float, h: Float, density: Float, color: Color, handles: Boolean) {
    val left = (rect.left * w / density).dp
    val top = (rect.top * h / density).dp
    val width = (rect.width() * w / density).dp
    val height = (rect.height() * h / density).dp
    Box(
        Modifier.offset(left, top).size(width, height)
            .clip(RoundedCornerShape(6.dp))
            .background(Color.White.copy(alpha = if (handles) 0.08f else 0f))
            .border(if (handles) 2.dp else 1.dp, color, RoundedCornerShape(6.dp)),
    )
    if (handles) {
        for (i in 0..3) {
            val c = cornerPoint(rect, i, w, h)
            Box(
                Modifier.offset((c.x / density - 8f).dp, (c.y / density - 8f).dp).size(16.dp)
                    .clip(CircleShape).background(color).border(2.dp, Color.Black.copy(alpha = 0.4f), CircleShape),
            )
        }
    }
}
