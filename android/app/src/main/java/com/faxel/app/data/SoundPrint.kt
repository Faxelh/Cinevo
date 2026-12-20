package com.faxel.app.data

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.PowerManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONArray
import org.json.JSONObject
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.LongBuffer
import java.nio.channels.FileChannel
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.sin

/**
 * Empreinte sonore maison (même principe que Shazam, sans Shazam).
 *
 * Le son est découpé en tranches de 128 ms ; dans chaque tranche on garde les fréquences les plus
 * fortes (les « pics »). Deux pics proches forment une empreinte : (fréquence 1, fréquence 2, écart).
 * Elles résistent au bruit et au volume : quelques secondes au micro retrouvent les mêmes empreintes,
 * au même rythme, que le morceau d'origine.
 */
object SoundPrint {
    const val RATE = 16_000
    private const val FFT = 2048
    const val HOP = 1024
    private const val LOW_BIN = 20
    private val BANDS = intArrayOf(20, 60, 110, 180, 280, 400, 520)
    private const val FAN_OUT = 3
    private const val MAX_GAP = 40

    val frameSeconds: Double get() = HOP.toDouble() / RATE

    private val window = DoubleArray(FFT) { 0.5 - 0.5 * cos(2 * PI * it / (FFT - 1)) }
    private val cosTable = DoubleArray(FFT / 2) { cos(-2 * PI * it / FFT) }
    private val sinTable = DoubleArray(FFT / 2) { sin(-2 * PI * it / FFT) }

    /** Empreintes d'un son mono 16 kHz, rangées (empreinte 24 bits) << 16 | tranche. */
    fun hashes(samples: FloatArray): LongArray {
        val peaks = peaks(samples)
        val out = ArrayList<Long>(peaks.size * FAN_OUT / 2 + 16)
        for (i in peaks.indices step 1) {
            val (time, bin) = peaks[i]
            var paired = 0
            var next = i + 1
            while (next < peaks.size && paired < FAN_OUT) {
                val (t2, b2) = peaks[next]
                val gap = t2 - time
                if (gap > MAX_GAP) break
                if (gap >= 1 && abs(b2 - bin) < 160) {
                    val f1 = ((bin - LOW_BIN) and 0x1FF).toLong()
                    val f2 = ((b2 - LOW_BIN) and 0x1FF).toLong()
                    val hash = (f1 shl 15) or (f2 shl 6) or (gap and 0x3F).toLong()
                    out.add((hash shl 16) or (time.coerceAtMost(65_535)).toLong())
                    paired++
                }
                next++
            }
        }
        return out.toLongArray()
    }

    private fun peaks(samples: FloatArray): List<Pair<Int, Int>> {
        if (samples.size < FFT) return emptyList()
        val re = DoubleArray(FFT)
        val im = DoubleArray(FFT)
        val result = ArrayList<Pair<Int, Int>>()
        var time = 0
        var start = 0
        val found = IntArray(BANDS.size - 1)
        val levels = DoubleArray(BANDS.size - 1)
        while (start + FFT <= samples.size && time < 65_000) {
            for (k in 0 until FFT) { re[k] = samples[start + k] * window[k]; im[k] = 0.0 }
            fft(re, im)
            var total = 0.0
            for (band in 0 until BANDS.size - 1) {
                var best = BANDS[band]
                var level = 0.0
                for (bin in BANDS[band] until BANDS[band + 1]) {
                    val m = re[bin] * re[bin] + im[bin] * im[bin]
                    if (m > level) { level = m; best = bin }
                }
                found[band] = best
                levels[band] = log10(level + 1e-10)
                total += levels[band]
            }
            val average = total / levels.size
            for (band in levels.indices) {
                if (levels[band] > average && levels[band] > -4.0) result.add(time to found[band])
            }
            time++
            start += HOP
        }
        return result
    }

    /** FFT en place (radix 2). */
    private fun fft(re: DoubleArray, im: DoubleArray) {
        val n = re.size
        var j = 0
        for (i in 1 until n) {
            var bit = n shr 1
            while (j and bit != 0) { j = j xor bit; bit = bit shr 1 }
            j = j xor bit
            if (i < j) {
                val tr = re[i]; re[i] = re[j]; re[j] = tr
                val ti = im[i]; im[i] = im[j]; im[j] = ti
            }
        }
        var size = 2
        while (size <= n) {
            val halfSize = size / 2
            val step = n / size
            var i = 0
            while (i < n) {
                var k = 0
                for (m in i until i + halfSize) {
                    val c = cosTable[k]; val s = sinTable[k]
                    val tr = re[m + halfSize] * c - im[m + halfSize] * s
                    val ti = re[m + halfSize] * s + im[m + halfSize] * c
                    re[m + halfSize] = re[m] - tr; im[m + halfSize] = im[m] - ti
                    re[m] += tr; im[m] += ti
                    k += step
                }
                i += size
            }
            size *= 2
        }
    }

