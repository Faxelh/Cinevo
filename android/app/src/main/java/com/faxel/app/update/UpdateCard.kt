package com.faxel.app.update

import android.content.Context
import android.text.format.DateUtils
import android.text.format.Formatter
import android.widget.Toast
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupProperties
import androidx.core.graphics.drawable.toBitmap
import com.faxel.app.R
import com.faxel.app.ui.Bg
import com.faxel.app.ui.Ink
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Catégorie d'un changement, d'après son texte français. */
enum class ChangeKind(val color: Color, val icon: ImageVector) {
    New(Color(0xFF8B5CF6), Icons.Filled.AutoAwesome),
    Fix(Color(0xFF10B981), Icons.Filled.Build),
    Perf(Color(0xFFF59E0B), Icons.Filled.Bolt);

    @Composable
    fun title(): String = stringResource(
        when (this) {
            New -> R.string.upd_kind_new
            Fix -> R.string.upd_kind_fix
            Perf -> R.string.upd_kind_perf
        },
    )

    @Composable
    fun count(n: Int): String = if (n == 1) {
        stringResource(
            when (this) {
                New -> R.string.upd_one_new
                Fix -> R.string.upd_one_fix
                Perf -> R.string.upd_one_perf
            },
        )
    } else {
        stringResource(
            when (this) {
                New -> R.string.upd_many_new
                Fix -> R.string.upd_many_fix
                Perf -> R.string.upd_many_perf
            },
            n,
        )
    }

    companion object {
        private val FIX = Regex(
            "corrig|bug|plant|crash|répar|réglé|erreur|échou|figé|écran noir|bloqu|ne s'ouvr|disparai|n'appara|ne marchait|ne fonctionn",
            RegexOption.IGNORE_CASE,
        )
        private val PERF = Regex("rapide|fluide|perform|batterie|chauff|mémoire|lenteur|plus léger|économ", RegexOption.IGNORE_CASE)

        fun of(french: String): ChangeKind = when {
            FIX.containsMatchIn(french) -> Fix
            PERF.containsMatchIn(french) -> Perf
            else -> New
        }
    }
}

/** Lignes de plusieurs mises à jour, par catégorie et sans doublons. */
fun groupChanges(entries: List<ChangeEntry>): Map<ChangeKind, List<String>> {
    val groups = linkedMapOf<ChangeKind, MutableList<String>>()
    val seen = HashSet<String>()
    entries.forEach { entry ->
        entry.lines.forEachIndexed { index, line ->
            if (seen.add(line)) {
                val kind = entry.kinds.getOrNull(index) ?: ChangeKind.New
                groups.getOrPut(kind) { mutableListOf() }.add(line)
            }
        }
    }
    return groups
}

private val Violet = Color(0xFF6D28D9)

/** En-tête dégradé : icône de l'app, badge, titre, sous-titre. */
@Composable
fun UpdateHero(badge: String, title: String, subtitle: String) {
    val context = LocalContext.current
    val primary = MaterialTheme.colorScheme.primary
    val icon = remember {
        runCatching { context.packageManager.getApplicationIcon(context.packageName).toBitmap(192, 192).asImageBitmap() }.getOrNull()
    }
    Box(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp))
            .background(Brush.linearGradient(listOf(primary, Violet))),
    ) {
        // Cercles décoratifs : ils ne changent pas la taille de l'en-tête.
        Box(Modifier.matchParentSize(), contentAlignment = Alignment.TopEnd) {
            Box(Modifier.requiredSize(220.dp).offset(x = 70.dp, y = (-80).dp).clip(CircleShape).background(Color.White.copy(alpha = 0.09f)))
            Box(Modifier.requiredSize(120.dp).offset(x = 40.dp, y = 70.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.09f)))
        }
        Row(Modifier.padding(horizontal = 18.dp, vertical = 22.dp), verticalAlignment = Alignment.CenterVertically) {
            if (icon != null) {
                Image(icon, null, Modifier.size(64.dp).shadow(8.dp, RoundedCornerShape(16.dp)).clip(RoundedCornerShape(16.dp)))
                Spacer(Modifier.width(16.dp))
            }
            Column {
                Text(
                    badge.uppercase(), color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold,
                    modifier = Modifier.clip(CircleShape).background(Color.White.copy(alpha = 0.22f))
                        .padding(horizontal = 9.dp, vertical = 3.dp),
                )
                Spacer(Modifier.height(5.dp))
                // Interligne donné : sans lui, un titre sur deux lignes se chevauchait avec le texte du dessous.
                Text(title, color = Color.White, fontSize = 22.sp, lineHeight = 27.sp, fontWeight = FontWeight.Black, maxLines = 2)
                Spacer(Modifier.height(3.dp))
                Text(subtitle, color = Color.White.copy(alpha = 0.88f), fontSize = 13.sp, lineHeight = 18.sp)
            }
        }
    }
}

