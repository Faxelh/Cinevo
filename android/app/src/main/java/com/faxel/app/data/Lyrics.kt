package com.faxel.app.data

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

data class LyricLine(val id: Int, val time: Double?, val text: String)

data class Lyrics(val lines: List<LyricLine>, val source: String) {
    val isSynced: Boolean get() = lines.any { it.time != null }

    fun currentIndex(seconds: Double): Int? {
        var found: Int? = null
        for ((index, line) in lines.withIndex()) {
            val time = line.time ?: continue
            // Ligne affichée un peu avant la voix (0,3 s) : on la lit au moment où elle est chantée.
            if (time <= seconds + 0.3) found = index else break
        }
        return found
    }

    val lrc: String
        get() = lines.joinToString("\n") { line ->
            val time = line.time ?: return@joinToString line.text
            val minutes = (time / 60).toInt()
            "[%02d:%05.2f]".format(java.util.Locale.US, minutes, time - minutes * 60) + line.text
        }
}

data class OnlineLyrics(
    val id: Int,
    val track: String,
    val artist: String,
    val duration: Double,
    val synced: String?,
    val plain: String?,
) {
    val hasSynced: Boolean get() = !synced.isNullOrBlank()
}

object LyricsParser {
    private val tag = Regex("""^\[(\d{1,2}):(\d{1,2}(?:[.,]\d{1,3})?)\]""")
    private val offsetTag = Regex("""^\[offset:\s*([+-]?\d+)\s*]""", RegexOption.IGNORE_CASE)

    fun parse(raw: String): List<LyricLine> {
        val timed = ArrayList<Pair<Double, String>>()
        val plain = ArrayList<String>()
        var offset = 0.0
        for (rawLine in raw.replace("\r\n", "\n").replace('\r', '\n').split('\n')) {
            var line = rawLine.trim()
            // [offset:+500] : décalage en millisecondes (positif = paroles plus tôt).
            offsetTag.find(line)?.let { offset = (it.groupValues[1].toDoubleOrNull() ?: 0.0) / 1000.0 }
            val times = ArrayList<Double>()
            while (true) {
                val match = tag.find(line) ?: break
                val minutes = match.groupValues[1].toDouble()
                val seconds = match.groupValues[2].replace(',', '.').toDouble()
                times += minutes * 60 + seconds
                line = line.substring(match.range.last + 1)
            }
            if (times.isEmpty()) {
                if (!line.startsWith("[")) plain += line
            } else {
                times.forEach { timed += it to line.trim() }
            }
        }
        if (timed.isNotEmpty()) {
            return timed.sortedBy { it.first }.mapIndexed { index, pair -> LyricLine(index, maxOf(0.0, pair.first - offset), pair.second) }
        }
        while (plain.firstOrNull()?.isEmpty() == true) plain.removeAt(0)
        while (plain.lastOrNull()?.isEmpty() == true) plain.removeAt(plain.size - 1)
        return plain.mapIndexed { index, text -> LyricLine(index, null, text) }
    }
}

/** Paroles des morceaux : gardées dans l'app, fichier .lrc à côté du son, LRCLIB, ou générées par la voix. */
object LyricsStore {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private lateinit var folder: File

    var lyrics by mutableStateOf<Lyrics?>(null)
        private set
    var songId by mutableStateOf<String?>(null)
        private set
    var loading by mutableStateOf(false)
        private set
    var searching by mutableStateOf(false)
        private set
    var searched by mutableStateOf(false)
        private set
    var results by mutableStateOf<List<OnlineLyrics>>(emptyList())
        private set
    /** Résultats qui correspondent au morceau (titre, artiste, durée). */
    var matching by mutableStateOf<Set<Int>>(emptySet())
        private set
    var generating by mutableStateOf(false)
        private set
    var generationProgress by mutableStateOf(0f)
        private set

    fun init(context: Context) {
        folder = File(context.filesDir, "lyrics").apply { mkdirs() }
    }

