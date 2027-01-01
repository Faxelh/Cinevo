package com.faxel.app.ui

import android.app.Activity
import android.content.Context
import android.os.Build
import android.view.WindowManager
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.PhotoLibrary
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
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
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.faxel.app.R
import com.faxel.app.data.Entry
import com.faxel.app.data.Find
import com.faxel.app.data.KidsSpace
import com.faxel.app.data.Prefs
import com.faxel.app.engine.Engine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/** De téléphone à téléphone : envoi en Wi-Fi local, QR code à usage unique, accord du destinataire. Le moteur (transfer.py) fait tout. */
object NearSend {
    var shown by mutableStateOf(false)
    var state by mutableStateOf<JSONObject?>(null)
        private set
    private var refreshed = false
    /** Gardés pour « Réessayer ». */
    var offered: List<Entry> = emptyList()
        private set

    private var offeredFiles: List<String> = emptyList()
    val offering get() = offered.isNotEmpty() || offeredFiles.isNotEmpty()
    /** null : rien reçu ou en cours ; sinon, les photos sont-elles dans la galerie ? */
    var photosSaved by mutableStateOf<Boolean?>(null)
        private set
    private val work = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Main + kotlinx.coroutines.SupervisorJob())

    fun open() {
        state = null
        refreshed = false
        photosSaved = null
        shown = true
    }

    fun offer(entries: List<Entry>) {
        open()
        offeredFiles = emptyList()
        offered = entries
        send("offer") { put("paths", JSONArray(entries.filter { it.exists && !it.isFolder }.map { it.path })) }
    }

    /** Photos et vidéos choisies dans la galerie : copiées à part, puis proposées. [step] : combien sont prêtes. */
    fun offerPhotos(context: Context, picked: List<android.net.Uri>, step: (Int) -> Unit, ready: () -> Unit) {
        Engine.fire("transfer", JSONObject().put("do", "place")) { result ->
            val folder = result.optString("folder")
            if (folder.isEmpty()) return@fire ready()
            work.launch {
                val paths = ArrayList<String>()
                picked.forEachIndexed { k, uri ->
                    withContext(Dispatchers.IO) { copy(context, uri, k, java.io.File(folder)) }?.let { paths += it }
                    step(k + 1)
                }
                ready()
                offerFiles(paths, picked.size)
            }
        }
    }

    /** Applications installées : copiées à part (en un seul fichier chacune), puis proposées. */
    fun offerApps(apps: List<PhoneApp>, step: (Int) -> Unit, ready: () -> Unit) {
        Engine.fire("transfer", JSONObject().put("do", "place")) { result ->
            val folder = result.optString("folder")
            if (folder.isEmpty()) return@fire ready()
            work.launch {
                val paths = ArrayList<String>()
                apps.forEachIndexed { k, app ->
                    withContext(Dispatchers.IO) { NearApps.pack(app, java.io.File(folder)) }?.let { paths += it }
                    step(k + 1)
                }
                ready()
                offerFiles(paths, apps.size)
            }
        }
    }

    private fun copy(context: Context, uri: android.net.Uri, k: Int, folder: java.io.File): String? = runCatching {
        val resolver = context.contentResolver
        val named = resolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }.orEmpty()
        val known = named.substringAfterLast('.', "").lowercase()
        val kind = if (known in KINDS) known else android.webkit.MimeTypeMap.getSingleton().getExtensionFromMimeType(resolver.getType(uri)) ?: "jpg"
        val stem = named.substringBeforeLast('.').replace(Regex("[^\\p{L}\\p{N} ._-]"), " ").trim().take(80).ifEmpty { "Cinevo" }
        var target = java.io.File(folder, "$stem.$kind")
        if (target.exists()) target = java.io.File(folder, "$stem ${k + 1}.$kind")
        (resolver.openInputStream(uri) ?: return null).use { input -> target.outputStream().use { input.copyTo(it) } }
        target.absolutePath
    }.getOrNull()

    private val KINDS = setOf("jpg", "jpeg", "png", "webp", "gif", "heic", "heif", "mp4", "mov", "m4v", "3gp")

    private fun offerFiles(paths: List<String>, asked: Int) {
        open()
        offered = emptyList()
        offeredFiles = paths
        send("offer") { put("picked", JSONArray(paths)).put("asked", asked) }
    }

    fun again() = if (offeredFiles.isEmpty()) offer(offered) else offerFiles(offeredFiles, offeredFiles.size)

    private fun keepPhotos(paths: List<String>) {
        val context = Engine.appContext
        work.launch {
            val files = paths.map { java.io.File(it) }
            val saved = Exporter.toGallery(context, files) == files.size
            if (saved) withContext(Dispatchers.IO) { files.forEach { it.delete() } }
            photosSaved = saved
        }
    }

    /** Code tapé, ou lien `faxel://recevoir?…` du QR code. */
    fun receive(code: String) {
        if (!Prefs.nearSend.value || KidsSpace.active) return
        open()
        offered = emptyList()
        offeredFiles = emptyList()
        send("receive") { put("code", code).put("apps", true) }
    }

    fun reply(accept: Boolean) = send("reply") { put("accept", accept) }

    /** Page « Recevoir », sans rien demander encore. */
    fun receiveForm() {
        open()
        offered = emptyList()
        offeredFiles = emptyList()
    }

    fun close() {
        shown = false
        send("cancel")
    }

    fun refresh() = send("status")

    private fun send(what: String, more: JSONObject.() -> Unit = {}) {
        Engine.fire("transfer", JSONObject().put("do", what).put("device", Build.MODEL ?: "Android").apply(more)) {
            if (it.has("phase")) state = it
            if (it.optString("phase") in listOf("done", "failed") && it.optInt("count") > 0 && !refreshed) {
                refreshed = true
                Engine.refreshLibrary(force = true)
                it.optJSONArray("photos")?.let { list -> List(list.length()) { k -> list.optString(k) } }?.takeIf { list -> list.isNotEmpty() }?.let { list -> keepPhotos(list) }
            }
        }
    }

    /** Lecteur de QR code des services Google : Cinevo n'a pas besoin d'accéder à l'appareil photo. */
    fun scan(context: Context, failed: () -> Unit) {
        runCatching {
            val options = com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions.Builder()
                .setBarcodeFormats(com.google.mlkit.vision.barcode.common.Barcode.FORMAT_QR_CODE).build()
            com.google.mlkit.vision.codescanner.GmsBarcodeScanning.getClient(context, options).startScan()
                .addOnSuccessListener { code -> code.rawValue?.takeIf { it.startsWith("faxel://recevoir") }?.let { receive(it) } ?: failed() }
                .addOnFailureListener { failed() }
        }.onFailure { failed() }
    }
}

