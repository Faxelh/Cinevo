package com.faxel.app.data

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.min

/**
 * Trouve automatiquement le générique d'une série, comme le « Passer l'intro » de Netflix.
 *
 * Deux épisodes d'une même série partagent exactement la même intro. On relève la courbe du
 * niveau sonore du début de deux épisodes, puis on cherche le plus long passage où les deux
 * courbes se ressemblent : la musique du générique est identique d'un épisode à l'autre,
 * alors que les dialogues, eux, sont tous différents.
 */
object IntroFinder {

    private const val RATE = 8_000          // suffisant pour une courbe de niveau
    private const val STEP_MS = 250L        // une valeur toutes les 250 ms
    private const val LOOKAHEAD_MS = 480_000L   // une intro n'est jamais après 8 minutes
    private const val SHORTEST_MS = 10_000L
    private const val LONGEST_MS = 200_000L
    private const val TOLERANCE = 0.42

    /**
     * Début et fin de l'intro en millisecondes, ou null si rien de convaincant.
     *
     * Empreinte sonore (la même technique que la reconnaissance de morceaux) des 8 premières
     * minutes des deux épisodes : les empreintes du générique tombent toutes avec le même
     * décalage et se suivent sans trou. Le plus gros paquet aligné, c'est l'intro.
     * (L'ancienne comparaison du volume sonore se laissait tromper par un silence ou un dialogue.)
     */
    fun common(first: File, second: File): LongArray? {
        val a = SoundPrint.decode(first, 0, LOOKAHEAD_MS) ?: return null
        if (a.size < SoundPrint.RATE * 30) return null
        val b = SoundPrint.decode(second, 0, LOOKAHEAD_MS) ?: return null
        if (b.size < SoundPrint.RATE * 30) return null
        return matchPrints(SoundPrint.hashes(a), SoundPrint.hashes(b))
    }

    private fun matchPrints(a: LongArray, b: LongArray): LongArray? {
        if (a.size < 50 || b.size < 50) return null
        val table = HashMap<Long, MutableList<Int>>()
        for (item in b) table.getOrPut(item ushr 16) { ArrayList(2) }.add((item and 0xFFFF).toInt())
        val votes = HashMap<Int, Int>()
        val times = ArrayList<Int>()
        val offsets = ArrayList<Int>()
        for (item in a) {
            val list = table[item ushr 16] ?: continue
            if (list.size > 40) continue          // empreinte trop banale
            val time = (item and 0xFFFF).toInt()
            for (other in list) {
                val offset = time - other
                votes[offset] = (votes[offset] ?: 0) + 1
                times += time
                offsets += offset
            }
        }
        val frame = SoundPrint.frameSeconds
        val gap = (4 / frame).toInt()
        var bestStart = 0
        var bestEnd = 0
        var bestCount = 0
        for ((offset, _) in votes.entries.sortedByDescending { it.value }.take(3)) {
            val aligned = times.indices.filter { abs(offsets[it] - offset) <= 1 }.map { times[it] }.sorted()
            if (aligned.isEmpty()) continue
            var start = aligned[0]
            var last = aligned[0]
            var count = 1
            fun close() {
                val duration = (last - start) * frame
                // Un vrai générique donne des dizaines d'empreintes communes par seconde ; le hasard, non.
                if (duration >= SHORTEST_MS / 1000.0 && duration <= LONGEST_MS / 1000.0 && count / duration >= 5 && count > bestCount) {
                    bestStart = start; bestEnd = last; bestCount = count
                }
            }
            for (time in aligned.drop(1)) {
                if (time - last > gap) { close(); start = time; count = 0 }
                last = time
                count++
            }
            close()
        }
        if (bestCount < 60) return null
        var start = (bestStart * frame * 1000).toLong()
        val end = (bestEnd * frame * 1000).toLong() + 500
        if (start > 300_000L) return null
        if (start < 2_000L) start = 0
        return longArrayOf(start, min(end, LOOKAHEAD_MS))
    }

    /** Courbe du niveau sonore du début, mise à l'échelle pour comparer deux mixages. */
    private fun shape(video: File): DoubleArray? {
        val levels = levels(video) ?: return null
        if (levels.isEmpty()) return null
        val average = levels.average()
        if (average <= 0.0005) return null
        return DoubleArray(levels.size) { min(levels[it] / average, 4.0) }
    }

    /** Niveau sonore moyen par tranche de 250 ms, sur les 8 premières minutes. */
    private fun levels(video: File): DoubleArray? {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(video.absolutePath)
            var trackIndex = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                if (f.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) {
                    trackIndex = i
                    format = f
                    break
                }
            }
            val track = format ?: return null
            extractor.selectTrack(trackIndex)
            val mime = track.getString(MediaFormat.KEY_MIME) ?: return null
            val rate = track.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            val channels = track.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(track, null, null, 0)
            codec.start()

            val stride = rate.toDouble() / RATE
            val perSlot = (RATE * STEP_MS / 1000).toInt()
            val maxSlots = (LOOKAHEAD_MS / STEP_MS).toInt()
            val out = ArrayList<Double>(maxSlots)
            var sum = 0.0
            var counted = 0
            var sinceLast = 0.0
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false

            while (!outputDone && out.size < maxSlots) {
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
                if (index >= 0) {
                    val buffer = codec.getOutputBuffer(index)
                    if (buffer != null && info.size > 0) {
                        val shorts = buffer.order(ByteOrder.nativeOrder()).asShortBuffer()
                        val total = info.size / 2
                        var i = 0
                        while (i < total) {
                            var mixed = 0.0
                            for (c in 0 until channels) {
                                if (i + c < total) mixed += shorts.get(i + c) / 32_768.0
                            }
                            mixed /= channels
                            sinceLast += 1.0
                            if (sinceLast >= stride) {
                                sinceLast -= stride
                                sum += mixed * mixed
                                counted++
                                if (counted >= perSlot) {
                                    out.add(Math.sqrt(sum / counted))
                                    sum = 0.0
                                    counted = 0
                                    if (out.size >= maxSlots) break
                                }
                            }
                            i += channels
                        }
                    }
                    codec.releaseOutputBuffer(index, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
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

    /** Le plus long passage commun, en essayant plusieurs décalages entre les deux épisodes. */
    private fun match(a: DoubleArray, b: DoubleArray): LongArray? {
        // ± 150 s : un récapitulatif de longueur variable peut repousser l'intro.
        val slack = (150_000L / STEP_MS).toInt()
        val minRun = (SHORTEST_MS / STEP_MS).toInt()
        val maxRun = (LONGEST_MS / STEP_MS).toInt()
        var bestStart = -1
        var bestLength = 0

        for (offset in -slack..slack) {
            var run = 0
            var runStart = 0
            for (i in a.indices) {
                val j = i + offset
                if (j < 0 || j >= b.size) {
                    run = 0
                    continue
                }
                if (abs(a[i] - b[j]) <= TOLERANCE) {
                    if (run == 0) runStart = i
                    run++
                    if (run > bestLength && run <= maxRun) {
                        bestLength = run
                        bestStart = runStart
                    }
                } else {
                    run = 0
                }
            }
        }

        if (bestLength < minRun || bestStart < 0) return null
        val start = bestStart * STEP_MS
        val end = (bestStart + bestLength) * STEP_MS
        if (start > 300_000L) return null
        return longArrayOf(start, min(end, LOOKAHEAD_MS))
    }
}
