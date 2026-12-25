package com.faxel.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.data.Entry
import com.faxel.app.data.SeriesStore
import com.faxel.app.data.str
import com.faxel.app.engine.Engine

private fun sizeText(bytes: Double): String =
    if (bytes >= 1e9) "%.1f Go".format(bytes / 1e9) else "%.0f Mo".format(bytes / 1e6)

/**
 * Nettoyage intelligent : vidéos déjà vues, copies en double et fichiers vides, avec la place
 * gagnée. Rien n'est coché d'avance, et une confirmation est demandée avant d'effacer.
 */
@Composable
fun CleanupDialog(onClose: () -> Unit) {
    val all = remember(Engine.entries) { Engine.entries.filter { it.exists && !it.isFolder } }
    val duplicates = remember(all) {
        all.filter { it.isVideo }
            .groupBy { it.title.lowercase().trim() + "|" + ((it.filesize ?: 0.0) / 1024).toLong() }
            .values.filter { it.size > 1 }
            .flatMap { group -> group.sortedBy { it.added }.drop(1) }
    }
    val watched = remember(all, SeriesStore.watched) {
        all.filter { it.isVideo && it.path in SeriesStore.watched }.sortedByDescending { it.filesize ?: 0.0 }
    }
    val broken = remember(all) { all.filter { (it.filesize ?: 0.0) in 1.0..20_000.0 } }
    var chosen by remember { mutableStateOf(setOf<String>()) }
    var confirm by remember { mutableStateOf(false) }
    val selected = (duplicates + watched + broken).distinctBy { it.path }.filter { it.path in chosen }
    val gain = selected.sumOf { it.filesize ?: 0.0 }

    @Composable
    fun section(title: String, list: List<Entry>) {
        if (list.isEmpty()) return
        Text(title, fontWeight = FontWeight.Bold, fontSize = 14.sp)
        list.take(40).forEach { entry ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Checkbox(checked = entry.path in chosen, onCheckedChange = {
                    chosen = if (it) chosen + entry.path else chosen - entry.path
                })
                Column(Modifier.weight(1f)) {
                    Text(entry.title, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(sizeText(entry.filesize ?: 0.0), fontSize = 11.sp, color = Ink.copy(alpha = 0.6f))
                }
            }
        }
    }

    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(str(R.string.cl_title)) },
        text = {
            Column(Modifier.heightIn(max = 480.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                if (duplicates.isEmpty() && watched.isEmpty() && broken.isEmpty()) {
                    Text(str(R.string.cl_clean), fontSize = 13.sp)
                }
                section(str(R.string.cl_watched), watched)
                section(str(R.string.cl_duplicates), duplicates)
                section(str(R.string.cl_broken), broken)
                if (selected.isNotEmpty()) {
                    Text(str(R.string.cl_gain, sizeText(gain)), color = accent, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                }
            }
        },
        confirmButton = {
            TextButton(enabled = selected.isNotEmpty(), onClick = { confirm = true }) {
                Text(str(R.string.cl_delete, selected.size), color = Color(0xFFFF7373))
            }
        },
        dismissButton = { TextButton(onClick = onClose) { Text(str(R.string.ai_close)) } },
    )
    if (confirm) {
        AlertDialog(
            onDismissRequest = { confirm = false },
            title = { Text(str(R.string.cl_confirm_title)) },
            text = { Text(str(R.string.cl_confirm, selected.size, sizeText(gain))) },
            confirmButton = {
                TextButton(onClick = {
                    selected.forEach { Engine.delete(it) }
                    chosen = emptySet()
                    confirm = false
                }) { Text(str(R.string.cl_delete, selected.size), color = Color(0xFFFF7373)) }
            },
            dismissButton = { TextButton(onClick = { confirm = false }) { Text(str(R.string.ai_close)) } },
        )
    }
}