@Composable
private fun QrCode(rows: JSONArray) {
    Canvas(Modifier.size(232.dp).clip(RoundedCornerShape(14.dp))) {
        drawRect(Color.White)
        val step = size.width / (rows.length() + 8)         // quatre cases blanches autour
        for (y in 0 until rows.length()) {
            rows.optString(y).forEachIndexed { x, sign ->
                if (sign == '1') drawRect(Color.Black, Offset((x + 4) * step, (y + 4) * step), Size(step + 0.5f, step + 0.5f))
            }
        }
    }
}

@Composable
fun NearSendDialog() {
    if (!NearSend.shown) return
    val activity = LocalContext.current as? Activity
    DisposableEffect(Unit) {
        activity?.window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose { activity?.window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
    }
    LaunchedEffect(Unit) {
        while (true) {
            kotlinx.coroutines.delay(500)
            NearSend.refresh()
        }
    }
    val state = NearSend.state
    val phase = state?.optString("phase").orEmpty()
    val busy = phase in listOf("sending", "receiving", "waiting", "asked")
    Dialog(onDismissRequest = { if (!busy) NearSend.close() }, properties = DialogProperties(usePlatformDefaultWidth = false, dismissOnClickOutside = false)) {
        Column(Modifier.fillMaxSize().background(Bg).systemBarsPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
            Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp, top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.near_title), color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                TextButton(onClick = { NearSend.close() }) {
                    Text(stringResource(if (phase in listOf("done", "failed", "refused", "idle", "")) R.string.close else R.string.cancel), color = accent, fontWeight = FontWeight.SemiBold)
                }
            }
            Column(
                Modifier.widthIn(max = 560.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp), horizontalAlignment = Alignment.CenterHorizontally,
            ) { NearSteps(state, phase) }
        }
    }
}

