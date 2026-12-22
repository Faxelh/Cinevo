package com.faxel.app.data

import android.media.MediaMetadataRetriever
import java.io.File
import kotlin.math.abs

/**
 * « Passer le récapitulatif » : le passage avant l'intro est-il un récapitulatif ?
 *
 * Un récapitulatif (« Précédemment dans… ») est fait de courts extraits de l'épisode précédent.
 * On prend l'empreinte sonore de ce passage et celle de tout l'épisode précédent : chaque extrait
 * repris forme un petit paquet d'empreintes identiques, alignées. S'ils couvrent une bonne part du
 * passage, c'est un récapitulatif. Sinon, c'est une scène d'ouverture de l'épisode, à ne pas sauter.
 */
object RecapFinder {
    private const val CHUNK_MS = 120_000L

    /** true si le passage [0, introStartMs] reprend l'épisode précédent ; null si l'analyse a échoué. */
    fun isRecap(episode: File, introStartMs: Long, previous: File, cancelled: () -> Boolean = { false }): Boolean? {
        if (introStartMs < 15_000L) return false
        val opening = SoundPrint.decode(episode, 0, introStartMs) ?: return null
        val query = SoundPrint.hashes(opening)
        if (query.size < 30) return null
        // Empreintes de tout l'épisode précédent, par tranches de 2 minutes (peu de mémoire).
        val duration = runCatching {
            MediaMetadataRetriever().run {
                try { setDataSource(previous.absolutePath); extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLong() } finally { release() }
            }
        }.getOrNull() ?: return null
        val wanted = HashSet<Long>(query.size * 2)
        for (q in query) wanted.add(q ushr 16)
        val table = HashMap<Long, MutableList<Int>>()
        var start = 0L
        while (start < duration) {
            if (cancelled()) return null
            val samples = SoundPrint.decode(previous, start, CHUNK_MS) ?: break
            val shift = (start / 1000.0 / SoundPrint.frameSeconds).toInt()
            for (h in SoundPrint.hashes(samples)) {
                val hash = h ushr 16
                if (hash in wanted) table.getOrPut(hash) { ArrayList(2) }.add((h and 0xFFFF).toInt() + shift)
            }
            start += CHUNK_MS
        }
        // Paquets : au moins 4 empreintes au même décalage, à moins de 2 s les unes des autres.
        val byOffset = HashMap<Int, MutableList<Int>>()
        for (q in query) {
            val list = table[q ushr 16] ?: continue
            if (list.size > 40) continue
            val time = (q and 0xFFFF).toInt()
            for (other in list) byOffset.getOrPut((other - time) / 2) { ArrayList() }.add(time)
        }
        val gap = (2 / SoundPrint.frameSeconds).toInt()
        val covered = BooleanArray((introStartMs / 1000.0 / SoundPrint.frameSeconds).toInt() + 1)
        for ((_, times) in byOffset) {
            if (times.size < 60) continue
            times.sort()
            var first = times[0]
            var last = times[0]
            var count = 1
            // Un extrait repris donne des dizaines d'empreintes alignées par seconde ; une simple
            // ressemblance de sons, quelques-unes seulement.
            fun close() {
                val span = maxOf(1.0, (last - first) * SoundPrint.frameSeconds)
                if (count >= 60 && count / span >= 15) for (i in first..last) if (i < covered.size) covered[i] = true
            }
            for (t in times.drop(1)) {
                if (abs(t - last) > gap) { close(); first = t; count = 0 }
                last = t
                count++
            }
            close()
        }
        val share = covered.count { it }.toDouble() / covered.size
        return share >= 0.2
    }
}
