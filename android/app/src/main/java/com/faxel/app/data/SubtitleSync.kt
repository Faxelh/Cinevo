package com.faxel.app.data

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.nio.ByteOrder
import kotlin.math.ln
import kotlin.math.sqrt

/**
 * Synchronisation automatique des sous-titres.
 *
 * On relève, dix fois par seconde, où l'on entend de la voix dans la bande son (énergie des aigus
 * de la parole, comparée au niveau moyen des 30 secondes autour). On fait ensuite glisser les
 * sous-titres de −20 s à +20 s et on garde le décalage où les répliques tombent le plus souvent
 * sur de la voix, et le moins souvent sur du silence.
 */
object SubtitleSync {
    private const val RATE = 8_000
    private const val STEP = RATE / 10           // une valeur toutes les 100 ms
    private const val MAX_SECONDS = 1_800        // 30 minutes suffisent pour un décalage constant
    private const val RANGE = 200                // ±20 s

    data class Result(val delayMs: Long, val confidence: Double)

    /** Décalage à appliquer (ms, positif = sous-titres plus tard), ou null si rien de fiable. */
    fun find(video: File, cues: List<SubtitleFormat.Cue>, cancelled: () -> Boolean = { false }): Result? {
        if (cues.size < 8) return null
        val envelope = envelope(video, cancelled) ?: return null
        if (envelope.size < 600) return null
        return bestOffset(cues, voiced(envelope))
    }

    /** Parole probable (0/1) à 10 Hz, à partir de l'énergie comparée à son voisinage. */
    private fun voiced(env: DoubleArray): BooleanArray {
        val logs = DoubleArray(env.size) { ln(env[it] + 1e-9) }
        val prefix = DoubleArray(logs.size + 1)
        for (i in logs.indices) prefix[i + 1] = prefix[i] + logs[i]
        val half = 150
        return BooleanArray(logs.size) { i ->
            val from = maxOf(0, i - half)
            val to = minOf(logs.size, i + half)
            val mean = (prefix[to] - prefix[from]) / (to - from)
            logs[i] > mean + 0.35
        }
    }

    private fun bestOffset(cues: List<SubtitleFormat.Cue>, voice: BooleanArray): Result? {
        val n = voice.size
        val cue = BooleanArray(n)
        for (c in cues) {
            val a = (c.start / 100).toInt().coerceIn(0, n)
            val b = (c.end / 100).toInt().coerceIn(0, n)
            for (i in a until b) cue[i] = true
        }
        val total = cue.count { it }
        if (total < 100) return null
        val scores = DoubleArray(2 * RANGE + 1)
        for (k in -RANGE..RANGE) {
            var score = 0.0
            for (i in 0 until n) {
                if (!cue[i]) continue
                val j = i + k
                if (j < 0 || j >= n) continue
                score += if (voice[j]) 1.0 else -0.6
            }
            scores[k + RANGE] = score / total
        }
        var best = 0
        for (i in scores.indices) if (scores[i] > scores[best]) best = i
        val mean = scores.average()
        val spread = sqrt(scores.sumOf { (it - mean) * (it - mean) } / scores.size).coerceAtLeast(1e-6)
        val confidence = (scores[best] - mean) / spread
        if (confidence < 2.5) return null
        return Result((best - RANGE) * 100L, confidence)
    }

    /** Énergie de la voix (son dérivé : les basses de la musique comptent peu) toutes les 100 ms. */
    private fun envelope(video: File, cancelled: () -> Boolean): DoubleArray? {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(video.absolutePath)
            var trackIndex = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                if (f.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) { trackIndex = i; format = f; break }
            }
            val track = format ?: return null
            extractor.selectTrack(trackIndex)
            val mime = track.getString(MediaFormat.KEY_MIME) ?: return null
            var rate = track.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = track.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(track, null, null, 0)
            codec.start()
            val maxSlots = MAX_SECONDS * 10
            val out = ArrayList<Double>(maxSlots)
            var stride = rate.toDouble() / RATE
            var position = 0.0
            var previous = 0f
            var sum = 0.0
            var counted = 0
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            var idle = 0
            while (!outputDone && out.size < maxSlots) {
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
                    rate = codec.outputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    channels = codec.outputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                    stride = rate.toDouble() / RATE
                } else if (index >= 0) {
                    idle = 0
                    val buffer = codec.getOutputBuffer(index)
                    if (buffer != null && info.size > 0) {
                        val shorts = buffer.order(ByteOrder.nativeOrder()).asShortBuffer()
                        val frames = info.size / 2 / channels
                        while (position < frames && out.size < maxSlots) {
                            val f = position.toInt()
                            var mixed = 0f
                            for (c in 0 until channels) mixed += shorts.get(f * channels + c) / 32_768f
                            mixed /= channels
                            val diff = mixed - previous
                            previous = mixed
                            sum += diff * diff
                            if (++counted >= STEP) {
                                out.add(sum / counted)
                                sum = 0.0
                                counted = 0
                            }
                            position += stride
                        }
                        position -= frames
                    }
                    codec.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                } else if (inputDone && ++idle > 300) {
                    break
                }
            }
            return out.toDoubleArray()
        } catch (_: Exception) {
            return null
        } finally {
            try { codec?.stop() } catch (_: Exception) {}
            try { codec?.release() } catch (_: Exception) {}
            try { extractor.release() } catch (_: Exception) {}
        }
    }
}
