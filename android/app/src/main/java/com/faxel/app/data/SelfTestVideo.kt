package com.faxel.app.data

import android.content.Context
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import java.io.File
import kotlin.math.abs
import kotlin.math.sin
import kotlinx.coroutines.runBlocking

/**
 * Filigrane et compression, de bout en bout, dans le simulateur Android de GitHub : une vidéo est fabriquée avec un logo
 * qui change de coin, l'app doit le trouver seule, l'enlever, puis alléger la vidéo. « ok », ou ce qui ne va pas.
 */
internal object SelfTestVideo {
    private const val WIDTH = 192
    private const val HEIGHT = 336
    private const val RATE = 10
    private const val COUNT = 80

    fun run(context: Context): String = runBlocking {
        val folder = File(context.cacheDir, "essai-video").apply { deleteRecursively(); mkdirs() }
        try {
            val source = File(folder, "source.mp4")
            write(source)
            val look = WatermarkLook.open(context, source) {} ?: return@runBlocking "vidéo illisible"
            if (look.width != WIDTH || look.height != HEIGHT) return@runBlocking "taille ${look.width}×${look.height}"
            if (look.moments.size < 8) return@runBlocking "${look.moments.size} images d'aperçu"
            val found = look.finder.detect()
            if (found.size != 2) return@runBlocking "${found.size} logo(s) trouvé(s) au lieu de 2"
            val cleaner = WatermarkCleaner.learn(context, look, found.map { it.box }, WatermarkMode.ERASE, 0.5f) {} ?: return@runBlocking "rien appris"
            if (cleaner.unsure > 0) return@runBlocking "logo non appris"
            cleaner.preview(look, look.moments.first())
            val clean = File(folder, "propre.mp4")
            VideoPipe.copy(context, source, clean, look.facts, VideoPipe.Plan(3000, false), listOf(WatermarkEffect(cleaner))) {}
            val before = trace(source)
            val after = trace(clean)
            if (before < 50 || after > 16) return@runBlocking "logo mal effacé : ${before.toInt()} puis ${after.toInt()}"

            val light = File(folder, "legere.mp4")
            val limit = source.length() * 0.4
            val outcome = CompressionWork.run(context, source, light, CompressionChoice.Limit(limit), false) {}
            if (outcome != CompressionWork.Outcome.DONE) return@runBlocking "compression : $outcome"
            val length = VideoFacts.of(light)?.source?.duration ?: 0.0
            if (abs(length - COUNT / RATE.toDouble()) > 0.5) return@runBlocking "compression : durée $length"
            if (light.length() > limit * 1.05) return@runBlocking "compression : ${light.length()} octets pour ${limit.toInt()} demandés"
            "ok"
        } finally {
            folder.deleteRecursively()
        }
    }

    private fun corner(k: Int) = if (k < COUNT / 2) 12 to 40 else 106 to 264

    private fun isLogo(x: Int, y: Int) = x in 0 until 72 && y in 0 until 24 && (x / 5) % 2 == 0 && ((y / 5) % 3 != 1 || (x / 10) % 3 == 0)

    private fun back(x: Int, y: Int, k: Int): FloatArray {
        val t = k * 3f
        return floatArrayOf(
            128 + 46 * sin((x + 3 * t) / 19) + 40 * sin((y - 2 * t) / 27), 120 + 50 * sin((x - 2 * t + y) / 31) + 30 * sin((y + 3 * t) / 13),
            140 + 44 * sin((x + y + 2.5f * t) / 23) + 36 * sin((x - 3 * t) / 41),
        )
    }

    private fun color(x: Int, y: Int, k: Int): FloatArray {
        val (left, top) = corner(k)
        val c = back(x, y, k)
        if (isLogo(x - left, y - top)) for (i in 0 until 3) c[i] += (255 - c[i]) * 0.7f
        return c
    }