    /** Son mono 16 kHz d'un fichier audio ou vidéo, de `startMs`, sur `maxMs` au plus. */
    fun decode(file: File, startMs: Long = 0, maxMs: Long = 420_000, cancelled: () -> Boolean = { false }): FloatArray? {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(file.absolutePath)
            var trackIndex = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                if (f.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) { trackIndex = i; format = f; break }
            }
            val track = format ?: return null
            extractor.selectTrack(trackIndex)
            if (startMs > 0) extractor.seekTo(startMs * 1000, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val mime = track.getString(MediaFormat.KEY_MIME) ?: return null
            var rate = track.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = track.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(track, null, null, 0)
            codec.start()
            val limit = (RATE * maxMs / 1000).toInt()
            val out = FloatArray(limit)
            var count = 0
            var position = 0.0
            var stride = rate.toDouble() / RATE
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            var guard = 0
            while (!outputDone && count < limit) {
                if (cancelled()) return null
                if (!inputDone) {
                    val index = codec.dequeueInputBuffer(10_000)
                    if (index >= 0) {
                        val buffer = codec.getInputBuffer(index)
                        val size = if (buffer != null) extractor.readSampleData(buffer, 0) else -1
                        if (size < 0) {
                            codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val index = codec.dequeueOutputBuffer(info, 10_000)
                if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val f = codec.outputFormat
                    rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                    stride = rate.toDouble() / RATE
                } else if (index >= 0) {
                    guard = 0
                    val buffer = codec.getOutputBuffer(index)
                    val skip = startMs > 0 && info.presentationTimeUs < startMs * 1000
                    if (buffer != null && info.size > 0 && !skip) {
                        val shorts = buffer.order(ByteOrder.nativeOrder()).asShortBuffer()
                        val frames = info.size / 2 / channels
                        // Rééchantillonnage simple vers 16 kHz (largement suffisant pour l'empreinte).
                        while (position < frames && count < limit) {
                            val f = position.toInt()
                            var mixed = 0f
                            for (c in 0 until channels) mixed += shorts.get(f * channels + c) / 32_768f
                            out[count++] = mixed / channels
                            position += stride
                        }
                        position -= frames
                    }
                    codec.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                } else if (inputDone && ++guard > 300) {
                    break
                }
            }
            return out.copyOf(count)
        } catch (_: Exception) {
            return null
        } finally {
            try { codec?.stop() } catch (_: Exception) {}
            try { codec?.release() } catch (_: Exception) {}
            try { extractor.release() } catch (_: Exception) {}
        }
    }
}

/**
 * Bibliothèque d'empreintes : chaque morceau de Cinevo est « écouté » une fois, puis reconnu en
 * quelques secondes, au micro ou dans le son d'une vidéo, même sans Internet.
 */
object SoundLibrary {
    data class Item(val number: Int, val path: String, val title: String, val size: Long, val thumbnail: String?)
    data class Match(val item: Item, val score: Int, val position: Double)

    var indexing by mutableStateOf(false); private set
    var done by mutableIntStateOf(0); private set
    var total by mutableIntStateOf(0); private set
    var count by mutableIntStateOf(0); private set

    private var items: Map<Int, Item> = emptyMap()
    private var index: LongBuffer? = null
    @Volatile private var cancelled = false
    private var loaded = false

    private fun folder(context: Context) = File(context.filesDir, "soundprint").apply { File(this, "songs").mkdirs() }

    @Synchronized
    fun load(context: Context) {
        if (loaded) return
        loaded = true
        val dir = folder(context)
        items = runCatching {
            val array = JSONArray(File(dir, "manifest.json").readText())
            (0 until array.length()).map { array.getJSONObject(it) }.map {
                Item(it.getInt("n"), it.getString("p"), it.optString("t"), it.optLong("s", -1), it.optString("i").ifBlank { null })
            }.associateBy { it.number }
        }.getOrDefault(emptyMap())
        index = map(File(dir, "index.bin"))
        count = items.size
    }

    private fun map(file: File): LongBuffer? = runCatching {
        if (!file.exists() || file.length() < 8) return null
        RandomAccessFile(file, "r").use { raf ->
            raf.channel.map(FileChannel.MapMode.READ_ONLY, 0, file.length()).order(ByteOrder.BIG_ENDIAN).asLongBuffer()
        }
    }.getOrNull()

    fun cancel() { cancelled = true }