@Composable
private fun NearSteps(state: JSONObject?, phase: String) {
    val peer = state?.optString("peer").orEmpty()
    val files = state?.optJSONArray("files")
    val count = files?.length() ?: 0
    val total = state?.optDouble("total", 0.0) ?: 0.0
    val skipped = state?.optInt("skipped") ?: 0
    val failure = state?.optString("failure").orEmpty()
    when (phase) {
        "waiting" -> {
            NearCard {
                state?.optJSONArray("qr")?.let { QrCode(it) }
                Text(state?.optString("code").orEmpty(), color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold, fontFamily = FontFamily.Monospace, maxLines = 1)
                Text(stringResource(R.string.near_life, formatTime(state?.optDouble("left", 0.0) ?: 0.0)), color = Muted, fontSize = 13.sp)
            }
            NearCard(Alignment.Start) {
                Text(stringResource(R.string.near_other), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                listOf(R.string.near_step1, R.string.near_step2, R.string.near_step3).forEachIndexed { i, text -> NearStep(i + 1, stringResource(text)) }
            }
            if (skipped > 0) Text(stringResource(R.string.near_skipped, skipped), color = Muted, fontSize = 13.sp)
            NearFiles(state, phase)
        }
        "asked" -> { NearPeople(peer, stringResource(R.string.near_asked, peer), true); NearFiles(state, phase) }
        "looking" -> NearPeople("", stringResource(R.string.near_looking), true)
        "asking" -> {
            NearPeople(peer, stringResource(R.string.near_ask, peer, count, formatSize(total)), false)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedButton(onClick = { NearSend.reply(false) }, modifier = Modifier.weight(1f).height(50.dp), shape = RoundedCornerShape(14.dp)) { Text(stringResource(R.string.near_refuse)) }
                NearButton(stringResource(R.string.near_accept), Modifier.weight(1f)) { NearSend.reply(true) }
            }
            NearFiles(state, phase)
        }
        "sending", "receiving" -> {
            val done = state?.optDouble("done", 0.0) ?: 0.0
            val part = if (total > 0) (done / total).toFloat().coerceIn(0f, 1f) else 0f
            val speed = state?.optDouble("speed", 0.0) ?: 0.0
            val rest = state?.optDouble("remaining", 0.0) ?: 0.0
            NearCard {
                Text(stringResource(if (phase == "sending") R.string.near_sending else R.string.near_receiving, peer), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                Box(Modifier.size(172.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(progress = { part }, color = accent, trackColor = Surface2, strokeWidth = 12.dp, modifier = Modifier.fillMaxSize())
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Text("${(part * 100).toInt()} %", color = Ink, fontSize = 34.sp, fontWeight = FontWeight.Black)
                        Text("${minOf((state?.optInt("index") ?: 0) + 1, count)} / $count", color = Muted, fontSize = 14.sp)
                    }
                }
                Text(listOfNotNull(formatSize(done) + " / " + formatSize(total), if (speed > 0) formatSize(speed) + "/s" else null, if (rest > 0) formatTime(rest) else null).joinToString("   ·   "),
                    color = Muted, fontSize = 13.sp)
            }
            Text(stringResource(R.string.near_keep_open), color = Muted, fontSize = 13.sp)
            NearFiles(state, phase)
        }
        "done" -> {
            val received = state?.optInt("count") ?: 0
            val seconds = state?.optDouble("seconds", 0.0) ?: 0.0
            val photos = state?.optJSONArray("photos")?.length() ?: 0
            val apps = state?.optJSONArray("apps")?.length() ?: 0
            NearResult(Icons.Rounded.CheckCircle, Color(0xFF22C55E), if (received > 0) stringResource(if (photos + apps > 0) R.string.near_received_any else R.string.near_received, received) else stringResource(R.string.near_sent),
                formatSize(total) + if (seconds >= 1) " · " + formatTime(seconds) else "")
            if (photos > 0) Text(
                when (NearSend.photosSaved) {
                    true -> stringResource(R.string.near_photos_ok, photos)
                    false -> stringResource(R.string.near_photos_no)
                    null -> "…"
                }, color = Muted, fontSize = 14.sp, lineHeight = 19.sp, textAlign = TextAlign.Center)
            if (apps > 0) ReceivedApps(java.io.File(state?.optString("apps_folder").orEmpty()))
            if (received > photos + apps) NearButton(stringResource(R.string.near_see), Modifier.fillMaxWidth()) {
                NearSend.close()
                SpaceNav.library = true
            }
            NearFiles(state, phase)
        }
        "refused" -> { NearResult(Icons.Rounded.Close, Color(0xFFF97316), stringResource(R.string.near_refused), ""); NearRetry() }
        else -> {
            if (failure.isNotEmpty()) NearResult(Icons.Rounded.Warning, Color(0xFFF97316), when (failure) {
                "code" -> stringResource(R.string.near_bad)
                "introuvable" -> stringResource(R.string.near_missing)
                "place" -> stringResource(R.string.near_room)
                "délai" -> stringResource(R.string.near_late)
                "apps" -> stringResource(R.string.near_apps_iphone)
                "fichiers" -> stringResource(R.string.near_skipped, skipped)
                "réseau" -> stringResource(R.string.near_network)
                else -> stringResource(R.string.near_cut)
            }, "")
            if (!NearSend.offering) ReceiveForm() else if (failure.isNotEmpty() && failure != "fichiers" && failure != "apps") NearRetry()
        }
    }
}

@Composable
private fun NearCard(align: Alignment.Horizontal = Alignment.CenterHorizontally, content: @Composable () -> Unit) {
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Surface1).padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp), horizontalAlignment = align,
    ) { content() }
}

