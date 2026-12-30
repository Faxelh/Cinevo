package com.faxel.app.ui

import android.widget.Toast
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Switch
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.engine.Engine
import org.json.JSONArray
import org.json.JSONObject

/** Corbeille de 30 jours : un fichier supprimé se récupère, la place occupée est affichée. */
@Composable
fun TrashSetup() {
    val context = LocalContext.current
    var state by remember { mutableStateOf<JSONObject?>(null) }
    // Identifiant à effacer pour de bon ; vide : toute la corbeille.
    var erasing by remember { mutableStateOf<String?>(null) }
    fun send(what: String, id: String? = null, on: Boolean? = null) {
        val values = JSONObject().put("do", what)
        id?.let { values.put("ids", JSONArray().put(it)) }
        on?.let { values.put("on", it) }
        Engine.fire("trash", values) {
            if (!it.optBoolean("ok")) Toast.makeText(context, context.getString(R.string.tr_failed), Toast.LENGTH_LONG).show()
            if (it.has("items")) state = it
            if (what == "restore") Engine.refreshLibrary(force = true)
        }
    }
    LaunchedEffect(Unit) { send("list") }
    val now = state
    Column(Modifier.fillMaxWidth().padding(16.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.tr_keep), color = Ink, fontSize = 16.sp, modifier = Modifier.weight(1f))
            Switch(checked = now?.optBoolean("on") != false, enabled = now != null, onCheckedChange = { send("turn", on = it) })
        }
        if (now != null) Text(stringResource(R.string.tr_size, formatSize(now.optDouble("size"))), color = Ink, modifier = Modifier.padding(top = 6.dp))
        Text(stringResource(R.string.tr_hint), color = Muted, fontSize = 12.5.sp, modifier = Modifier.padding(vertical = 6.dp))
        val items = now?.optJSONArray("items")
        for (i in 0 until (items?.length() ?: 0)) {
            val item = items!!.getJSONObject(i)
            Column(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
                Text(item.optString("title"), color = Ink, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(R.string.tr_days, item.optInt("days")) + " · " + formatSize(item.optDouble("size")), color = Muted, fontSize = 12.5.sp, modifier = Modifier.weight(1f))
                    TextButton(onClick = { send("restore", item.optString("id")) }) { Text(stringResource(R.string.tr_restore)) }
                    TextButton(onClick = { erasing = item.optString("id") }) { Text(stringResource(R.string.tr_erase), color = Color(0xFFFF6B6B)) }
                }
            }
        }
        if (items != null && items.length() == 0) Text(stringResource(R.string.tr_empty), color = Muted)
        if (items != null && items.length() > 0) {
            TextButton(onClick = { erasing = "" }) { Text(stringResource(R.string.tr_empty_now), color = Color(0xFFFF6B6B)) }
        }
    }
    erasing?.let { id ->
        AlertDialog(
            onDismissRequest = { erasing = null },
            title = { Text(stringResource(if (id.isEmpty()) R.string.tr_ask_all else R.string.tr_ask_one)) },
            confirmButton = {
                TextButton(onClick = { if (id.isEmpty()) send("empty") else send("erase", id); erasing = null }) { Text(stringResource(R.string.tr_erase), color = Color(0xFFFF6B6B)) }
            },
            dismissButton = { TextButton(onClick = { erasing = null }) { Text(stringResource(R.string.cancel)) } },
        )
    }
}
