package com.faxel.app.ui

import android.app.Activity
import android.content.Context
import android.os.Build
import android.view.WindowManager
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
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
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.data.Entry
import com.faxel.app.data.Find
import com.faxel.app.data.KidsSpace
import com.faxel.app.data.Prefs
import com.faxel.app.engine.Engine
import org.json.JSONArray
import org.json.JSONObject

/** De téléphone à téléphone : envoi en Wi-Fi local, QR code à usage unique, accord du destinataire. Le moteur (transfer.py) fait tout. */
object NearSend {
    var shown by mutableStateOf(false)
    var state by mutableStateOf<JSONObject?>(null)
        private set
    private var refreshed = false

    fun open() {
        state = null
        refreshed = false
        shown = true
    }

    fun offer(entries: List<Entry>) {
        open()
        send("offer") { put("paths", JSONArray(entries.filter { it.exists && !it.isFolder }.map { it.path })) }
    }

    /** Code tapé, ou lien `faxel://recevoir?…` du QR code. */
    fun receive(code: String) {
        if (!Prefs.nearSend.value || KidsSpace.active) return
        open()
        send("receive") { put("code", code) }
    }

    fun reply(accept: Boolean) = send("reply") { put("accept", accept) }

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
    Canvas(Modifier.size(240.dp)) {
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
    val peer = state?.optString("peer").orEmpty()
    val files = state?.optJSONArray("files")
    val total = state?.optDouble("total") ?: 0.0
    val done = state?.optDouble("done") ?: 0.0
    AlertDialog(
        onDismissRequest = { if (phase !in listOf("sending", "receiving", "waiting", "asked")) NearSend.close() },
        title = { Text(stringResource(R.string.near_title)) },
        text = {
            Column(Modifier.heightIn(max = 520.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                when (phase) {
                    "waiting" -> {
                        state?.optJSONArray("qr")?.let { QrCode(it) }
                        Text(state?.optString("code").orEmpty(), fontSize = 18.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                        Text(stringResource(R.string.near_show), fontSize = 13.sp)
                    }
                    "asked" -> Text(stringResource(R.string.near_asked, peer))
                    "looking" -> Text(stringResource(R.string.near_looking))
                    "asking" -> Text(stringResource(R.string.near_ask, peer, files?.length() ?: 0, formatSize(total)), fontWeight = FontWeight.Bold)
                    "sending", "receiving" -> {
                        Text(stringResource(if (phase == "sending") R.string.near_sending else R.string.near_receiving, peer), fontWeight = FontWeight.Bold)
                        LinearProgressIndicator(progress = { if (total > 0) (done / total).toFloat() else 0f }, modifier = Modifier.fillMaxWidth())
                        Text(formatSize(done) + " / " + formatSize(total), fontSize = 13.sp)
                        Text(stringResource(R.string.near_keep_open), fontSize = 13.sp)
                    }
                    "done" -> {
                        val count = state?.optInt("count") ?: 0
                        Text(if (count > 0) stringResource(R.string.near_received, count) else stringResource(R.string.near_sent), color = Color(0xFF22C55E))
                    }
                    "refused" -> Text(stringResource(R.string.near_refused), color = Color(0xFFF97316))
                    else -> ReceiveForm(state?.optString("failure").orEmpty())
                }
                if (phase == "waiting" || phase == "asking") {
                    for (i in 0 until (files?.length() ?: 0)) {
                        Text("• " + files!!.getJSONObject(i).optString("title"), fontSize = 13.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.fillMaxWidth())
                    }
                }
            }
        },
        confirmButton = {
            if (phase == "asking") TextButton(onClick = { NearSend.reply(true) }) { Text(stringResource(R.string.near_accept)) }
            else TextButton(onClick = { NearSend.close() }) {
                Text(stringResource(if (phase in listOf("done", "failed", "refused", "idle", "")) R.string.close else R.string.cancel))
            }
        },
        dismissButton = if (phase == "asking") { { TextButton(onClick = { NearSend.reply(false) }) { Text(stringResource(R.string.near_refuse)) } } } else null,
    )
}

@Composable
private fun ReceiveForm(failure: String) {
    val context = LocalContext.current
    var typed by remember { mutableStateOf("") }
    var scanFailed by remember { mutableStateOf(false) }
    if (failure.isNotEmpty()) {
        Text(
            stringResource(when (failure) {
                "code" -> R.string.near_bad
                "introuvable" -> R.string.near_missing
                "place" -> R.string.near_room
                "délai" -> R.string.near_late
                else -> R.string.near_cut
            }),
            color = Color(0xFFF97316), fontSize = 13.sp,
        )
    }
    TextButton(onClick = { NearSend.scan(context) { scanFailed = true } }) { Text(stringResource(R.string.near_scan), fontWeight = FontWeight.Bold) }
    if (scanFailed) Text(stringResource(R.string.near_no_scan), color = Color(0xFFF97316), fontSize = 13.sp)
    OutlinedTextField(
        value = typed,
        onValueChange = { text -> typed = text.uppercase().filter { it.isLetterOrDigit() }.take(16) },
        singleLine = true,
        visualTransformation = CodeDashes,
        label = { Text(stringResource(R.string.dev_other_code)) },
        modifier = Modifier.fillMaxWidth(),
    )
    TextButton(onClick = { NearSend.receive(typed) }, enabled = typed.length == 16) { Text(stringResource(R.string.near_receive)) }
}

/** Réglages › De téléphone à téléphone. */
@Composable
fun NearSetup() {
    var choosing by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().padding(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.near_title), color = Ink, fontSize = 16.sp, modifier = Modifier.weight(1f))
            Switch(checked = Prefs.nearSend.value, onCheckedChange = { Prefs.nearSend.value = it })
        }
        if (Prefs.nearSend.value) {
            TextButton(onClick = { choosing = true }) { Text(stringResource(R.string.near_choose), fontWeight = FontWeight.Bold) }
            TextButton(onClick = { NearSend.open() }) { Text(stringResource(R.string.near_receive), fontWeight = FontWeight.Bold) }
        }
        Text(stringResource(R.string.near_hint), color = Muted, fontSize = 12.5.sp, lineHeight = 17.sp)
    }
    if (choosing) NearChooser { choosing = false }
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
                            Text(entry.title, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                            if (entry.path in chosen) Icon(Icons.Rounded.CheckCircle, null, tint = Color(0xFF22C55E))
                        }
                    }
                }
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