    /** Écoute les nouveaux morceaux (et oublie ceux qui ont disparu), en tâche de fond. */
    fun update(context: Context, entries: List<Entry>) {
        load(context)
        if (indexing) return
        val wanted = entries.filter { it.exists && !it.isFolder && it.path.isNotBlank() &&
            (it.isAudio || ((it.duration ?: 0.0) in 1.0..600.0)) }
        val known = items.values.associateBy { it.path }
        val paths = wanted.map { it.path }.toSet()
        val removed = items.values.filter { it.path !in paths }
        val missing = wanted.filter { e ->
            val item = known[e.path] ?: return@filter true
            val size = File(e.path).length()
            item.size != size
        }
        if (missing.isEmpty() && removed.isEmpty()) return
        indexing = true
        done = 0
        total = missing.size
        cancelled = false
        val app = context.applicationContext
        Thread {
            val dir = folder(app)
            val current = items.toMutableMap()
            removed.forEach { current.remove(it.number); File(dir, "songs/${it.number}.bin").delete() }
            var next = (current.keys.maxOrNull() ?: 0)
            val power = app.getSystemService(Context.POWER_SERVICE) as PowerManager
            for (entry in missing) {
                if (cancelled) break
                // Pas de travail lourd si le téléphone chauffe ou économise sa batterie.
                if (power.isPowerSaveMode) break
                if (android.os.Build.VERSION.SDK_INT >= 29 && power.currentThermalStatus >= PowerManager.THERMAL_STATUS_SEVERE) break
                current.values.firstOrNull { it.path == entry.path }?.let { current.remove(it.number) }
                val samples = SoundPrint.decode(File(entry.path)) { cancelled }
                if (samples == null || samples.size < SoundPrint.RATE * 5) { done++; continue }
                next = if (next >= 65_535) 1 else next + 1
                val number = next
                val hashes = SoundPrint.hashes(samples)
                runCatching {
                    DataOutputStream(File(dir, "songs/$number.bin").outputStream().buffered()).use { out ->
                        for (h in hashes) out.writeLong(((h ushr 16) shl 32) or (number.toLong() shl 16) or (h and 0xFFFF))
                    }
                }
                current[number] = Item(number, entry.path, entry.title, File(entry.path).length(), entry.thumbnail)
                done++
            }
            // Fusion : une seule liste triée, cherchée par dichotomie.
            val files = current.keys.map { File(dir, "songs/$it.bin") }.filter { it.exists() }
            val sorted = LongArray(files.sumOf { (it.length() / 8).toInt() })
            var filled = 0
            for (file in files) {
                runCatching {
                    DataInputStream(file.inputStream().buffered()).use { input ->
                        repeat((file.length() / 8).toInt()) { if (filled < sorted.size) sorted[filled++] = input.readLong() }
                    }
                }
            }
            sorted.sort(0, filled)
            val indexFile = File(dir, "index.bin")
            runCatching {
                val temp = File(dir, "index.tmp")
                DataOutputStream(temp.outputStream().buffered(1 shl 16)).use { out ->
                    for (i in 0 until filled) out.writeLong(sorted[i])
                }
                temp.renameTo(indexFile)
            }
            val manifest = JSONArray()
            current.values.forEach {
                manifest.put(JSONObject().put("n", it.number).put("p", it.path).put("t", it.title).put("s", it.size).put("i", it.thumbnail ?: ""))
            }
            runCatching { File(dir, "manifest.json").writeText(manifest.toString()) }
            synchronized(this) {
                items = current
                index = map(indexFile)
            }
            android.os.Handler(android.os.Looper.getMainLooper()).post {
                count = current.size
                indexing = false
            }
        }.apply { priority = Thread.MIN_PRIORITY; isDaemon = true }.start()
    }

    /** Cherche un extrait (mono 16 kHz). À appeler hors du fil principal. */
    fun find(samples: FloatArray): Match? {
        val list: LongBuffer
        val known: Map<Int, Item>
        synchronized(this) {
            list = index?.duplicate() ?: return null
            known = items
        }
        val query = SoundPrint.hashes(samples)
        if (query.size < 20) return null
        val n = list.limit()
        val votes = HashMap<Long, Int>()
        for (q in query) {
            val hash = q ushr 16
            val time = (q and 0xFFFF).toInt()
            val key = hash shl 32
            var low = 0
            var high = n
            while (low < high) {
                val mid = (low + high) ushr 1
                if (list.get(mid) < key) low = mid + 1 else high = mid
            }
            var position = low
            var seen = 0
            while (position < n && seen < 400) {
                val value = list.get(position)
                if (value ushr 32 != hash) break
                val number = ((value ushr 16) and 0xFFFF)
                val offset = (((value and 0xFFFF).toInt() - time + 32_768) and 0xFFFF).toLong()
                val vote = (number shl 16) or offset
                votes[vote] = (votes[vote] ?: 0) + 1
                position++
                seen++
            }
        }
        // Le bon morceau accumule beaucoup d'empreintes au même décalage ; le hasard, non.
        val bestPerSong = HashMap<Int, Pair<Int, Int>>()
        for ((vote, score) in votes) {
            val number = (vote ushr 16).toInt()
            if (score > (bestPerSong[number]?.first ?: 0)) bestPerSong[number] = score to ((vote and 0xFFFF).toInt() - 32_768)
        }
        val ranked = bestPerSong.entries.sortedByDescending { it.value.first }
        val best = ranked.firstOrNull() ?: return null
        if (best.value.first < 9) return null
        val second = ranked.getOrNull(1)?.value?.first ?: 0
        if (best.value.first < second * 2 + 3) return null
        val item = known[best.key] ?: return null
        return Match(item, best.value.first, maxOf(0.0, best.value.second * SoundPrint.frameSeconds))
    }
}
