package com.faxel.app.update

import com.faxel.app.ui.Ink
import com.faxel.app.ui.Bg
import android.content.Context
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import com.faxel.app.data.Prefs
import com.faxel.app.ui.Muted
import com.faxel.app.ui.Surface1
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.faxel.app.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import java.net.HttpURLConnection
import java.net.URL
import java.text.DateFormat
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/** Une mise à jour de l'historique (HISTORIQUE.json du dépôt, aussi intégré à l'app). */
class ChangeEntry(
    val date: String,
    val title: String,
    val time: Long,
    val lines: List<String>,
    /** Catégorie de chaque ligne (Nouveautés / Correctifs / Plus rapide), d'après le texte français. */
    val kinds: List<ChangeKind> = emptyList(),
    /** Heure de mise en ligne de chaque ligne (0 : celle de la carte). */
    val times: List<Long> = emptyList(),
    /** Texte français de chaque ligne (pour comparer avec la version installée). */
    val keys: List<String> = emptyList(),
    /** Écran où se trouve chaque nouveauté (bouton « Essayer »), vide sinon. */
    val places: List<String> = emptyList(),
) {
    /** La même mise à jour, réduite aux lignes gardées. */
    fun keeping(keep: (index: Int) -> Boolean): ChangeEntry {
        val indices = lines.indices.filter(keep)
        return ChangeEntry(
            date, title, time, indices.map { lines[it] }, indices.mapNotNull { kinds.getOrNull(it) },
            indices.map { times.getOrElse(it) { 0L } }, indices.map { keys.getOrElse(it) { lines[it] } },
            indices.map { places.getOrElse(it) { "" } },
        )
    }
}

/**
 * Historique des nouveautés : intégré à l'app (tout ce qui est installé) et en ligne
 * (ce qu'apporte une nouvelle version, avant de l'installer).
 */
object Changelog {
    private var cache: List<ChangeEntry>? = null

    /**
     * Le texte dans la langue du téléphone, avec repli sur le français :
     * « texte » / « titre » en français, « en », « es », « de », « ru » pour les autres.
     */
    private fun localized(obj: org.json.JSONObject, key: String): String {
        // La langue vient d'abord du choix fait dans l'app (langue par application),
        // puis des ressources elles-mêmes : exactement la même que les autres textes.
        val lang = appLanguage()
        val suffix = if (key == "titre") "titre_" else ""
        val field = when (lang) {
            "en", "es", "de", "ru" -> if (key == "titre") suffix + lang else lang
            else -> null
        }
        if (field != null) {
            val value = obj.optString(field, "")
            if (value.isNotBlank()) return value
        }
        return obj.optString(key, "")
    }

    /** Code de langue réellement utilisé par l'app : choix dans l'app, sinon ressources. */
    private fun appLanguage(): String {
        val chosen = androidx.appcompat.app.AppCompatDelegate.getApplicationLocales()
        if (!chosen.isEmpty) {
            val tag = chosen.toLanguageTags().substringBefore('-')
            if (tag.isNotBlank()) return tag
        }
        return runCatching { com.faxel.app.data.Prefs.appContext.getString(com.faxel.app.R.string.lang_code) }
            .getOrDefault(Locale.getDefault().language)
    }

    /** Date de l'entrée ; accepte aussi « 2026-12-20T10:23 » (sans secondes ni Z, heure UTC). */
    private fun parseDate(date: String, format: SimpleDateFormat): Long {
        runCatching { format.parse(date)?.time }.getOrNull()?.let { return it }
        for (pattern in listOf("yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd")) {
            val other = SimpleDateFormat(pattern, Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }
            runCatching { other.parse(date.removeSuffix("Z"))?.time }.getOrNull()?.let { return it }
        }
        return 0L
    }

