package com.faxel.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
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
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.engine.Engine
import org.json.JSONObject

private val Good = Color(0xFF22C55E)
private val Worry = Color(0xFFF97316)

/** Réglages › Aide › Bilan de santé. Le moteur regarde (checkup.py), cette page le dit. */
@Composable
fun CheckupContent() {
    var answer by remember { mutableStateOf<JSONObject?>(null) }
    var looking by remember { mutableStateOf(true) }

    fun look(fix: Boolean) {
        looking = true
        Engine.fire("checkup", JSONObject().put("fix", fix)) {
            answer = it
            looking = false
        }
    }
    LaunchedEffect(Unit) { look(false) }
    val list = answer?.optJSONArray("points")
    val points = List(list?.length() ?: 0) { list!!.getJSONObject(it) }
    val worries = points.count { it.optString("level") != "ok" }
    val leftovers = points.firstOrNull { it.optString("key") == "leftovers" && it.optString("level") != "ok" }?.optDouble("size") ?: 0.0
    val freed = answer?.optDouble("freed", 0.0) ?: 0.0

    SettingsCard {
        Row(Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
            if (looking) CircularProgressIndicator(Modifier.size(34.dp), color = accent)
            else Icon(if (worries == 0) Icons.Rounded.CheckCircle else Icons.Rounded.Warning, null, tint = if (worries == 0) Good else Worry, modifier = Modifier.size(38.dp))
            Column(Modifier.padding(start = 14.dp)) {
                Text(
                    when {
                        looking -> stringResource(R.string.chk_looking)
                        worries == 0 -> stringResource(R.string.chk_good)
                        else -> stringResource(R.string.chk_worries, worries)
                    }, color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold,
                )
                if (freed > 0) Text(stringResource(R.string.chk_freed, formatSize(freed)), color = Muted, fontSize = 13.sp)
            }
        }
    }
    SettingsCard {
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            points.forEach { point ->
                val level = point.optString("level")
                Row {
                    Icon(if (level == "ok") Icons.Rounded.CheckCircle else Icons.Rounded.Warning, null,
                        tint = if (level == "ok") Good else if (level == "bad") Color(0xFFEF4444) else Worry, modifier = Modifier.size(22.dp))
                    Text(sentence(point.optString("key"), level == "ok", point.optInt("count"), formatSize(point.optDouble("size", 0.0))),
                        color = Ink, fontSize = 15.sp, lineHeight = 20.sp, modifier = Modifier.padding(start = 12.dp))
                }
            }
        }
    }
    Column(Modifier.fillMaxWidth().padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        if (leftovers > 0) Button(enabled = !looking, onClick = { look(true) }) { Text(stringResource(R.string.chk_clean, formatSize(leftovers))) }
        TextButton(enabled = !looking, onClick = { look(false) }) { Text(stringResource(R.string.chk_again)) }
    }
}

@Composable
private fun sentence(key: String, good: Boolean, count: Int, size: String): String = when (key) {
    "storage" -> stringResource(if (good) R.string.chk_storage else R.string.chk_storage_low, size)
    "library" -> stringResource(if (good) R.string.chk_library else R.string.chk_library_missing, count)
    "empty" -> stringResource(R.string.chk_empty, count)
    "leftovers" -> if (good) stringResource(R.string.chk_left_none) else stringResource(R.string.chk_left, size)
    "queue" -> if (good) stringResource(R.string.chk_queue_none) else stringResource(R.string.chk_queue, count)
    "engine" -> stringResource(if (good) R.string.chk_engine else R.string.chk_engine_old, count)
    else -> stringResource(if (good) R.string.chk_copies else R.string.chk_copies_later)
}
