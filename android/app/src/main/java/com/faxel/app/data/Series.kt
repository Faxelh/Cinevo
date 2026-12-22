package com.faxel.app.data

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONObject
import java.io.File

/** Un épisode d'une série. */
data class SeriesEpisode(val entry: Entry, val season: Int, val number: Int)

/** Une série et ses épisodes, rangés par saison. */
data class SeriesGroup(val name: String, val episodes: List<SeriesEpisode>) {
    val seasons: List<Int> get() = episodes.map { it.season }.distinct().sorted()
    fun episodes(season: Int): List<SeriesEpisode> =
        episodes.filter { it.season == season }.sortedBy { it.number }
    val poster: String? get() = episodes.firstOrNull()?.entry?.thumbnail
}

/**
 * Reconnaissance des séries au nom du fichier (S02E05, 2x05, « Épisode 5 »…), comme sur iPhone,
 * avec la possibilité de ranger une vidéo à la main.
 */
object SeriesStore {

    data class Parsed(val name: String, val season: Int, val number: Int)

    private lateinit var prefs: android.content.SharedPreferences
    private var ready = false

    /** chemin -> "nom|saison|épisode" rangé à la main. */
    var overrides by mutableStateOf<Map<String, Triple<String, Int, Int>>>(emptyMap())
        private set
    /** Épisodes déjà vus (chemins). */
    var watched by mutableStateOf<Set<String>>(emptySet())
        private set
    /** Début et fin du générique d'une série, en millisecondes : « Passer l'intro ». */
    var intros by mutableStateOf<Map<String, Pair<Long, Long>>>(emptyMap())
        private set

    fun init(context: Context) {
        if (ready) return
        prefs = context.getSharedPreferences("series", Context.MODE_PRIVATE)
        ready = true
        overrides = readOverrides()
        watched = prefs.getStringSet("watched", emptySet())?.toSet() ?: emptySet()
        intros = readIntros()
        episodeIntros = readPairs("episodeIntros.v2")
        recapEnds = runCatching {
            val json = JSONObject(prefs.getString("recapEnds", "{}") ?: "{}")
            buildMap { for (k in json.keys()) put(k, json.getLong(k)) }
        }.getOrDefault(emptyMap())
        openings = runCatching {
            val json = JSONObject(prefs.getString("openings.v2", "{}") ?: "{}")
            buildMap { for (k in json.keys()) put(k, json.getString(k)) }
        }.getOrDefault(emptyMap())
    }

    // ---------- Récapitulatif et intro, épisode par épisode ----------

    /** Intro trouvée dans un épisode précis (ms) : un récapitulatif peut la repousser. */
    var episodeIntros by mutableStateOf<Map<String, Pair<Long, Long>>>(emptyMap())
        private set
    /** Fin du récapitulatif marquée à la main, par épisode (ms). */
    var recapEnds by mutableStateOf<Map<String, Long>>(emptyMap())
        private set
    /** Début des épisodes d'une série : « recap », « cold » (scène d'ouverture) ou « intro ». */
    var openings by mutableStateOf<Map<String, String>>(emptyMap())
        private set

    private fun readPairs(name: String): Map<String, Pair<Long, Long>> = runCatching {
        val json = JSONObject(prefs.getString(name, "{}") ?: "{}")
        buildMap {
            for (k in json.keys()) {
                val parts = json.getString(k).split("|")
                if (parts.size == 2) put(k, (parts[0].toLongOrNull() ?: 0L) to (parts[1].toLongOrNull() ?: 0L))
            }
        }
    }.getOrDefault(emptyMap())

    fun setEpisodeIntro(path: String, start: Long, end: Long) {
        if (!ready || end <= start) return
        episodeIntros = episodeIntros + (path to (start to end))
        val json = JSONObject()
        episodeIntros.forEach { (k, v) -> json.put(k, "${v.first}|${v.second}") }
        prefs.edit().putString("episodeIntros.v2", json.toString()).apply()
    }

    fun forgetEpisode(path: String) {
        if (!ready) return
        episodeIntros = episodeIntros - path
        recapEnds = recapEnds - path
        val a = JSONObject(); episodeIntros.forEach { (k, v) -> a.put(k, "${v.first}|${v.second}") }
        val b = JSONObject(); recapEnds.forEach { (k, v) -> b.put(k, v) }
        prefs.edit().putString("episodeIntros.v2", a.toString()).putString("recapEnds", b.toString()).apply()
    }

    fun setRecapEnd(path: String, end: Long) {
        if (!ready) return
        recapEnds = recapEnds + (path to end)
        val json = JSONObject(); recapEnds.forEach { (k, v) -> json.put(k, v) }
        prefs.edit().putString("recapEnds", json.toString()).apply()
    }