    private fun write(file: File) {
        val format = MediaFormat.createVideoFormat("video/avc", WIDTH, HEIGHT).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible)
            setInteger(MediaFormat.KEY_BIT_RATE, 3_000_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, RATE)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }
        val codec = MediaCodec.createEncoderByType("video/avc")
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        codec.start()
        val muxer = MediaMuxer(file.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        val info = MediaCodec.BufferInfo()
        var track = -1
        var next = 0
        var done = false
        try {
            while (!done) {
                if (next <= COUNT) {
                    val at = codec.dequeueInputBuffer(10_000)
                    if (at >= 0) {
                        val time = next * 1_000_000L / RATE
                        if (next == COUNT) codec.queueInputBuffer(at, 0, 0, time, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        else {
                            paint(codec.getInputImage(at) ?: error("image d'entrée absente"), next)
                            codec.queueInputBuffer(at, 0, WIDTH * HEIGHT * 3 / 2, time, 0)
                        }
                        next++
                    }
                }
                val out = codec.dequeueOutputBuffer(info, 10_000)
                if (out == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    track = muxer.addTrack(codec.outputFormat)
                    muxer.start()
                } else if (out >= 0) {
                    if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) muxer.writeSampleData(track, codec.getOutputBuffer(out)!!, info)
                    done = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                    codec.releaseOutputBuffer(out, false)
                }
            }
            muxer.stop()
        } finally {
            muxer.release()
            codec.release()
        }
    }

    private fun paint(image: android.media.Image, k: Int) {
        for (plane in 0 until 3) {
            val step = if (plane == 0) 1 else 2
            val p = image.planes[plane]
            for (y in 0 until HEIGHT step step) for (x in 0 until WIDTH step step) {
                val c = color(x, y, k)
                val value = when (plane) {
                    0 -> 16 + 0.257f * c[0] + 0.504f * c[1] + 0.098f * c[2]
                    1 -> 128 - 0.148f * c[0] - 0.291f * c[1] + 0.439f * c[2]
                    else -> 128 + 0.439f * c[0] - 0.368f * c[1] - 0.071f * c[2]
                }
                p.buffer.put(y / step * p.rowStride + x / step * p.pixelStride, value.toInt().coerceIn(0, 255).toByte())
            }
        }
    }

    /** Écart moyen avec le vrai fond sous le logo. */
    private fun trace(file: File): Double {
        val retriever = MediaMetadataRetriever()
        var sum = 0.0
        var points = 0
        try {
            retriever.setDataSource(file.absolutePath)
            for (k in listOf(8, 20, 32, 48, 60, 72)) {
                val image = retriever.getFrameAtTime(k * 1_000_000L / RATE + 20_000, MediaMetadataRetriever.OPTION_CLOSEST) ?: continue
                // Les vieux Android renvoient souvent une autre image que celle demandée : on reconnaît laquelle au décor.
                val real = (0 until COUNT).minByOrNull { j -> gap(image, j) } ?: k
                val (left, top) = corner(real)
                for (y in 0 until 24) for (x in 0 until 72) {
                    if (!isLogo(x, y)) continue
                    val pixel = image.getPixel(left + x, top + y)
                    val c = back(left + x, top + y, real)
                    sum += (abs((pixel shr 16 and 255) - c[0]) + abs((pixel shr 8 and 255) - c[1]) + abs((pixel and 255) - c[2])) / 3
                    points++
                }
            }
        } finally {
            retriever.release()
        }
        return if (points == 0) 999.0 else sum / points
    }

    /** Différence avec l'image `k`, loin des deux coins du logo. */
    private fun gap(image: android.graphics.Bitmap, k: Int): Float {
        var sum = 0f
        for (y in 120 until 230 step 11) for (x in 4 until WIDTH step 13) {
            val pixel = image.getPixel(x, y)
            val c = back(x, y, k)
            sum += abs((pixel shr 16 and 255) - c[0]) + abs((pixel shr 8 and 255) - c[1]) + abs((pixel and 255) - c[2])
        }
        return sum
    }
}