    private fun parse(text: String): List<ChangeEntry> {
        val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }
        val list = mutableListOf<ChangeEntry>()
        try {
            val array = JSONArray(text)
            for (i in 0 until array.length()) {
                val obj = array.getJSONObject(i)
                val date = obj.optString("date")
                val items = obj.optJSONArray("items") ?: continue
                val kept = (0 until items.length()).map { items.getJSONObject(it) }.filter { item ->
                    item.optString("plateforme", "").lowercase() !in setOf("ios", "windows") && localized(item, "texte").isNotBlank()
                }
                if (kept.isEmpty()) continue
                val time = parseDate(date, format)
                list += ChangeEntry(
                    date, localized(obj, "titre"), time,
                    kept.map { localized(it, "texte") },
                    kept.map { ChangeKind.of(it.optString("texte")) },
                    kept.map { item -> item.optString("date").takeIf { it.isNotBlank() }?.let { parseDate(it, format) } ?: 0L },
                    kept.map { it.optString("texte") },
                    kept.map { it.optString("ouvrir") },
                )
            }
        } catch (e: Exception) {
        }
        return list.sortedByDescending { it.time }
    }

    fun bundled(context: Context): List<ChangeEntry> {
        cache?.let { return it }
        val text = try {
            context.assets.open("historique.json").bufferedReader().use { it.readText() }
        } catch (e: Exception) {
            "[]"
        }
        return parse(text).also { cache = it }
    }

    suspend fun remote(): List<ChangeEntry> = withContext(Dispatchers.IO) {
        try {
            val c = URL("https://raw.githubusercontent.com/${Updater.REPO}/main/android/app/src/main/assets/historique.json").openConnection() as HttpURLConnection
            c.connectTimeout = 15_000
            c.readTimeout = 15_000
            c.useCaches = false
            if (c.responseCode != 200) return@withContext emptyList()
            parse(c.inputStream.bufferedReader().use { it.readText() })
        } catch (e: Exception) {
            emptyList()
        }
    }

    /** Les lignes mises en ligne après la compilation `build` (minutes depuis 1970), ligne par ligne. */
    fun since(build: Int, list: List<ChangeEntry>): List<ChangeEntry> = list.map { entry ->
        entry.keeping { i -> (entry.times.getOrElse(i) { 0L }.takeIf { it > 0 } ?: entry.time) > build * 60_000L }
    }.filter { it.lines.isNotEmpty() }

    /** Les vrais nouveaux points de la version en ligne : ceux qui ne sont pas dans l'app installée. */
    fun pending(context: Context, remote: List<ChangeEntry>): List<ChangeEntry> {
        val installed = bundled(context).flatMap { it.keys }.toHashSet()
        return remote.map { entry -> entry.keeping { i -> entry.keys.getOrElse(i) { entry.lines[i] } !in installed } }
            .filter { it.lines.isNotEmpty() }
    }

    /** Heure « hh:mm:ss » (heure du téléphone). */
    fun clock(time: Long): String = SimpleDateFormat("HH:mm:ss", Locale.US).format(Date(time))

    /** « 23 décembre 2026 · 20:44:12 ». */
    fun day(entry: ChangeEntry): String = day(entry.time)

    fun day(time: Long): String =
        DateFormat.getDateInstance(DateFormat.LONG, Locale.getDefault()).format(Date(time)) + " · " + clock(time)
}

/** « Essayer » : l'écran demandé, ouvert par la racine de l'app. */
object ChangeNavigator {
    /** accueil, bibliotheque, telecharger, navigateur ou reglages. */
    val places = setOf("accueil", "bibliotheque", "telecharger", "navigateur", "reglages")
    var request by mutableStateOf<String?>(null)
}

