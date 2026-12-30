package com.faxel.app.playback

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import android.os.Process
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.faxel.app.data.FlashFinder
import com.faxel.app.data.Prefs
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlin.math.max
import kotlin.math.min

/**
 * Alerte flashs pendant la lecture : la vidéo est examinée en arrière-plan, en avance sur l'image affichée, et les
 * passages trouvés sont assombris. Le résultat est gardé : une vidéo n'est examinée qu'une fois.
 */
object FlashGuard {
    var spans by mutableStateOf<List<FlashFinder.Span>>(emptyList())
        private set
    /** Toute la vidéo a été examinée. */
    var done by mutableStateOf(false)
        private set

    private const val CHUNK = 20.0
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var turn = 0

    fun isFlashing(seconds: Double): Boolean = spans.any { seconds >= it.start - 0.2 && seconds <= it.end }

    /** `from` (s) : là où commence la lecture ; on examine d'abord ce qui va être vu. */
    fun start(context: Context, file: File, from: Double) {
        stop()
        if (!Prefs.flashAlert.value) return
        val mine = turn
        val store = File(File(context.cacheDir, "flashs").apply { mkdirs() }, "${(file.name + file.length()).hashCode()}.json")
        Thread {
            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
            fun show(found: List<FlashFinder.Span>, over: Boolean) = main.post {
                if (turn == mine) {
                    spans = found
                    done = over
                }
            }
            val known = read(store)
            if (known != null) {
                show(known, true)
                return@Thread
            }
            val length = runCatching {
                android.media.MediaMetadataRetriever().run {
                    setDataSource(file.absolutePath)
                    (extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L).also { release() }
                }
            }.getOrDefault(0L) / 1000.0
            if (length <= 1) return@Thread
            val count = (length / CHUNK).toInt() + 1
            val first = (max(0.0, from) / CHUNK).toInt().coerceIn(0, count - 1)
            var all = emptyList<FlashFinder.Span>()
            for (k in 0 until count) {
                if (turn != mine) return@Thread
                val at = ((first + k) % count) * CHUNK
                // Une seconde de plus de chaque côté : un passage à cheval sur deux morceaux n'est pas manqué.
                val found = runCatching { examine(file, max(0.0, at - 1), min(length, at + CHUNK + 1)) { turn != mine } }.getOrNull() ?: return@Thread
                all = FlashFinder.merge(all + found)
                show(all, false)
            }
            if (turn != mine) return@Thread
            runCatching {
                val list = JSONArray()
                all.forEach { list.put(JSONArray().put(it.start).put(it.end)) }
                store.writeText(JSONObject().put("spans", list).toString())
            }
            show(all, true)
        }.apply { isDaemon = true; name = "flashs" }.start()
    }

    fun stop() {
        turn++
        spans = emptyList()
        done = false
    }

    private fun read(store: File): List<FlashFinder.Span>? = runCatching {
        val list = JSONObject(store.readText()).getJSONArray("spans")
        (0 until list.length()).map { list.getJSONArray(it) }.map { FlashFinder.Span(it.getDouble(0), it.getDouble(1)) }
    }.getOrNull()

    /** Un morceau de la vidéo : chaque image décodée est lue en 16 × 9 points. */
    private fun examine(file: File, start: Double, end: Double, stopped: () -> Boolean): List<FlashFinder.Span> {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(file.absolutePath)
            val track = (0 until extractor.trackCount).first { extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME).orEmpty().startsWith("video/") }
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            format.setInteger(MediaFormat.KEY_COLOR_FORMAT, android.media.MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible)
            val decoder = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec = decoder
            decoder.configure(format, null, null, 0)
            decoder.start()
            extractor.seekTo((start * 1_000_000).toLong(), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val finder = FlashFinder(144)
            val cells = IntArray(144)
            val info = MediaCodec.BufferInfo()
            var fed = false
            var due = -1.0
            while (!stopped()) {
                if (!fed) {
                    val input = decoder.dequeueInputBuffer(5_000)
                    if (input >= 0) {
                        val size = extractor.readSampleData(decoder.getInputBuffer(input)!!, 0)
                        if (size < 0 || extractor.sampleTime > (end * 1_000_000).toLong()) {
                            decoder.queueInputBuffer(input, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            fed = true
                        } else {
                            decoder.queueInputBuffer(input, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val output = decoder.dequeueOutputBuffer(info, 5_000)
                if (output < 0) continue
                val time = info.presentationTimeUs / 1_000_000.0
                // 30 images par seconde suffisent (une vidéo à 60 est lue une image sur deux).
                if (info.size > 0 && time >= start && time >= due) {
                    due = time + 1.0 / 31
                    decoder.getOutputImage(output)?.use { image ->
                        val plane = image.planes[0]
                        val crop = image.cropRect
                        for (y in 0 until 9) for (x in 0 until 16) {
                            // Neuf points par case : assez pour une moyenne, sans lire toute l'image.
                            var sum = 0
                            for (k in 0 until 9) {
                                val px = crop.left + (crop.width() * (x * 3 + k % 3) + crop.width() / 2) / 48
                                val py = crop.top + (crop.height() * (y * 3 + k / 3) + crop.height() / 2) / 27
                                sum += plane.buffer.get(py * plane.rowStride + px * plane.pixelStride).toInt() and 0xFF
                            }
                            // Noir et blanc de la télévision (16-235) ramenés à 0-255.
                            cells[y * 16 + x] = ((sum / 9 - 16) * 255 / 219).coerceIn(0, 255)
                        }
                    }
                    finder.feed(time, cells)
                }
                decoder.releaseOutputBuffer(output, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
            }
            return finder.spans
        } finally {
            runCatching { codec?.stop() }
            runCatching { codec?.release() }
            extractor.release()
        }
    }
}
