package com.faxel.app.data

import android.content.Context
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.faxel.app.engine.Engine
import com.faxel.app.playback.VideoState
import java.io.File

/**
 * Bibliothèque de reconnaissance : chaque morceau de Cinevo est « écouté » une fois, puis reconnu en quelques
 * secondes, au micro, même sans Internet.
 *
 * Elle se remplit toute seule, peu à peu, quand le téléphone est tranquille ; et à pleine vitesse quand l'écran
 * « Reconnaître un morceau » est ouvert, même en mode économie d'énergie.
 */
object SoundLibrary {
    /** Morceaux reconnaissables maintenant. */
    var count by mutableIntStateOf(0); private set
    /** Morceaux de Cinevo qui pourraient l'être. */
    var wanted by mutableIntStateOf(0); private set
    var indexing by mutableStateOf(false); private set
    /** En pause : le téléphone est trop chaud. */
    var cooling by mutableStateOf(false); private set
    /** Fichiers dont Android ne sait pas lire le son. */
    var unreadable by mutableIntStateOf(0); private set

    /** L'écran de reconnaissance est ouvert : on ne fait pas attendre. */
    @Volatile var urgent = false

    private val main = Handler(Looper.getMainLooper())
    private var store: SoundStore? = null
    @Volatile private var running = false
    @Volatile private var cancelled = false
    /** Fichiers illisibles, à ne pas réessayer sans cesse. */
    private val failed = HashSet<String>()

    @Synchronized
    private fun store(context: Context): SoundStore = store ?: SoundStore(File(context.filesDir, "soundprint2")).also {
        store = it
        // Ancienne version de la bibliothèque : illisible avec la nouvelle empreinte, on libère la place.
        File(context.filesDir, "soundprint").deleteRecursively()
    }

    fun stop() { cancelled = true }

    /** Écoute les nouveaux morceaux, et oublie ceux qui ont disparu. À appeler sur le fil principal. */
    fun refresh(context: Context, entries: List<Entry>) {
        if (running) return
        val songs = entries.filter { it.exists && !it.isFolder && it.path.isNotBlank() && (it.isAudio || (it.duration ?: 0.0) in 1.0..600.0) }
        wanted = songs.size
        running = true
        cancelled = false
        val app = context.applicationContext
        Thread({
            // Les sons d'abord, et les derniers ajoutés en premier : ce sont eux qu'on essaie de reconnaître.
            runCatching { fill(app, songs.sortedWith(compareByDescending<Entry> { it.isAudio }.thenByDescending { it.added })) }
            main.post { indexing = false; cooling = false; running = false }
        }, "sound-library").apply { priority = Thread.MIN_PRIORITY; isDaemon = true }.start()
    }

    private fun fill(context: Context, songs: List<Entry>) {
        val store = store(context)
        val known = store.known().associateBy { it.path }
        val paths = songs.mapTo(HashSet()) { it.path }
        known.values.filter { it.path !in paths }.forEach { store.forget(it.number) }
        val missing = songs.filter { it.path !in failed && known[it.path]?.size != File(it.path).length() }
        publish(store)
        if (missing.isEmpty()) return
        main.post { indexing = true }
        var listened = 0
        for (entry in missing) {
            // Sans l'écran ouvert : quelques morceaux à la fois, et seulement si le téléphone n'a rien de mieux à faire.
            while (true) {
                if (cancelled) return
                val hot = isHot(context)
                if (!urgent && (hot || listened >= 60 || isTired(context))) return
                if (!hot) break
                main.post { cooling = true }
                Thread.sleep(5_000)
            }
            main.post { cooling = false }
            val file = File(entry.path)
            val samples = SoundPrint.decode(file) { cancelled }
            if (cancelled) return
            val number = store.reserve()
            val prints = if (samples != null && samples.size > Fingerprint.RATE * 5) Fingerprint.ofSong(samples, number) else LongArray(0)
            if (prints.isEmpty()) {
                failed.add(entry.path)
                main.post { unreadable = failed.size }
            } else {
                store.add(SoundStore.Item(number, entry.path, entry.title, file.length(), entry.thumbnail), prints)
                publish(store)
            }
            listened++
            if (!urgent) Thread.sleep(1_500)
        }
    }

    private fun publish(store: SoundStore) {
        val known = store.known().size
        main.post { count = known }
    }

    private fun power(context: Context) = context.getSystemService(Context.POWER_SERVICE) as PowerManager

    private fun isHot(context: Context) = Build.VERSION.SDK_INT >= 29 && power(context).currentThermalStatus >= PowerManager.THERMAL_STATUS_SEVERE

    /** Économie d'énergie, batterie basse, app occupée ou à l'arrière-plan, téléphone tiède : on verra plus tard. */
    private fun isTired(context: Context): Boolean {
        val battery = context.getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
        val low = battery != null && !battery.isCharging && battery.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) in 1..29
        val warm = Build.VERSION.SDK_INT >= 29 && power(context).currentThermalStatus >= PowerManager.THERMAL_STATUS_LIGHT
        return low || warm || power(context).isPowerSaveMode || !Engine.foreground || VideoState.isPlaying || Engine.jobs.any { it.active }
    }

    /** Cherche un extrait (mono 16 kHz). À appeler hors du fil principal. */
    fun find(context: Context, samples: FloatArray): SoundStore.Found? = store(context).find(samples)
}