/** Une journée de l'historique : l'en-tête se touche pour l'ouvrir ou la refermer. */
@Composable
private fun ChangeDay(
    entry: ChangeEntry,
    shown: List<Int>,
    search: String,
    isNew: (Int) -> Boolean,
    expanded: Boolean,
    onToggle: () -> Unit,
    onTry: (String) -> Unit,
) {
    val primary = MaterialTheme.colorScheme.primary
    val turn by animateFloatAsState(if (expanded) 180f else 0f, label = "chevron")
    val locale = Locale.getDefault()
    Column(Modifier.fillMaxWidth().padding(vertical = 5.dp).clip(RoundedCornerShape(18.dp)).background(Surface1)) {
        Row(
            Modifier.fillMaxWidth().clickable(onClick = onToggle).padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            // Le jour, comme une page de calendrier.
            Column(
                Modifier.size(48.dp).clip(RoundedCornerShape(13.dp)).background(if (expanded) primary else primary.copy(alpha = 0.15f)),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
            ) {
                val tint = if (expanded) Color.White else primary
                Text(SimpleDateFormat("d", locale).format(Date(entry.time)), color = tint, fontSize = 19.sp, lineHeight = 21.sp, fontWeight = FontWeight.Black)
                Text(SimpleDateFormat("MMM", locale).format(Date(entry.time)), color = tint, fontSize = 10.sp, lineHeight = 12.sp, fontWeight = FontWeight.SemiBold)
            }
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(entry.title.ifBlank { Changelog.day(entry) }, color = Ink, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                Text(Changelog.day(entry), color = Muted, fontSize = 12.sp)
                Spacer(Modifier.height(3.dp))
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    ChangeKind.entries.forEach { kind ->
                        val count = shown.count { (entry.kinds.getOrNull(it) ?: ChangeKind.New) == kind }
                        if (count > 0) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(kind.icon, kind.count(count), tint = kind.color, modifier = Modifier.size(13.dp))
                                Spacer(Modifier.width(3.dp))
                                Text("$count", color = kind.color, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                            }
                        }
                    }
                    if (shown.any(isNew)) {
                        Text(
                            stringResource(R.string.changelog_new), color = Color.White, fontSize = 10.sp, fontWeight = FontWeight.Bold,
                            modifier = Modifier.clip(CircleShape).background(Color(0xFFE5484D)).padding(horizontal = 7.dp, vertical = 1.dp),
                        )
                    }
                }
            }
            Icon(Icons.Filled.KeyboardArrowDown, null, tint = Muted, modifier = Modifier.rotate(turn))
        }
        AnimatedVisibility(expanded, enter = expandVertically() + fadeIn(), exit = shrinkVertically() + fadeOut()) {
            Column(Modifier.padding(start = 14.dp, end = 14.dp, bottom = 12.dp)) {
                shown.forEach { index -> ChangeLine(entry, index, search, isNew(index), onTry) }
            }
        }
    }
}

/** Un point de l'historique, avec « Essayer » quand il correspond à un écran de l'app. */
@Composable
private fun ChangeLine(entry: ChangeEntry, index: Int, search: String, isNew: Boolean, onTry: (String) -> Unit) {
    val kind = entry.kinds.getOrNull(index) ?: ChangeKind.New
    val line = entry.lines[index]
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.Top) {
        Icon(kind.icon, null, tint = kind.color, modifier = Modifier.padding(top = 3.dp).size(15.dp))
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(highlight(line, search), color = Ink, fontSize = 15.sp)
            Row(Modifier.fillMaxWidth().padding(top = 3.dp), verticalAlignment = Alignment.CenterVertically) {
                val at = entry.times.getOrElse(index) { 0L }
                if (at > 0) Text(Changelog.clock(at), color = Muted, fontSize = 11.sp)
                if (isNew) {
                    Spacer(Modifier.width(8.dp))
                    Spacer(Modifier.size(7.dp).clip(CircleShape).background(Color(0xFFE5484D)))
                }
                Spacer(Modifier.weight(1f))
                val place = entry.places.getOrElse(index) { "" }
                if (place in ChangeNavigator.places) {
                    val primary = MaterialTheme.colorScheme.primary
                    Text(
                        stringResource(R.string.changelog_try), color = primary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                        modifier = Modifier.clip(CircleShape).background(primary.copy(alpha = 0.15f)).clickable { onTry(place) }
                            .padding(horizontal = 14.dp, vertical = 7.dp),
                    )
                }
            }
        }
    }
}