@Composable
private fun NearButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    Button(onClick = onClick, enabled = enabled, modifier = modifier.height(50.dp), shape = RoundedCornerShape(14.dp)) { Text(text, fontWeight = FontWeight.Bold) }
}

@Composable
private fun NearRetry() {
    if (NearSend.offering) NearButton(stringResource(R.string.retry), Modifier.fillMaxWidth()) { NearSend.again() }
}

@Composable
private fun NearStep(n: Int, text: String) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(26.dp).clip(CircleShape).background(accent), contentAlignment = Alignment.Center) { Text("$n", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold) }
        Text(text, color = Ink, fontSize = 15.sp, lineHeight = 20.sp, modifier = Modifier.padding(start = 12.dp))
    }
}

/** L'autre téléphone, et ce qui se passe. */
@Composable
private fun NearPeople(name: String, text: String, busy: Boolean) = NearCard {
    Box(Modifier.size(76.dp), contentAlignment = Alignment.Center) {
        if (busy) CircularProgressIndicator(color = accent, trackColor = Surface2, modifier = Modifier.fillMaxSize())
        Box(Modifier.size(58.dp).clip(CircleShape).background(accent.copy(alpha = 0.18f)), contentAlignment = Alignment.Center) {
            Text(name.take(1).uppercase().ifEmpty { "?" }, color = accent, fontSize = 24.sp, fontWeight = FontWeight.Bold)
        }
    }
    Text(text, color = Ink, fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
}

@Composable
private fun NearResult(icon: ImageVector, color: Color, text: String, detail: String) = NearCard {
    Icon(icon, null, tint = color, modifier = Modifier.size(58.dp))
    Text(text, color = Ink, fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
    if (detail.isNotEmpty()) Text(detail, color = Muted, fontSize = 14.sp)
}

/** Les fichiers, avec leur vignette ; pendant l'envoi, une coche sur ceux qui sont passés. */
@Composable
private fun NearFiles(state: JSONObject?, phase: String) {
    val files = state?.optJSONArray("files") ?: return
    if (files.length() == 0) return
    val going = phase in listOf("sending", "receiving", "done")
    val index = state.optInt("index")
    NearCard(Alignment.Start) {
        Text(stringResource(R.string.near_total, files.length(), formatSize(state.optDouble("total", 0.0))), color = Ink, fontSize = 15.sp, fontWeight = FontWeight.Bold)
        for (i in 0 until files.length()) {
            val file = files.getJSONObject(i)
            val path = file.optString("path")
            val audio = file.optBoolean("audio")
            val photo = file.optBoolean("photo")
            val app = file.optBoolean("app")
            val entry = if (path.isEmpty()) null else remember(path) { Engine.entries.firstOrNull { it.path == path } }
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (app) AppSign() else Thumb(if (photo && path.isNotEmpty()) path else entry?.thumbnail, path.ifEmpty { file.optString("title") }, modifier = Modifier.width(if (audio || photo) 44.dp else 70.dp).height(44.dp), audio = audio)
                Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                    Text(file.optString("title"), color = Ink, fontSize = 15.sp, lineHeight = 19.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(formatSize(file.optDouble("size", 0.0)), color = Muted, fontSize = 12.sp)
                }
                if (going && i < index) Icon(Icons.Rounded.CheckCircle, null, tint = Color(0xFF22C55E))
                else if (going && i == index && phase != "done") CircularProgressIndicator(Modifier.size(20.dp), color = accent, strokeWidth = 2.dp)
            }
        }
    }
}

@Composable
private fun ReceiveForm() {
    val context = LocalContext.current
    var typed by remember { mutableStateOf("") }
    var scanFailed by remember { mutableStateOf(false) }
    NearCard {
        Icon(Icons.Rounded.QrCodeScanner, null, tint = accent, modifier = Modifier.size(62.dp))
        Text(stringResource(R.string.near_scan_text), color = Ink, fontSize = 15.sp, textAlign = TextAlign.Center)
        NearButton(stringResource(R.string.near_scan), Modifier.fillMaxWidth()) { NearSend.scan(context) { scanFailed = true } }
        if (scanFailed) Text(stringResource(R.string.near_no_scan), color = Color(0xFFF97316), fontSize = 13.sp, textAlign = TextAlign.Center)
    }
    NearCard {
        OutlinedTextField(
            value = typed,
            onValueChange = { text -> typed = text.uppercase().filter { it.isLetterOrDigit() }.take(16) },
            singleLine = true,
            visualTransformation = CodeDashes,
            label = { Text(stringResource(R.string.dev_other_code)) },
            modifier = Modifier.fillMaxWidth(),
        )
        NearButton(stringResource(R.string.near_receive), Modifier.fillMaxWidth(), enabled = typed.length == 16) { NearSend.receive(typed) }
    }
}

/** Réglages › De téléphone à téléphone. */
@Composable
fun NearSetup() {
    var choosing by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        if (Prefs.nearSend.value) Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            NearChoice(Icons.Rounded.ArrowUpward, stringResource(R.string.near_send), stringResource(R.string.near_send_text), Modifier.weight(1f)) { choosing = true }
            NearChoice(Icons.Rounded.ArrowDownward, stringResource(R.string.near_receive), stringResource(R.string.near_receive_text), Modifier.weight(1f)) { NearSend.receiveForm() }
        }
        if (Prefs.nearSend.value) {
            NearPhotos()
            NearAppsButton()
            // Relu à la fermeture de la fenêtre d'envoi : des applications viennent peut-être d'arriver.
            var inbox by remember { mutableStateOf("") }
            LaunchedEffect(Unit) { Engine.fire("transfer", JSONObject().put("do", "status")) { inbox = it.optString("apps_folder") } }
            if (inbox.isNotEmpty()) ReceivedApps(java.io.File(inbox), NearSend.shown)
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.near_title), color = Ink, fontSize = 16.sp, modifier = Modifier.weight(1f))
            Switch(checked = Prefs.nearSend.value, onCheckedChange = { Prefs.nearSend.value = it })
        }
        Text(stringResource(R.string.near_hint), color = Muted, fontSize = 12.5.sp, lineHeight = 17.sp)
    }
    if (choosing) NearChooser { choosing = false }
}

