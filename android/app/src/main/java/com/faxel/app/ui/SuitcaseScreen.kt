package com.faxel.app.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.data.Entry
import com.faxel.app.data.SeriesStore
import com.faxel.app.engine.Engine
import com.faxel.app.playback.VideoState
import org.json.JSONArray
import org.json.JSONObject

/** Valise de voyage : une sélection proposée pour la durée du trajet. Rien n'est téléchargé ni effacé sans accord. */
@Composable
fun SuitcaseSetup() {
    val context = LocalContext.current
    var minutes by remember { mutableStateOf(180) }
    var plan by remember { mutableStateOf<JSONObject?>(null) }
    var chosen by remember { mutableStateOf(setOf<String>()) }
    var jobs by remember { mutableStateOf(setOf<String>()) }
    var sizes by remember { mutableStateOf(mapOf<String, Pair<Double, Double>>()) }
    var looking by remember { mutableStateOf(false) }
    var done by remember { mutableStateOf("") }
    val videos = remember(Engine.entries) { Engine.entries.filter { it.exists && it.isVideo } }
    fun position(entry: Entry) = VideoState.savedPosition(entry.path) / 1000.0
    fun left(entry: Entry): Double { val length = entry.duration ?: 0.0; return if (position(entry) < length) length - position(entry) else length }
    fun described(list: List<Entry>) = JSONArray().apply {
        list.forEach {
            put(JSONObject().put("path", it.path).put("title", it.title).put("thumbnail", it.thumbnail ?: "").put("duration", it.duration ?: 0.0)
                .put("position", position(it)).put("watched", SeriesStore.watched.contains(it.path)))
        }
    }
    fun strings(list: JSONArray?) = (0 until (list?.length() ?: 0)).map { list!!.optString(it) }.toSet()
    val total = videos.filter { it.path in chosen }.sumOf { left(it) } + jobs.sumOf { sizes[it]?.first ?: 0.0 }

    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(stringResource(R.string.bag_length), color = Muted, fontSize = 13.sp)
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf(30, 60, 120, 180, 240, 360, 480, 720).forEach { Chip(if (it < 60) "$it min" else "${it / 60} h", minutes == it) { minutes = it } }
        }
        TextButton(onClick = {
            done = ""
            Engine.fire("suitcase", JSONObject().put("do", "plan").put("minutes", minutes).put("videos", described(videos))) {
                chosen = strings(it.optJSONArray("chosen"))
                jobs = emptySet()
                sizes = emptyMap()
                plan = it
            }
        }) { Text(stringResource(R.string.bag_prepare), fontWeight = FontWeight.Bold) }
        Text(stringResource(R.string.bag_promise), color = Muted, fontSize = 12.5.sp)
        val now = plan
        if (now != null) {
            Text(stringResource(R.string.bag_chosen, formatTime(total), formatTime(minutes * 60.0)), fontWeight = FontWeight.Bold,
                color = if (total >= minutes * 60) Color(0xFF22C55E) else Color(0xFFF97316))
            Text(stringResource(R.string.bag_free, formatSize(now.optDouble("free"))), color = Muted, fontSize = 13.sp)
            Text(stringResource(R.string.bag_here), color = Ink, fontWeight = FontWeight.SemiBold)
            videos.sortedBy { if (it.path in chosen) 0 else 1 }.take(60).forEach { entry ->
                Line(entry.title, formatTime(left(entry)), entry.path in chosen) { chosen = if (entry.path in chosen) chosen - entry.path else chosen + entry.path }
            }
            val waiting = now.optJSONArray("waiting")
            if (waiting != null && waiting.length() > 0) {
                Text(stringResource(R.string.bag_later), color = Ink, fontWeight = FontWeight.SemiBold)
                val all = (0 until waiting.length()).map { waiting.getJSONObject(it) }
                all.forEach { item ->
                    val id = item.optString("id")
                    val known = sizes[id]
                    val detail = when {
                        known == null -> ""
                        known.second > 0 -> formatTime(known.first) + " · " + formatSize(known.second)
                        else -> stringResource(R.string.bag_unknown)
                    }
                    Line(item.optString("title"), detail, id in jobs) { jobs = if (id in jobs) jobs - id else jobs + id }
                }
                // Lit seulement les pages des vidéos (quelques Ko), sans rien télécharger.
                if (sizes.isEmpty()) TextButton(enabled = !looking, onClick = {
                    looking = true
                    val ids = JSONArray().apply { all.forEach { put(it.optString("id")) } }
                    Engine.fire("suitcase", JSONObject().put("do", "look").put("jobs", ids).put("missing", maxOf(0.0, minutes * 60 - total))) { result ->
                        looking = false
                        val found = result.optJSONArray("found") ?: JSONArray()
                        sizes = (0 until found.length()).map { found.getJSONObject(it) }.associate { it.optString("id") to (it.optDouble("duration", 0.0) to it.optDouble("size", 0.0)) }
                        jobs = strings(result.optJSONArray("chosen"))
                    }
                }) { Text(if (looking) "…" else stringResource(R.string.bag_look)) }
            }
            TextButton(enabled = chosen.isNotEmpty() || jobs.isNotEmpty(), onClick = {
                val values = JSONObject().put("do", "pack").put("name", context.getString(R.string.bag_name)).put("videos", described(videos.filter { it.path in chosen }))
                    .put("jobs", JSONArray().apply { jobs.forEach { put(it) } })
                Engine.fire("suitcase", values) {
                    done = context.getString(R.string.bag_done, it.optInt("added"))
                    plan = null
                    Engine.refreshLibrary()
                }
            }) { Text(if (jobs.isEmpty()) stringResource(R.string.bag_pack) else stringResource(R.string.bag_pack_jobs, jobs.size), fontWeight = FontWeight.Bold) }
        }
        if (done.isNotEmpty()) Text(done, color = Color(0xFF22C55E))
    }
}

@Composable
private fun Line(title: String, detail: String, on: Boolean, onToggle: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onToggle), verticalAlignment = Alignment.CenterVertically) {
        Checkbox(on, { onToggle() })
        Column(Modifier.weight(1f)) {
            Text(title, color = Ink, fontSize = 15.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (detail.isNotEmpty()) Text(detail, color = Muted, fontSize = 12.sp)
        }
    }
}