/** Le mot cherché ressort dans le texte. */
private fun highlight(line: String, search: String): AnnotatedString {
    val start = if (search.isBlank()) -1 else line.indexOf(search, ignoreCase = true)
    if (start < 0) return AnnotatedString(line)
    return buildAnnotatedString {
        append(line)
        addStyle(SpanStyle(background = Color(0x66FFD54F)), start, start + search.length)
    }
}

/** Plein écran : une journée par accordéon, avec recherche et filtres (et ce que la prochaine version apportera). */
@Composable
fun ChangelogDialog(onDismiss: () -> Unit) {
    val context = LocalContext.current
    val installed = remember { Changelog.bundled(context) }
    var upcoming by remember { mutableStateOf<List<ChangeEntry>>(emptyList()) }
    var search by remember { mutableStateOf("") }
    var filter by remember { mutableStateOf<ChangeKind?>(null) }
    // Heure du point le plus récent déjà vu lors d'une visite précédente (0 : première visite).
    val seen = remember { Prefs.prefs.getLong("changelogSeen", 0L) }
    fun time(entry: ChangeEntry, index: Int) = entry.times.getOrElse(index) { 0L }.takeIf { it > 0 } ?: entry.time
    fun isNew(entry: ChangeEntry, index: Int) = seen > 0 && time(entry, index) > seen
    // La dernière journée est dépliée, avec celles qui ont des points pas encore vus.
    var opened by remember {
        mutableStateOf(
            installed.filterIndexed { i, entry -> i == 0 || entry.lines.indices.any { isNew(entry, it) } }.map { it.date }.toSet(),
        )
    }
    LaunchedEffect(Unit) {
        val latest = installed.flatMap { entry -> entry.lines.indices.map { time(entry, it) } }.maxOrNull() ?: 0L
        if (latest > 0) Prefs.prefs.edit().putLong("changelogSeen", latest).apply()
        // « Pas encore installé » seulement s'il existe vraiment une version plus récente, et seulement ses vrais nouveaux points.
        upcoming = if (Updater.check(context) != null) Changelog.pending(context, Changelog.remote()) else emptyList()
    }
    val query = search.trim()
    val narrowed = query.isNotEmpty() || filter != null
    fun matching(entry: ChangeEntry): List<Int> = entry.lines.indices.filter { i ->
        (filter == null || (entry.kinds.getOrNull(i) ?: ChangeKind.New) == filter) &&
            (query.isEmpty() || entry.lines[i].contains(query, ignoreCase = true))
    }
    val go: (String) -> Unit = { place ->
        ChangeNavigator.request = place
        onDismiss()
    }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = Bg) {
            Column(Modifier.fillMaxSize()) {
                Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp, top = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(stringResource(R.string.changelog_title), color = Ink, fontSize = 22.sp, fontWeight = FontWeight.Bold)
                        Text(
                            AppName.get(context) + " " + Updater.currentVersion,
                            color = Color.Gray, fontSize = 13.sp,
                        )
                    }
                    TextButton(
                        onClick = { opened = if (opened.isEmpty()) (installed.map { it.date } + upcoming.map { "+" + it.date }).toSet() else emptySet() },
                        enabled = !narrowed,
                    ) { Text(stringResource(if (opened.isEmpty()) R.string.changelog_open_all else R.string.close_all_tabs)) }
                    TextButton(onClick = onDismiss) { Text(stringResource(R.string.changelog_close)) }
                }
                OutlinedTextField(
                    search, { search = it }, singleLine = true, shape = CircleShape,
                    placeholder = { Text(stringResource(R.string.changelog_search)) },
                    leadingIcon = { Icon(Icons.Filled.Search, null) },
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                )
                Row(
                    Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    ChangeFilter(stringResource(R.string.changelog_all), MaterialTheme.colorScheme.primary, filter == null) { filter = null }
                    ChangeKind.entries.forEach { kind ->
                        ChangeFilter(kind.title(), kind.color, filter == kind) { filter = if (filter == kind) null else kind }
                    }
                }
                Spacer(Modifier.height(6.dp))
                LazyColumn(Modifier.fillMaxSize().padding(horizontal = 14.dp)) {
                    if (upcoming.isNotEmpty()) {
                        item(key = "upcoming") {
                            Text(
                                stringResource(R.string.changelog_upcoming), color = Color(0xFFFFA726), fontSize = 13.sp,
                                modifier = Modifier.padding(horizontal = 6.dp, vertical = 8.dp),
                            )
                        }
                    }
                    (upcoming.map { "+" + it.date to it } + installed.map { it.date to it }).forEach { (key, entry) ->
                        val shown = matching(entry)
                        if (shown.isNotEmpty()) {
                            item(key = key) {
                                ChangeDay(
                                    entry, shown, query, { !key.startsWith("+") && isNew(entry, it) }, narrowed || key in opened,
                                    onToggle = { opened = if (key in opened) opened - key else opened + key }, onTry = go,
                                )
                            }
                        }
                    }
                    if ((upcoming + installed).all { matching(it).isEmpty() }) {
                        item(key = "empty") {
                            Text(
                                stringResource(if (narrowed) R.string.no_results else R.string.changelog_empty), color = Color.Gray,
                                modifier = Modifier.padding(16.dp),
                            )
                        }
                    }
                    item(key = "end") { Spacer(Modifier.height(40.dp)) }
                }
            }
        }
    }
}

