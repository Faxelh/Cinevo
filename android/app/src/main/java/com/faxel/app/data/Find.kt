package com.faxel.app.data

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import java.text.Normalizer

/**
 * Recherche dans la bibliothèque : tous les mots tapés, dans n'importe quel ordre, sans tenir compte
 * des accents, des majuscules ni de la forme de l'apostrophe (« beyonce halo » trouve « Halo – Beyoncé »).
 */
class Find(query: String) {
    private val words = plain(query).split(' ', '\t', '\u00A0').filter { it.isNotBlank() }
    val isEmpty: Boolean get() = words.isEmpty()

    fun hits(vararg fields: String?): Boolean {
        if (words.isEmpty()) return true
        val text = plain(fields.filterNotNull().joinToString(" "))
        return words.all { it in text }
    }

    companion object {
        private val marks = Regex("\\p{M}+")
        fun plain(text: String): String =
            Normalizer.normalize(text, Normalizer.Form.NFD).replace(marks, "").replace('’', '\'').lowercase()
    }
}

/** Titre, artiste et album écrits dans les fichiers audio : lus une fois en arrière-plan, puis gardés pour la recherche. */
object AudioTags {
    /** Change quand de nouvelles informations sont lues : la recherche affichée se met à jour. */
    var revision by mutableIntStateOf(0)
        private set
    private val known = java.util.concurrent.ConcurrentHashMap<String, String>()
    private val busy = java.util.concurrent.atomic.AtomicBoolean(false)

    fun of(entry: Entry): String = known[entry.path].orEmpty()

    fun read(entries: List<Entry>) {
        val missing = entries.filter { it.isAudio && it.exists && !known.containsKey(it.path) }
        if (missing.isEmpty() || !busy.compareAndSet(false, true)) return
        Thread {
            try {
                missing.forEachIndexed { index, entry ->
                    known[entry.path] = tags(entry.path)
                    if (index % 40 == 39) publish()
                }
            } finally {
                busy.set(false)
                publish()
            }
        }.apply { priority = Thread.MIN_PRIORITY }.start()
    }

    private fun publish() {
        android.os.Handler(android.os.Looper.getMainLooper()).post { revision++ }
    }

    private fun tags(path: String): String {
        val reader = android.media.MediaMetadataRetriever()
        return try {
            reader.setDataSource(path)
            listOf(
                android.media.MediaMetadataRetriever.METADATA_KEY_TITLE,
                android.media.MediaMetadataRetriever.METADATA_KEY_ARTIST,
                android.media.MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST,
                android.media.MediaMetadataRetriever.METADATA_KEY_ALBUM,
            ).mapNotNull { reader.extractMetadata(it) }.joinToString(" ")
        } catch (_: Exception) {
            ""
        } finally {
            runCatching { reader.release() }
        }
    }
}