/** Pastilles « 5 nouveautés · 2 correctifs » : elles passent à la ligne au lieu d'être coupées. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ChangeChips(groups: Map<ChangeKind, List<String>>, extra: String? = null) {
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        ChangeKind.entries.forEach { kind ->
            val lines = groups[kind].orEmpty()
            if (lines.isNotEmpty()) {
                Row(
                    Modifier.clip(CircleShape).background(kind.color.copy(alpha = 0.15f)).padding(horizontal = 11.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(kind.icon, null, tint = kind.color, modifier = Modifier.size(15.dp))
                    Spacer(Modifier.width(5.dp))
                    Text(kind.count(lines.size), color = kind.color, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
        if (extra != null) {
            Text(
                extra, color = Color.Gray, fontSize = 13.sp,
                modifier = Modifier.clip(CircleShape).background(Color.Gray.copy(alpha = 0.15f)).padding(horizontal = 11.dp, vertical = 6.dp),
            )
        }
    }
}

/** Changements par catégorie, avec « Tout voir ». */
@Composable
fun ChangeHighlights(groups: Map<ChangeKind, List<String>>, collapsed: Int = 4) {
    var expanded by remember { mutableStateOf(setOf<ChangeKind>()) }
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        ChangeKind.entries.forEach { kind ->
            val lines = groups[kind].orEmpty()
            if (lines.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(kind.icon, null, tint = kind.color, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(8.dp))
                        Text(kind.title(), color = kind.color, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                    }
                    val shown = if (kind in expanded) lines else lines.take(collapsed)
                    shown.forEach { line ->
                        Row(verticalAlignment = Alignment.Top) {
                            Box(Modifier.padding(top = 7.dp).size(7.dp).clip(CircleShape).background(kind.color))
                            Spacer(Modifier.width(10.dp))
                            Text(line, color = Ink, fontSize = 15.sp)
                        }
                    }
                    if (lines.size > collapsed && kind !in expanded) {
                        Text(
                            stringResource(R.string.upd_see_all, lines.size), color = kind.color,
                            fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                            modifier = Modifier.clickable { expanded = expanded + kind }.padding(vertical = 4.dp),
                        )
                    }
                }
            }
        }
    }
}

@Composable
fun PrimaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    val primary = MaterialTheme.colorScheme.primary
    Box(
        modifier.clip(RoundedCornerShape(16.dp))
            .background(if (enabled) primary else primary.copy(alpha = 0.4f))
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 22.dp, vertical = 14.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(text, color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.Bold)
    }
}

private fun details(context: Context, version: NewVersion): String {
    val parts = mutableListOf<String>()
    if (version.published > 0) {
        val ago = DateUtils.getRelativeTimeSpanString(version.published, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS)
        // « publiée il y a 3 minutes » : Android renvoie « Il y a » avec une majuscule.
        parts += context.getString(R.string.upd_published, ago.toString().replaceFirstChar { it.lowercase() })
    }
    if (version.size > 0) parts += Formatter.formatShortFileSize(context, version.size)
    return parts.joinToString(" · ")
}

/**
 * Carte « Nouvelle version » : ce qui change, quand, combien, puis
 * « Mettre à jour », « Plus tard » (demain, avec une pastille) ou « Ignorer cette version ».
 */