/** Photos et vidéos de la galerie. Le sélecteur d'Android ne montre à Cinevo que ce qui est coché : aucune autorisation. */
@Composable
private fun NearPhotos() {
    val context = LocalContext.current.applicationContext
    var total by remember { mutableStateOf(0) }
    var done by remember { mutableStateOf(0) }
    val picker = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.PickMultipleVisualMedia(100)) { picked ->
        if (picked.isNotEmpty()) {
            total = picked.size
            done = 0
            NearSend.offerPhotos(context, picked, { done = it }) { total = 0 }
        }
    }
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Surface2).clickable(enabled = total == 0) {
            picker.launch(androidx.activity.result.PickVisualMediaRequest(androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.ImageAndVideo))
        }.padding(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Rounded.PhotoLibrary, null, tint = accent, modifier = Modifier.size(34.dp))
        Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
            Text(stringResource(R.string.near_photos), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold)
            Text(if (total > 0) stringResource(R.string.near_photos_step, done, total) else stringResource(R.string.near_photos_text), color = Muted, fontSize = 13.sp, lineHeight = 17.sp)
        }
        if (total > 0) CircularProgressIndicator(Modifier.size(24.dp), color = accent, strokeWidth = 2.dp)
    }
    Text(stringResource(R.string.near_photos_note), color = Muted, fontSize = 12.5.sp, lineHeight = 17.sp)
}

