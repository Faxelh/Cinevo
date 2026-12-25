package com.faxel.app.data

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.sin

/**
 * Empreinte sonore des génériques : « Passer l'intro », « Passer le récapitulatif ». Pour reconnaître un morceau au
 * micro, voir [Fingerprint].
 *
 * Le son est découpé en tranches de 128 ms ; dans chaque tranche on garde les fréquences les plus
 * fortes (les « pics »). Deux pics proches forment une empreinte : (fréquence 1, fréquence 2, écart).
 * Deux épisodes qui partagent un générique partagent aussi ces empreintes, au même rythme.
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
            val sound = Downsampler(out, rate)
            var float = false
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            var guard = 0
            while (!outputDone && !sound.full) {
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
                    sound.setRate(rate)
                    // Certains formats (FLAC 24 bits) sortent en nombres à virgule.
                    float = f.containsKey(MediaFormat.KEY_PCM_ENCODING) && f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                } else if (index >= 0) {
                    guard = 0
                    val buffer = codec.getOutputBuffer(index)
                    val skip = startMs > 0 && info.presentationTimeUs < startMs * 1000
                    if (buffer != null && info.size > 0 && !skip) {
                        buffer.position(info.offset)
                        buffer.limit(info.offset + info.size)
                        buffer.order(ByteOrder.nativeOrder())
                        val floats = if (float) buffer.asFloatBuffer() else null
                        val shorts = if (float) null else buffer.asShortBuffer()
                        val frames = info.size / (if (float) 4 else 2) / channels
                        for (f in 0 until frames) {
                            var mixed = 0f
                            for (c in 0 until channels) mixed += floats?.get(f * channels + c) ?: (shorts!!.get(f * channels + c) / 32_768f)
                            sound.add(mixed / channels)
                        }
                    }
                    codec.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                } else if (inputDone && ++guard > 300) {
                    break
                }
            }
            return out.copyOf(sound.count)
        } catch (_: Exception) {
            return null
        } finally {
            try { codec?.stop() } catch (_: Exception) {}
            try { codec?.release() } catch (_: Exception) {}
            try { extractor.release() } catch (_: Exception) {}
        }
    }
}
