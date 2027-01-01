package com.faxel.app.data

import org.json.JSONArray
import org.json.JSONObject

/**
 * Journal de lecture : ce qui a été lu, quand et combien de temps. Sert à l'historique et aux statistiques.
 * Reste sur l'appareil. Même calcul que PlayJournal.swift et journal.py.
 */
class PlayJournal {
    /** [start] en secondes depuis 1970, [seconds] : temps vraiment lu. */
    class Event(val path: String, val title: String, val video: Boolean, val start: Double, var seconds: Double = 0.0)
    class Day(var video: Double = 0.0, var audio: Double = 0.0) { val total get() = video + audio }
    class Top(val path: String, val title: String, val seconds: Double)

    /** Du plus récent au plus ancien. */
    val events = ArrayList<Event>()
    /** « 2026-12-25 » → temps lu ce jour-là. */
    val days = HashMap<String, Day>()
    var video = 0.0
        private set
    var audio = 0.0
        private set
    /** Relevé mois par mois, pour les bilans ; null pour un ancien journal. */
    var ledger: MonthLedger? = MonthLedger()
    private var last = 0.0

    /** Appelé régulièrement pendant la lecture (au moins toutes les cinq secondes). [now] : secondes depuis 1970. */
    fun touch(path: String, title: String, isVideo: Boolean, now: Double, day: String) {
        val gap = now - last
        val current = events.firstOrNull()
        if (current != null && current.path == path && gap >= 0 && gap < 1800 && last > 0) {
            if (gap < 1) return
            last = now
            if (gap > 6) return               // une pause : elle ne compte pas
            val before = current.seconds
            current.seconds += gap
            // Compté à partir de 8 secondes, comme dans l'historique.
            if (before + gap >= 8) ledger?.add(day.take(7), path, title, isVideo, if (before < 8) before + gap else gap, before < 8)
            val today = days.getOrPut(day) { Day() }
            if (isVideo) { video += gap; today.video += gap } else { audio += gap; today.audio += gap }
            return
        }
        // Un morceau passé tout de suite n'est pas « écouté ».
        if (current != null && current.seconds < 8) events.removeAt(0)
        events.add(0, Event(path, title, isVideo, now))
        while (events.size > MOST) events.removeAt(events.size - 1)
        if (days.size > MOST) days.keys.sorted().take(days.size - MOST).forEach { days.remove(it) }
        last = now
    }

    /** Titres les plus lus, temps cumulé. */
    fun top(count: Int, video: Boolean? = null): List<Top> {
        class Sum(val title: String, val order: Int) { var seconds = 0.0 }
        val sums = LinkedHashMap<String, Sum>()
        events.forEachIndexed { k, e -> if (video == null || e.video == video) sums.getOrPut(e.path) { Sum(e.title, k) }.seconds += e.seconds }
        return sums.entries.filter { it.value.seconds >= 8 }.sortedWith(compareBy({ -it.value.seconds }, { it.value.order })).take(count)
            .map { Top(it.key, it.value.title, it.value.seconds) }
    }

    /** Jours d'affilée avec au moins une minute de lecture. [recent] : les jours, d'aujourd'hui en remontant. */
    fun streak(recent: List<String>): Int {
        var count = 0
        for ((k, day) in recent.withIndex()) {
            if ((days[day]?.total ?: 0.0) >= 60) count++ else if (k > 0) break      // aujourd'hui n'est pas fini
        }
        return count
    }

    fun clear() {
        events.clear(); days.clear(); video = 0.0; audio = 0.0; last = 0.0; ledger = MonthLedger()
    }

    fun forget(event: Event) { events.remove(event) }

    fun toJson(): String = JSONObject().put("video", video).put("audio", audio)
        .put("events", JSONArray().apply { events.forEach { put(JSONObject().put("path", it.path).put("title", it.title).put("video", it.video).put("start", it.start).put("seconds", it.seconds)) } })
        .put("days", JSONObject().apply { days.forEach { (k, d) -> put(k, JSONObject().put("video", d.video).put("audio", d.audio)) } })
        .put("months", monthsJson()).toString()

    private fun titles(list: Map<String, MonthLedger.Title>) = JSONObject().apply {
        list.forEach { (path, t) -> put(path, JSONObject().put("title", t.title).put("video", t.video).put("seconds", t.seconds).put("plays", t.plays)) }
    }

    fun monthsJson(): JSONObject = JSONObject().apply { ledger?.months?.forEach { (month, list) -> put(month, titles(list)) } }

    companion object {
        private const val MOST = 400

        fun of(text: String): PlayJournal = PlayJournal().apply {
            val root = JSONObject(text)
            video = root.optDouble("video", 0.0)
            audio = root.optDouble("audio", 0.0)
            val list = root.optJSONArray("events") ?: JSONArray()
            for (i in 0 until list.length()) list.getJSONObject(i).let { events.add(Event(it.getString("path"), it.optString("title"), it.optBoolean("video"), it.optDouble("start", 0.0), it.optDouble("seconds", 0.0))) }
            ledger = root.optJSONObject("months")?.let { months ->
                MonthLedger().apply {
                    months.keys().forEach { month ->
                        val list = months.getJSONObject(month)
                        list.keys().forEach { path ->
                            list.getJSONObject(path).let { this.months.getOrPut(month) { HashMap() }[path] = MonthLedger.Title(it.optString("title"), it.optBoolean("video"), it.optDouble("seconds", 0.0), it.optInt("plays", 1)) }
                        }
                    }
                }
            }
            val all = root.optJSONObject("days") ?: JSONObject()
            all.keys().forEach { k -> all.getJSONObject(k).let { days[k] = Day(it.optDouble("video", 0.0), it.optDouble("audio", 0.0)) } }
        }
    }
}