@Composable
private fun NearChoice(icon: ImageVector, title: String, text: String, modifier: Modifier, onClick: () -> Unit) {
    Column(
        modifier.clip(RoundedCornerShape(20.dp)).background(Surface2).clickable(onClick = onClick).heightIn(min = 150.dp).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically), horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(Modifier.size(48.dp).clip(CircleShape).background(accent), contentAlignment = Alignment.Center) { Icon(icon, null, tint = Color.White) }
        Text(title, color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
        Text(text, color = Muted, fontSize = 12.sp, lineHeight = 16.sp, textAlign = TextAlign.Center)
    }
}

@Composable
private fun NearChooser(onClose: () -> Unit) {
    var search by remember { mutableStateOf("") }
    var chosen by remember { mutableStateOf(setOf<String>()) }
    val entries = remember(Engine.entries, search) {
        val find = Find(search)
        Engine.entries.filter { it.exists && !it.isFolder && find.hits(it.title) }
    }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.near_choose)) },
        text = {
            Column {
                OutlinedTextField(search, { search = it }, singleLine = true, modifier = Modifier.fillMaxWidth(), label = { Text(stringResource(R.string.kids_search)) })
                LazyColumn(Modifier.height(380.dp)) {
                    items(entries, key = { it.path }) { entry ->
                        Row(
                            Modifier.fillMaxWidth().clickable { chosen = if (entry.path in chosen) chosen - entry.path else chosen + entry.path }.padding(vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Thumb(entry.thumbnail, entry.path, modifier = Modifier.width(if (entry.isAudio) 44.dp else 70.dp).height(44.dp), audio = entry.isAudio)
                            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                Text(entry.title, maxLines = 2, overflow = TextOverflow.Ellipsis)
                                Text(formatSize(entry.filesize ?: 0.0), color = Muted, fontSize = 12.sp)
                            }
                            if (entry.path in chosen) Icon(Icons.Rounded.CheckCircle, null, tint = Color(0xFF22C55E))
                        }
                    }
                }
                val picked = Engine.entries.filter { it.path in chosen }
                if (picked.isNotEmpty()) Text(stringResource(R.string.near_total, picked.size, formatSize(picked.sumOf { it.filesize ?: 0.0 })), fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 8.dp))
            }
        },
        confirmButton = {
            TextButton(enabled = chosen.isNotEmpty(), onClick = {
                NearSend.offer(Engine.entries.filter { it.path in chosen })
                onClose()
            }) { Text(stringResource(R.string.near_send)) }
        },
        dismissButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.cancel)) } },
    )
}
