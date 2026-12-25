package com.faxel.app.data

import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/**
 * Calcul d'une compression : définition, images par seconde et débit à demander, taille annoncée.
 * Le même calcul que CompressionPlan.swift et squeeze.py.
 */
data class CompressionPlan(
    val width: Int, val height: Int, val fps: Double, val video: Int, val audio: Int, val hevc: Boolean, val bytes: Double,
    /** Vraiment plus léger que l'original. */
    val useful: Boolean,
    val possible: Boolean = true,
) {
    /** Vidéo de départ, telle qu'on la regarde. Débits en kb/s. */
    data class Source(
        val width: Int, val height: Int, val fps: Double, val duration: Double, val bytes: Double,
        val video: Double, val audio: Double, val hevc: Boolean = false,
    ) {
        val short get() = min(width, height)
    }

    /** Petit côté voulu (0 : celui de la vidéo), exigence, son (0 : inchangé), images par seconde au plus. */
    enum class Level(val short: Int, val quality: Double, val sound: Double, val fps: Double) {
        LIGHT(480, 0.8, 96.0, 30.0), BALANCED(720, 1.0, 128.0, 60.0), HIGH(1080, 1.35, 160.0, 60.0), SAME(0, 1.1, 0.0, 60.0)
    }

    /** Débit à redemander quand l'encodeur a dépassé la taille voulue. */
    fun again(limit: Double, got: Double): Int = max(60, ((video + audio) * limit / max(got, 1.0) * 0.95 - audio).toInt())

    companion object {
        /** Débit (kb/s) d'une image propre à cette définition. */
        fun need(pixels: Int, fps: Double, hevc: Boolean): Double =
            4500 * (pixels / 2_073_600.0).pow(0.8) * (max(fps, 1.0) / 30).pow(0.5) * (if (hevc) 0.62 else 1.0)

        fun level(source: Source, level: Level, hevc: Boolean): CompressionPlan {
            val (width, height) = size(source, level.short)
            val fps = min(source.fps, level.fps)
            val video = min(need(width * height, fps, hevc) * level.quality, ceiling(source, width, height, fps, hevc))
            return plan(source, width, height, fps, video, min(source.audio, if (level.sound > 0) level.sound else source.audio), hevc)
        }

        /** La meilleure image possible sous [limit] octets. */
        fun fit(source: Source, limit: Double, hevc: Boolean): CompressionPlan {
            val total = limit * 8 * 0.96 / 1000 / max(source.duration, 0.5)
            val fps = min(source.fps, 30.0)
            val audio = min(source.audio, if (total > 800) 128.0 else if (total > 300) 96.0 else 48.0)
            val video = total - audio
            var size = size(source, 0)
            for (short in listOf(source.short) + listOf(1080, 720, 540, 480, 360, 240).filter { it < source.short }) {
                size = size(source, short)
                if (video >= 0.4 * need(size.first * size.second, fps, hevc)) break
            }
            val most = ceiling(source, size.first, size.second, fps, hevc)
            return plan(source, size.first, size.second, fps, min(video, most), audio, hevc, video >= 60)
        }

        private fun even(value: Double) = max(2, (value / 2 + 0.5).toInt() * 2)

        private fun size(source: Source, short: Int): Pair<Int, Int> {
            if (short <= 0 || source.short <= short) return even(source.width.toDouble()) to even(source.height.toDouble())
            val scale = short.toDouble() / source.short
            return even(source.width * scale) to even(source.height * scale)
        }

        /** Débit au-delà duquel on ne gagne plus rien : la vidéo de départ n'a pas plus de détails à donner. */
        private fun ceiling(source: Source, width: Int, height: Int, fps: Double, hevc: Boolean): Double {
            val ratio = ((width * height).toDouble() / max(1, source.width * source.height)).pow(0.8) * (fps / max(1.0, source.fps)).pow(0.5)
            val codec = if (hevc == source.hevc) 1.0 else if (hevc) 0.65 else 1.5
            return source.video * ratio * codec * 0.9
        }

        private fun plan(
            source: Source, width: Int, height: Int, fps: Double, video: Double, audio: Double, hevc: Boolean, possible: Boolean = true,
        ): CompressionPlan {
            val v = max(60, video.toInt())
            val a = audio.toInt()
            val bytes = (v + a) * 125.0 * source.duration * 1.01
            return CompressionPlan(width, height, fps, v, a, hevc, bytes, possible && bytes < 0.93 * source.bytes, possible)
        }
    }
}