    fun setOpening(series: String, style: String) {
        if (!ready) return
        openings = openings + (key(series) to style)
        val json = JSONObject(); openings.forEach { (k, v) -> json.put(k, v) }
        prefs.edit().putString("openings.v2", json.toString()).apply()
    }

    fun opening(series: String): String? = openings[key(series)]

    /**
     * Ce qu'on peut sauter au début d'un épisode : le récapitulatif (s'il y en a un) puis l'intro.
     * Jamais de récapitulatif au premier épisode, ni quand la série s'ouvre sur une scène.
     */
    fun openingOf(file: java.io.File, series: String?): Pair<Pair<Long, Long>?, Pair<Long, Long>?> {
        val own = episodeIntros[file.absolutePath]
        var intro = own
        if (intro == null && series != null && opening(series) != "recap") intro = intro(series)
        var recap: Pair<Long, Long>? = null
        val manual = recapEnds[file.absolutePath]
        if (manual != null) {
            // Marqué à la main, ou vérifié par l'empreinte sonore (0 = pas de récapitulatif).
            if (manual > 3_000L) recap = 0L to manual
        } else if (own != null && own.first in 25_000L..240_000L && series != null && opening(series) != "cold") {
            val number = parse(file.nameWithoutExtension)
            if ((number?.number ?: 2) > 1 || (number?.season ?: 1) > 1) recap = 0L to own.first
        }
        return recap to intro
    }

    private fun readOverrides(): Map<String, Triple<String, Int, Int>> = runCatching {
        val raw = prefs.getString("overrides", "{}") ?: "{}"
        val json = JSONObject(raw)
        buildMap {
            for (key in json.keys()) {
                val parts = json.getString(key).split("|")
                if (parts.size == 3) {
                    put(key, Triple(parts[0], parts[1].toIntOrNull() ?: 1, parts[2].toIntOrNull() ?: 1))
                }
            }
        }
    }.getOrDefault(emptyMap())

    private fun saveOverrides() {
        val json = JSONObject()
        overrides.forEach { (path, value) -> json.put(path, "${value.first}|${value.second}|${value.third}") }
        prefs.edit().putString("overrides", json.toString()).apply()
    }

    private fun readIntros(): Map<String, Pair<Long, Long>> = runCatching {
        val json = JSONObject(prefs.getString("intros", "{}") ?: "{}")
        buildMap {
            for (key in json.keys()) {
                val parts = json.getString(key).split("|")
                if (parts.size == 2) put(key, (parts[0].toLongOrNull() ?: 0L) to (parts[1].toLongOrNull() ?: 0L))
            }
        }
    }.getOrDefault(emptyMap())

    /** Retient le générique d'une série pour proposer « Passer l'intro » sur les autres épisodes. */
    fun setIntro(series: String, start: Long, end: Long) {
        if (!ready || end <= start) return
        intros = intros + (key(series) to (start to end))
        val json = JSONObject()
        intros.forEach { (name, range) -> json.put(name, "${range.first}|${range.second}") }
        prefs.edit().putString("intros", json.toString()).apply()
    }

    fun intro(series: String): Pair<Long, Long>? = intros[key(series)]

    fun forgetIntro(series: String) {
        intros = intros - key(series)
        val json = JSONObject()
        intros.forEach { (name, range) -> json.put(name, "${range.first}|${range.second}") }
        prefs.edit().putString("intros", json.toString()).apply()
    }

    fun markWatched(path: String, seen: Boolean = true) {
        if (!ready) return
        watched = if (seen) watched + path else watched - path
        prefs.edit().putStringSet("watched", watched).apply()
    }

    /** Range ces vidéos dans une série, à la main. */
    fun assign(entries: List<Entry>, name: String) {
        if (!ready || name.isBlank()) return
        val updated = overrides.toMutableMap()
        var number = (overrides.values.filter { it.first == name }.maxOfOrNull { it.third } ?: 0)
        for (entry in entries.sortedBy { it.title.lowercase() }) {
            val found = parse(File(entry.path).nameWithoutExtension)
            number += 1
            updated[entry.path] = Triple(name, found?.season ?: 1, found?.number ?: number)
        }
        overrides = updated
        saveOverrides()
    }

    fun remove(entries: List<Entry>) {
        if (!ready) return
        overrides = overrides - entries.map { it.path }.toSet()
        saveOverrides()
    }

    fun setNumbers(entry: Entry, season: Int, number: Int) {
        if (!ready) return
        val name = overrides[entry.path]?.first
            ?: parse(File(entry.path).nameWithoutExtension)?.name
            ?: return
        overrides = overrides + (entry.path to Triple(name, season, number))
        saveOverrides()
    }

