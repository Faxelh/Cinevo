package com.faxel.app.data

import android.content.Context
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExperimentalAnalyzerModeFactory
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.math.max

/** Ce que contient une vidéo, et si elle est en HDR. */
class VideoFacts(val source: CompressionPlan.Source, val hdr: Boolean) {
    companion object {
        /** nil si le fichier n'a pas d'image lisible. Hors du fil principal. */
        fun of(file: File): VideoFacts? = runCatching {
            val extractor = MediaExtractor()
            try {
                extractor.setDataSource(file.absolutePath)
                val tracks = (0 until extractor.trackCount).map { extractor.getTrackFormat(it) }
                val video = tracks.first { it.getString(MediaFormat.KEY_MIME).orEmpty().startsWith("video/") }
                fun MediaFormat.number(key: String): Double? = if (!containsKey(key)) null else
                    runCatching { getInteger(key).toDouble() }.recoverCatching { getFloat(key).toDouble() }.getOrNull()
                var width = video.getInteger(MediaFormat.KEY_WIDTH)
                var height = video.getInteger(MediaFormat.KEY_HEIGHT)
                val turn = video.number("rotation-degrees")?.toInt() ?: 0
                if (turn % 180 != 0) { val w = width; width = height; height = w }
                val duration = (if (video.containsKey(MediaFormat.KEY_DURATION)) video.getLong(MediaFormat.KEY_DURATION) else 0L) / 1e6
                val total = file.length() * 8 / 1000.0 / max(duration, 0.1)
                val audio = tracks.filter { it.getString(MediaFormat.KEY_MIME).orEmpty().startsWith("audio/") }
                    .sumOf { (it.number(MediaFormat.KEY_BIT_RATE) ?: 128_000.0) / 1000 }.coerceAtMost(total * 0.5)
                val transfer = video.number("color-transfer")?.toInt() ?: 0
                VideoFacts(
                    CompressionPlan.Source(
                        width, height, video.number(MediaFormat.KEY_FRAME_RATE)?.takeIf { it in 1.0..480.0 } ?: 30.0, duration,
                        file.length().toDouble(), max(60.0, total - audio), audio, video.getString(MediaFormat.KEY_MIME) == MimeTypes.VIDEO_H265,
                    ),
                    transfer == 6 || transfer == 7,
                )
            } finally {
                extractor.release()
            }
        }.getOrNull()
    }
}

/**
 * Copie ou analyse une vidéo avec Media3 : la puce vidéo décode et encode, la mémoire reste petite même pour un film.
 * L'analyse et la copie passent par le même chemin, donc avec exactement les mêmes couleurs.
 */
@OptIn(UnstableApi::class)
object VideoPipe {
    /** Débits en kb/s ; `audio` à 0 : son recopié tel quel. */
    class Plan(val video: Int, val hevc: Boolean, val audio: Int = 0)

    /** Écrit [target]. Annuler la coroutine arrête la copie et efface le fichier. */
    suspend fun copy(context: Context, file: File, target: File, facts: VideoFacts, plan: Plan, effects: List<Effect>, progress: (Float) -> Unit) {
        // Un son déjà léger est recopié ; sinon Media3 le refait en AAC à 128 kb/s.
        val sound: List<AudioProcessor> = if (plan.audio > 0 && facts.source.audio > max(plan.audio * 1.15, 150.0)) listOf(SonicAudioProcessor()) else emptyList()
        val item = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(file))).setEffects(Effects(sound, effects)).build()
        try {
            run(composition(listOf(item), facts.hdr), target.absolutePath, progress) {
                Transformer.Builder(context)
                    .setVideoMimeType(if (plan.hevc) MimeTypes.VIDEO_H265 else MimeTypes.VIDEO_H264)
                    .setEncoderFactory(
                        DefaultEncoderFactory.Builder(context)
                            .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(max(60, plan.video) * 1000).build())
                            .build(),
                    )
                    .build()
            }
        } catch (error: Throwable) {
            target.delete()
            throw error
        }
    }

    /** Fait passer des passages (début, durée en secondes) dans [effects], sans rien écrire. */
    suspend fun look(context: Context, file: File, hdr: Boolean, spans: List<Pair<Double, Double>>, effects: List<Effect>, progress: (Float) -> Unit) {
        val items = spans.map { (start, length) ->
            val clip = MediaItem.ClippingConfiguration.Builder().setStartPositionMs((start * 1000).toLong()).setEndPositionMs(((start + length) * 1000).toLong()).build()
            val whole = spans.size == 1 && start <= 0.0
            val media = MediaItem.Builder().setUri(Uri.fromFile(file)).apply { if (!whole) setClippingConfiguration(clip) }.build()
            EditedMediaItem.Builder(media).setRemoveAudio(true).setEffects(Effects(emptyList(), effects)).build()
        }
        run(composition(items, hdr), File(context.cacheDir, "analyse.mp4").absolutePath, progress) { ExperimentalAnalyzerModeFactory.buildAnalyzer(context) }
    }

    private fun composition(items: List<EditedMediaItem>, hdr: Boolean): Composition {
        val builder = Composition.Builder(listOf(EditedMediaItemSequence(items)))
        if (hdr && Build.VERSION.SDK_INT >= 29) builder.setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL)
        return builder.build()
    }

    /** Media3 veut être piloté depuis le fil principal. */
    private suspend fun run(composition: Composition, path: String, progress: (Float) -> Unit, make: () -> Transformer) = withContext(Dispatchers.Main) {
        coroutineScope {
            val transformer = make()
            val follow = launch {
                val holder = ProgressHolder()
                while (true) {
                    if (transformer.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) progress(holder.progress / 100f)
                    delay(250)
                }
            }
            try {
                suspendCancellableCoroutine<Unit> { wait ->
                    transformer.addListener(object : Transformer.Listener {
                        override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                            if (wait.isActive) wait.resume(Unit)
                        }

                        override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                            if (wait.isActive) wait.resumeWithException(exportException)
                        }
                    })
                    wait.invokeOnCancellation { Handler(Looper.getMainLooper()).post { runCatching { transformer.cancel() } } }
                    transformer.start(composition, path)
                }
            } finally {
                follow.cancel()
            }
        }
    }
}
