package com.faxel.app.data

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * Films : les longues vidéos qui ne sont pas des épisodes de série, rangées à part
 * (Reprendre, À voir, Vus). On peut aussi ranger ou retirer une vidéo à la main.
 */
object FilmStore {
    /** Durée à partir de laquelle une vidéo est un film : 40 minutes. */
    const val MIN_SECONDS = 40 * 60.0

    private var prefs: SharedPreferences? = null
    var added by mutableStateOf<Set<String>>(emptySet())
        private set
    var removed by mutableStateOf<Set<String>>(emptySet())
        private set

    fun init(context: Context) {
        val p = context.getSharedPreferences("films", Context.MODE_PRIVATE)
        prefs = p
        added = p.getStringSet("added", emptySet())?.toSet() ?: emptySet()
        removed = p.getStringSet("removed", emptySet())?.toSet() ?: emptySet()
    }

    fun isFilm(entry: Entry): Boolean = when {
        entry.path in removed -> false
        entry.path in added -> true
        else -> (entry.duration ?: 0.0) >= MIN_SECONDS
    }

    /** Les films parmi les vidéos, sans les épisodes de séries. */
    fun films(videos: List<Entry>): List<Entry> {
        val episodes = SeriesStore.episodePaths(videos)
        return videos.filter { it.isVideo && it.path !in episodes && isFilm(it) }
    }

    fun setFilm(entry: Entry, value: Boolean) {
        if (value) {
            added = added + entry.path
            removed = removed - entry.path
        } else {
            added = added - entry.path
            removed = removed + entry.path
        }
        prefs?.edit()?.putStringSet("added", added)?.putStringSet("removed", removed)?.apply()
    }
}