    fun rename(from: String, to: String) {
        if (!ready || to.isBlank()) return
        overrides = overrides.mapValues { (_, v) -> if (v.first == from) Triple(to, v.second, v.third) else v }
        saveOverrides()
    }

    // ---------- Reconnaissance au nom du fichier ----------

    private const val SEP = "[ ._\\-–]"
    private val PATTERNS: List<Pair<Regex, Boolean>> = listOf(
        Regex("^(.*?)$SEP*s(\\d{1,2})$SEP?e(\\d{1,3})(?![0-9])", RegexOption.IGNORE_CASE) to true,
        Regex("^(.*?)$SEP+(\\d{1,2})x(\\d{2,3})(?![0-9])", RegexOption.IGNORE_CASE) to true,
        Regex(
            "^(.*?)$SEP*(?:saison|season|staffel|temporada)$SEP*(\\d{1,2}).*?(?:épisode|episode|episodio|folge|ep|e)$SEP*(\\d{1,3})(?![0-9])",
            RegexOption.IGNORE_CASE,
        ) to true,
        Regex("^(.*?)$SEP+(?:épisode|episode|episodio|folge|ep)$SEP*(\\d{1,3})(?![0-9])", RegexOption.IGNORE_CASE) to false,
    )

    /** « Power Book II_Ghost_S03E01 » → série « Power Book II: Ghost », saison 3, épisode 1. */
    fun parse(fileName: String): Parsed? {
        for ((regex, withSeason) in PATTERNS) {
            val match = regex.find(fileName) ?: continue
            val groups = match.groupValues
            val name = cleanName(groups.getOrElse(1) { "" })
            return if (withSeason) {
                Parsed(name, groups.getOrNull(2)?.toIntOrNull() ?: 1, groups.getOrNull(3)?.toIntOrNull() ?: 1)
            } else {
                Parsed(name, 1, groups.getOrNull(2)?.toIntOrNull() ?: 1)
            }
        }
        return null
    }

    fun cleanName(raw: String): String {
        var text = raw.replace("_ ", ": ").replace("_", " ").replace(".", " ")
        while ("  " in text) text = text.replace("  ", " ")
        return text.trim(' ', '-', '–', ':')
    }

    private fun key(name: String): String = name.lowercase().filter { it.isLetterOrDigit() }

    private fun parsed(entry: Entry): Parsed? {
        overrides[entry.path]?.let { return Parsed(it.first, it.second, it.third) }
        val file = File(entry.path)
        val found = parse(file.nameWithoutExtension) ?: return null
        if (found.name.isNotEmpty()) return found
        // « S01E02 - Titre.mp4 » sans nom de série : on prend le nom du dossier.
        val folder = cleanName(file.parentFile?.name.orEmpty())
        if (folder.isEmpty() || folder.lowercase() in setOf("videos", "vidéos", "documents", "download", "téléchargements")) return null
        return Parsed(folder, found.season, found.number)
    }

    /** Toutes les séries des vidéos données (au moins deux épisodes, ou rangées à la main). */
    /** Dernier calcul : la bibliothèque, Films et le lecteur le redemandent souvent à l'identique. */
    private var groupsCache: Pair<Int, List<SeriesGroup>>? = null

    fun groups(videos: List<Entry>): List<SeriesGroup> {
        var key = videos.size
        for (entry in videos) key = 31 * key + entry.path.hashCode()
        key = 31 * key + overrides.hashCode()
        groupsCache?.let { (k, v) -> if (k == key) return v }
        val value = computeGroups(videos)
        groupsCache = key to value
        return value
    }

    private fun computeGroups(videos: List<Entry>): List<SeriesGroup> {
        val byKey = linkedMapOf<String, Pair<String, MutableList<SeriesEpisode>>>()
        for (entry in videos) {
            val found = parsed(entry) ?: continue
            val k = key(found.name)
            if (k.isEmpty()) continue
            val slot = byKey.getOrPut(k) { found.name to mutableListOf() }
            slot.second.add(SeriesEpisode(entry, found.season, found.number))
        }
        return byKey.values
            .filter { it.second.size >= 2 || it.second.any { episode -> overrides.containsKey(episode.entry.path) } }
            .map { (name, list) ->
                SeriesGroup(name, list.sortedWith(compareBy({ it.season }, { it.number })))
            }
            .sortedBy { it.name.lowercase() }
    }

    /** Les vidéos qui appartiennent à une série (pour ne pas les répéter dans « Vidéos »). */
    fun episodePaths(videos: List<Entry>): Set<String> =
        groups(videos).flatMap { group -> group.episodes.map { it.entry.path } }.toSet()
}