    private fun saved(song: Entry) = File(folder, "${java.security.MessageDigest.getInstance("SHA-1").digest(song.key.toByteArray()).joinToString("") { "%02x".format(it) }}.lrc")

    fun load(song: Entry, autoSearch: Boolean) {
        if (songId == song.key) return
        songId = song.key
        lyrics = null
        results = emptyList()
        searched = false
        loading = true
        scope.launch {
            val found = withContext(Dispatchers.IO) { local(song) }
            if (songId != song.key) return@launch
            lyrics = found
            loading = false
            if (found == null && autoSearch) fetchBest(song)
        }
    }

    private fun local(song: Entry): Lyrics? {
        runCatching {
            val file = saved(song)
            if (file.exists()) {
                val lines = LyricsParser.parse(file.readText())
                if (lines.isNotEmpty()) return Lyrics(lines, "saved")
            }
        }
        runCatching {
            val sibling = File(song.path.substringBeforeLast('.') + ".lrc")
            if (sibling.exists()) {
                val lines = LyricsParser.parse(sibling.readText())
                if (lines.isNotEmpty()) return Lyrics(lines, "file")
            }
        }
        return null
    }

    fun save(lyrics: Lyrics, song: Entry) {
        runCatching { saved(song).writeText(lyrics.lrc) }
        if (songId == song.key) this.lyrics = lyrics
    }

    fun delete(song: Entry) {
        saved(song).delete()
        songId = null
        load(song, autoSearch = false)
    }

    /** « Artiste - Titre (Official Video) » → (titre, artiste). */
    fun guess(song: Entry): Pair<String, String?> {
        var title = cleanTitle(song.title)
        // Le nom de la chaîne (« ArtisteVEVO », « Artiste - Topic ») n'est qu'un indice.
        var artist: String? = song.uploader
            .replace(Regex("""(?i)\s*-\s*topic$|vevo$|\s*official$"""), "").trim().ifBlank { null }
        val dash = listOf(" - ", " – ", " — ").map { title.indexOf(it) to it }.firstOrNull { it.first > 0 }
        if (dash != null) {
            val left = title.substring(0, dash.first).trim()
            val right = title.substring(dash.first + dash.second.length).trim()
            if (left.isNotEmpty() && right.isNotEmpty()) {
                // « Artiste - Titre » dans le nom : plus fiable que la chaîne qui a publié la vidéo.
                artist = left
                title = right
            }
        }
        return title to artist
    }

    fun cleanTitle(title: String): String {
        var text = title
        text = text.replace(Regex("""\([^)]*\)"""), "").replace(Regex("""\[[^\]]*\]"""), "")
        listOf(" feat", " ft.", " ft ", "|").forEach { marker ->
            val index = text.indexOf(marker, ignoreCase = true)
            if (index > 0) text = text.substring(0, index)
        }
        return text.trim()
    }

    fun search(song: Entry, query: String? = null, done: (() -> Unit)? = null) {
        val (title, artist) = guess(song)
        val params = if (!query.isNullOrBlank()) {
            "q=" + enc(query)
        } else {
            "track_name=" + enc(title) + (artist?.let { "&artist_name=" + enc(it) } ?: "")
        }
        searching = true
        scope.launch {
            val found = withContext(Dispatchers.IO) { request(params) }
            val seconds = song.duration ?: 0.0
            // Les plus ressemblantes (titre, artiste, durée) d'abord ; les autres restent proposées.
            val ranked = found.map { it to LyricsMatch.score(it.track, it.artist, it.duration, it.hasSynced, title, artist, seconds) }
                .sortedByDescending { it.second ?: -1.0 }
            results = ranked.map { it.first }
            matching = ranked.filter { it.second != null }.map { it.first.id }.toSet()
            searching = false
            searched = true
            done?.invoke()
        }
    }