@Composable
private fun ChangeFilter(text: String, color: Color, selected: Boolean, onClick: () -> Unit) {
    Text(
        text, color = if (selected) Color.White else color, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
        modifier = Modifier.clip(CircleShape).background(if (selected) color else color.copy(alpha = 0.15f))
            .clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 8.dp),
    )
}

/** Ligne des réglages « Historique des nouveautés ». */
@Composable
fun ChangelogRow() {
    var open by remember { mutableStateOf(false) }
    Row(
        Modifier.fillMaxWidth().clickable { open = true }.padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.changelog_title), color = Ink, fontSize = 16.sp)
            Text(stringResource(R.string.changelog_sub), color = Color.Gray, fontSize = 13.sp)
        }
    }
    if (open) ChangelogDialog(onDismiss = { open = false })
}

/** Après une mise à jour : ce qui a changé, puis la proposition de changer le nom de l'app. */
@Composable
fun WhatsNewDialog(entries: List<ChangeEntry>, onRename: () -> Unit, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val groups = remember(entries) { groupChanges(entries) }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = Bg) {
            Column(Modifier.fillMaxSize()) {
                LazyColumn(Modifier.weight(1f).padding(horizontal = 18.dp)) {
                    item {
                        Spacer(Modifier.height(18.dp))
                        UpdateHero(
                            badge = stringResource(R.string.upd_installed_badge),
                            title = AppName.get(context) + " " + Updater.currentVersion,
                            subtitle = stringResource(R.string.upd_since_last),
                        )
                        Spacer(Modifier.height(14.dp))
                        ChangeChips(groups)
                        Spacer(Modifier.height(16.dp))
                        ChangeHighlights(groups, collapsed = 6)
                        Spacer(Modifier.height(14.dp))
                        Text(
                            stringResource(R.string.appname_updated_text, AppName.get(context)),
                            color = Color.Gray, fontSize = 13.sp,
                        )
                        Spacer(Modifier.height(16.dp))
                    }
                }
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    TextButton(onClick = onRename) { Text(stringResource(R.string.appname_change)) }
                    Spacer(Modifier.weight(1f))
                    PrimaryButton(stringResource(R.string.upd_go), onClick = onDismiss)
                }
            }
        }
    }
}
