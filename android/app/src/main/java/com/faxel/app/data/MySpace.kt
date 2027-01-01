package com.faxel.app.data

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.Player
import com.faxel.app.R
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors

/**
 * « Mon espace » : journal de lecture et notes personnelles. Deux petits fichiers sur l'appareil, sans compte ni serveur.
 * À utiliser depuis le fil principal.
 */
object MySpace {
    class Review(val title: String, val stars: Int, val text: String, val date: Double)

    /** Change quand le journal est enregistré : les écrans le relisent alors, pas à chaque seconde. */
    var revision by mutableIntStateOf(0)
        private set
    var reviews by mutableStateOf<Map<String, Review>>(emptyMap())
        private set
    /** Élément dont la fenêtre « Ma note » est ouverte. */
    var reviewing by mutableStateOf<Entry?>(null)

    var journal = PlayJournal()
        private set
    private var folder: File? = null
    private var saved = 0L
    private val writer = Executors.newSingleThreadExecutor()

    fun init(context: Context) {
        if (folder != null) return
        val place = File(context.filesDir, "mon-espace").apply { mkdirs() }
        folder = place
        journal = load(place, "journal.json") { PlayJournal.of(it) } ?: PlayJournal()
        if (journal.ledger == null) {
            // Premier relevé : avec ce que l'historique sait encore.
            journal.ledger = MonthLedger().apply {
                journal.events.filter { it.seconds >= 8 }.forEach { add(month(it), it.path, it.title, it.video, it.seconds, true) }
            }
        }
        reviews = load(place, "notes.json") { text ->
            val root = JSONObject(text)
            root.keys().asSequence().associateWith { k -> root.getJSONObject(k).let { Review(it.optString("title"), it.optInt("stars"), it.optString("text"), it.optDouble("date", 0.0)) } }
        } ?: emptyMap()
    }

    /** Un fichier abîmé (batterie vide pendant l'écriture) ne fait rien perdre : la copie de la dernière ouverture reprend. */
    private fun <T : Any> load(place: File, name: String, read: (String) -> T): T? {
        val file = File(place, name)
        val copy = File(place, "$name.copie")
        runCatching { read(file.readText()) }.getOrNull()?.let { value ->
            runCatching { file.copyTo(copy, overwrite = true) }
            return value
        }
        return runCatching { read(copy.readText()) }.getOrNull()
    }

    private fun month(event: PlayJournal.Event) = day(Date((event.start * 1000).toLong())).take(7)

    private fun day(date: Date) = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(date)

    /** Les jours, d'aujourd'hui en remontant. */
    fun recentDays(count: Int): List<String> {
        val calendar = Calendar.getInstance()
        return List(count) { day(calendar.time).also { calendar.add(Calendar.DAY_OF_YEAR, -1) } }
    }

    // --- Journal ---------------------------------------------------------------------------------

    /** Suit un lecteur : ce qu'il joue entre dans le journal. Rien ne tourne quand il est en pause. */
    fun watch(player: Player, video: Boolean) {
        val handler = Handler(Looper.getMainLooper())
        val tick = object : Runnable {
            override fun run() {
                if (!player.isPlaying) return
                played(player, video)
                handler.postDelayed(this, 3_000)
            }
        }
        player.addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                handler.removeCallbacks(tick)
                if (isPlaying) handler.post(tick)
            }
        })
    }

    private fun played(player: Player, video: Boolean) {
        val item = player.currentMediaItem ?: return
        val path = item.mediaId
        // Le Coffre ne laisse aucune trace, et une vidéo en ligne n'est pas dans la bibliothèque.
        if (!Prefs.keepHistory.value || !path.startsWith("/") || "/.coffre/" in path) return
        val now = System.currentTimeMillis()
        val first = journal.events.firstOrNull()?.start
        journal.touch(path, item.mediaMetadata.title?.toString()?.ifBlank { null } ?: File(path).nameWithoutExtension, video, now / 1000.0, day(Date(now)))
        if (journal.events.firstOrNull()?.start != first || now - saved > 20_000) save()
    }

    private fun save() {
        saved = System.currentTimeMillis()
        revision++
        write("journal.json", journal.toJson())
    }

    /** Jamais de fichier à moitié écrit. */
    private fun write(name: String, text: String) {
        val place = folder ?: return
        writer.execute {
            runCatching {
                val temporary = File(place, "$name.tmp")
                temporary.writeText(text)
                temporary.renameTo(File(place, name))
            }
        }
    }

    fun forget(event: PlayJournal.Event) {
        journal.forget(event)
        journal.ledger?.forget(month(event), event.path, event.seconds)
        save()
    }

    fun clearJournal() {
        journal.clear()
        save()
    }

    // --- Notes -----------------------------------------------------------------------------------

    /** Zéro étoile et aucun texte : la note est retirée. */
    fun review(path: String, title: String, stars: Int, text: String) {
        val clean = text.trim()
        reviews = if (stars == 0 && clean.isEmpty()) reviews - path else reviews + (path to Review(title, stars, clean, System.currentTimeMillis() / 1000.0))
        write("notes.json", JSONObject().apply {
            reviews.forEach { (k, r) -> put(k, JSONObject().put("title", r.title).put("stars", r.stars).put("text", r.text).put("date", r.date)) }
        }.toString())
    }

    /** « 3 h 20 min », « 12 min ». */
    fun spent(seconds: Double): String {
        val minutes = (seconds / 60).toInt()
        return when {
            minutes < 1 -> if (seconds > 0) str(R.string.ms_less_minute) else str(R.string.ms_minutes, 0)
            minutes < 60 -> str(R.string.ms_minutes, minutes)
            else -> str(R.string.ms_hours, minutes / 60, minutes % 60)
        }
    }
}