    private fun enc(text: String) = URLEncoder.encode(text, "UTF-8")

    private fun request(params: String): List<OnlineLyrics> = runCatching {
        val connection = URL("https://lrclib.net/api/search?$params").openConnection() as HttpURLConnection
        connection.connectTimeout = 15000
        connection.readTimeout = 15000
        connection.setRequestProperty("User-Agent", "Cinevo Android 1.0 (https://github.com/Faxelh)")
        val text = connection.inputStream.bufferedReader().use { it.readText() }
        val array = JSONArray(text)
        (0 until array.length()).mapNotNull { index ->
            val item = array.getJSONObject(index)
            val synced = item.optString("syncedLyrics").takeIf { it.isNotBlank() && it != "null" }
            val plain = item.optString("plainLyrics").takeIf { it.isNotBlank() && it != "null" }
            if (synced == null && plain == null) return@mapNotNull null
            OnlineLyrics(item.optInt("id"), item.optString("trackName"), item.optString("artistName"),
                item.optDouble("duration", 0.0), synced, plain)
        }
    }.getOrDefault(emptyList())

    /** Recherche automatique : un résultat n'est pris que s'il correspond vraiment au morceau. */
    fun fetchBest(song: Entry) {
        search(song) {
            if (songId != song.key || lyrics != null) return@search
            val best = results.firstOrNull()
            if (best != null && best.id in matching) {
                use(best, song, automatic = true)
                return@search
            }
            val (title, artist) = guess(song)
            search(song, listOfNotNull(artist, title).joinToString(" ")) {
                val second = results.firstOrNull() ?: return@search
                if (songId == song.key && lyrics == null && second.id in matching) use(second, song, automatic = true)
            }
        }
    }

    /**
     * `automatic` : choisi par l'app. Les temps ne sont gardés que si la durée correspond,
     * sinon le texte est affiché sans défilement (mieux que des paroles décalées).
     */
    fun use(result: OnlineLyrics, song: Entry, automatic: Boolean = false) {
        val seconds = song.duration ?: 0.0
        val synced = result.hasSynced && (!automatic || LyricsMatch.keepsSync(result.duration, seconds))
        val text = (if (synced) result.synced else result.plain ?: result.synced) ?: return
        var lines = LyricsParser.parse(text)
        if (!synced) lines = lines.mapIndexed { index, line -> LyricLine(index, null, line.text) }
        if (lines.isNotEmpty()) save(Lyrics(lines, "online"), song)
    }

    /** Décale toutes les lignes (secondes, positif = plus tard) et enregistre. */
    fun shift(seconds: Double, song: Entry) {
        val current = lyrics ?: return
        if (!current.isSynced || songId != song.key) return
        save(Lyrics(current.lines.map { it.copy(time = it.time?.let { t -> maxOf(0.0, t + seconds) }) }, current.source), song)
    }

    /**
     * Écoute le morceau et écrit des paroles synchronisées (une ligne par phrase chantée).
     * Marche mieux quand la voix est claire. `done` reçoit un message d'erreur, ou null.
     */
    fun generate(context: Context, song: Entry, language: String, done: (String?) -> Unit) {
        if (generating) return
        generating = true
        generationProgress = 0f
        scope.launch {
            val cues = withContext(Dispatchers.IO) {
                SpeechSubtitles.transcribe(context.applicationContext, File(song.path), language) { value ->
                    scope.launch { generationProgress = value }
                }
            }
            generating = false
            if (cues.isNullOrEmpty()) {
                done(SpeechSubtitles.lastReason ?: context.getString(com.faxel.app.R.string.sp_nothing))
                return@launch
            }
            val lines = cues.mapIndexed { index, cue -> LyricLine(index, cue.start / 1000.0, cue.text.replace('\n', ' ')) }
            save(Lyrics(lines, "generated"), song)
            done(null)
        }
    }

    fun cancelGeneration() {
        SpeechSubtitles.stop()
    }
}