@Composable
fun UpdateDialog(version: NewVersion, close: (ignore: Boolean) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var news by remember { mutableStateOf<List<ChangeEntry>>(emptyList()) }
    LaunchedEffect(version.number) {
        news = Changelog.pending(context, Changelog.remote())
    }
    val groups = remember(news) { groupChanges(news) }
    val later = { if (!Updater.downloading) { Updater.snooze(context); close(false) } }
    Dialog(onDismissRequest = later, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = Bg) {
            Column(Modifier.fillMaxSize()) {
                LazyColumn(Modifier.weight(1f).padding(horizontal = 18.dp)) {
                    item {
                        Spacer(Modifier.height(18.dp))
                        val subtitle = listOf(
                            context.getString(R.string.upd_you_have, Updater.currentVersion),
                            details(context, version),
                        ).filter { it.isNotBlank() }.joinToString(" · ")
                        UpdateHero(stringResource(R.string.upd_new_badge), AppName.get(context) + " " + version.version, subtitle)
                        Spacer(Modifier.height(14.dp))
                        ChangeChips(
                            groups,
                            extra = if (news.size > 1) stringResource(R.string.upd_behind, news.size) else null,
                        )
                        Spacer(Modifier.height(16.dp))
                        if (groups.isEmpty()) {
                            Text(stringResource(R.string.upd_generic), color = Color.Gray, fontSize = 15.sp)
                        } else {
                            ChangeHighlights(groups)
                        }
                        Spacer(Modifier.height(16.dp))
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Filled.Lock, null, tint = Color.Gray, modifier = Modifier.size(15.dp))
                            Spacer(Modifier.width(6.dp))
                            Text(stringResource(R.string.upd_kept), color = Color.Gray, fontSize = 13.sp)
                        }
                        Spacer(Modifier.height(16.dp))
                    }
                }
                Column(Modifier.fillMaxWidth().background(Ink.copy(alpha = 0.04f)).padding(horizontal = 18.dp, vertical = 12.dp)) {
                    if (Updater.downloading) {
                        LinearProgressIndicator(progress = { Updater.progress }, modifier = Modifier.fillMaxWidth().clip(CircleShape))
                        Spacer(Modifier.height(6.dp))
                        val done = (Updater.progress * version.size).toLong()
                        Text(
                            if (version.size > 0) {
                                stringResource(
                                    R.string.upd_progress,
                                    Formatter.formatShortFileSize(context, done),
                                    Formatter.formatShortFileSize(context, version.size),
                                )
                            } else {
                                "${(Updater.progress * 100).toInt()} %"
                            },
                            color = Color.Gray, fontSize = 13.sp,
                        )
                        Spacer(Modifier.height(8.dp))
                    }
                    PrimaryButton(
                        stringResource(R.string.upd_now), Modifier.fillMaxWidth(), enabled = !Updater.downloading,
                    ) {
                        scope.launch {
                            val ok = Updater.install(context, version)
                            when {
                                ok -> close(false)
                                Updater.lastError != null ->
                                    Toast.makeText(context, Updater.problem ?: context.getString(R.string.upd_error), Toast.LENGTH_LONG).show()
                                else -> Toast.makeText(context, context.getString(R.string.upd_allow), Toast.LENGTH_LONG).show()
                            }
                        }
                    }
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        TextButton(enabled = !Updater.downloading, onClick = { close(true) }) {
                            Text(stringResource(R.string.upd_skip), color = Color.Gray)
                        }
                        Spacer(Modifier.weight(1f))
                        TextButton(enabled = !Updater.downloading, onClick = later) {
                            Text(stringResource(R.string.upd_later), fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            }
        }
    }
}

/** Pastille « Cinevo 26.12.40 est prête › » en haut de l'écran, quelques secondes. */
@Composable
fun UpdatePill(version: NewVersion, onOpen: () -> Unit) {
    val context = LocalContext.current
    var visible by remember { mutableStateOf(false) }
    LaunchedEffect(version.number) {
        delay(1500)
        visible = true
        delay(9000)
        visible = false
    }
    val primary = MaterialTheme.colorScheme.primary
    Popup(alignment = Alignment.TopCenter, properties = PopupProperties(focusable = false)) {
        AnimatedVisibility(
            visible = visible,
            enter = slideInVertically { -it } + fadeIn(),
            exit = slideOutVertically { -it } + fadeOut(),
        ) {
            Row(
                Modifier.statusBarsPadding().padding(top = 6.dp)
                    .shadow(10.dp, CircleShape)
                    .clip(CircleShape)
                    .background(Brush.horizontalGradient(listOf(primary, Violet)))
                    .clickable {
                        visible = false
                        onOpen()
                    }
                    .padding(horizontal = 15.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Filled.Download, null, tint = Color.White, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(8.dp))
                Text(
                    stringResource(R.string.upd_pill, AppName.get(context), version.version),
                    color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1,
                )
                Icon(Icons.Filled.ChevronRight, null, tint = Color.White, modifier = Modifier.size(18.dp))
            }
        }
    }
}
