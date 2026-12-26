package com.faxel.app.ui

import com.faxel.app.R
import android.content.Context
import android.media.MediaCodec
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import com.faxel.app.data.str
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.data.Entry
import com.faxel.app.engine.Engine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AudioEdit(entry: Entry, onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val duration = remember(entry.path) { readAudioDurationSeconds(entry.path).coerceAtLeast(1f) }
    var removePart by remember(entry.path) { mutableStateOf(false) }
    var start by remember(entry.path) { mutableStateOf(0f) }
    var end by remember(entry.path) { mutableStateOf(duration) }
    var working by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var result by remember { mutableStateOf<File?>(null) }

    ModalBottomSheet(onDismissRequest = { if (!working) onClose() }, containerColor = Surface1) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 22.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(str(R.string.va_edit_audio), color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            Text(entry.title, color = Color.LightGray, fontSize = 14.sp)
            Text(str(R.string.va_original_safe), color = accent, fontSize = 13.sp)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                Text(if (removePart) str(R.string.va_remove_part) else str(R.string.va_keep_part), color = Ink)
                Switch(checked = removePart, onCheckedChange = { removePart = it })
            }
            Text(if (removePart) str(R.string.va_remove_desc) else str(R.string.va_keep_desc), color = Color.LightGray, fontSize = 13.sp)
            Text(str(R.string.va_start_at, clock(start)), color = Color.LightGray)
            Slider(value = start, onValueChange = { start = it.coerceAtMost(end - 0.25f) }, valueRange = 0f..(duration - 0.25f).coerceAtLeast(0.25f))
            Text(str(R.string.va_end_at, clock(end)), color = Color.LightGray)
            Slider(value = end, onValueChange = { end = it.coerceAtLeast(start + 0.25f) }, valueRange = (start + 0.25f).coerceAtMost(duration)..duration)
            error?.let { Text(it, color = Color(0xFFFF7373), fontSize = 13.sp) }
            result?.let { Text(str(R.string.va_file_created, it.name), color = Color(0xFF7BE0A3), fontSize = 13.sp) }
            if (working) LinearProgressIndicator(Modifier.fillMaxWidth(), color = accent)
            Button(
                onClick = {
                    working = true
                    error = null
                    scope.launch {
                        val from = (start * 1_000_000.0).toLong()
                        val to = (end * 1_000_000.0).toLong()
                        // MP3 et AAC : recopiés sans perte. Les autres (Opus, FLAC, WAV…) sont refaits en M4A.
                        val edited = if (withContext(Dispatchers.IO) { soundMime(entry.path) } in lossless) {
                            withContext(Dispatchers.IO) { editAudioFile(entry.path, from, to, removePart) }
                        } else {
                            val all = (duration * 1_000_000.0).toLong()
                            encodeAudio(context, File(entry.path), if (removePart) listOf(0L to from, to to all) else listOf(from to to), removePart)
                        }
                        working = false
                        edited.onSuccess { file -> result = file; Engine.rescan() }
                            .onFailure { error = it.localizedMessage ?: str(R.string.va_edit_failed) }
                    }
                },
                enabled = !working && end > start && (!removePart || duration - (end - start) > 0.25f),
                modifier = Modifier.fillMaxWidth(),
            ) { Text(if (working) str(R.string.va_working) else if (removePart) str(R.string.va_remove_this) else str(R.string.va_make_clip)) }
            TextButton(onClick = onClose, enabled = !working, modifier = Modifier.fillMaxWidth()) { Text(str(R.string.close), color = Color.LightGray) }
            Spacer(Modifier.height(16.dp))
        }
    }
}

private fun readAudioDurationSeconds(path: String): Float = runCatching {
    val extractor = MediaExtractor()
    try {
        extractor.setDataSource(path)
        (0 until extractor.trackCount).firstNotNullOfOrNull { index ->
            val format = extractor.getTrackFormat(index)
            if (format.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true && format.containsKey(MediaFormat.KEY_DURATION)) {
                format.getLong(MediaFormat.KEY_DURATION) / 1_000_000f
            } else null
        } ?: 1f
    } finally { extractor.release() }
}.getOrDefault(1f).coerceAtLeast(1f)

private fun editAudioFile(path: String, startUs: Long, endUs: Long, removePart: Boolean): Result<File> = runCatching {
    val input = File(path)
    require(input.isFile) { str(R.string.va_no_audio_file) }
    val extractor = MediaExtractor()
    var muxer: MediaMuxer? = null
    var mp3Output: FileOutputStream? = null
    var started = false
    val output = uniqueEditedAudioFile(input, removePart)
    try {
        extractor.setDataSource(input.absolutePath)
        val trackIndex = (0 until extractor.trackCount).firstOrNull { index ->
            extractor.getTrackFormat(index).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
        } ?: error(str(R.string.va_no_track_file))
        val format = extractor.getTrackFormat(trackIndex)
        val mime = format.getString(MediaFormat.KEY_MIME)
        require(mime == "audio/mp4a-latm" || mime == "audio/mpeg") {
            str(R.string.va_edit_failed)
        }
        val durationUs = if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION) else endUs
        val cutEnd = minOf(endUs, durationUs)
        require(startUs >= 0 && cutEnd > startUs && cutEnd - startUs >= 250_000L) { str(R.string.va_bad_range) }
        require(!removePart || durationUs - (cutEnd - startUs) >= 250_000L) { str(R.string.va_keep_some) }
        val outputTrack = if (mime == "audio/mp4a-latm") {
            muxer = MediaMuxer(output.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer.addTrack(format).also { muxer.start(); started = true }
        } else {
            mp3Output = FileOutputStream(output)
            -1
        }
        extractor.selectTrack(trackIndex)
        val buffer = ByteBuffer.allocate(2 * 1024 * 1024)
        val info = MediaCodec.BufferInfo()
        while (true) {
            info.offset = 0
            info.size = extractor.readSampleData(buffer, 0)
            if (info.size < 0) break
            val time = extractor.sampleTime
            val keep = if (removePart) time < startUs || time >= cutEnd else time >= startUs && time < cutEnd
            if (keep) {
                if (mime == "audio/mpeg") {
                    val bytes = ByteArray(info.size)
                    buffer.position(info.offset)
                    buffer.get(bytes, 0, info.size)
                    mp3Output?.write(bytes)
                } else {
                    info.presentationTimeUs = when {
                        !removePart -> time - startUs
                        time >= cutEnd -> time - (cutEnd - startUs)
                        else -> time
                    }.coerceAtLeast(0L)
                    info.flags = extractor.sampleFlags
                    muxer?.writeSampleData(outputTrack, buffer, info)
                }
            }
            if (!extractor.advance()) break
        }
        mp3Output?.flush()
        if (started) { muxer?.stop(); started = false }
        require(output.isFile && output.length() > 0) { str(R.string.va_nothing_out) }
        output
    } catch (failure: Throwable) {
        output.delete()
        throw failure
    } finally {
        if (started) runCatching { muxer?.stop() }
        muxer?.release()
        mp3Output?.close()
        extractor.release()
    }
}

private val lossless = setOf(MediaFormat.MIMETYPE_AUDIO_AAC, MediaFormat.MIMETYPE_AUDIO_MPEG)

/** Format du son d'un fichier, ou rien s'il est muet ou illisible. */
private fun soundMime(path: String): String? = runCatching {
    val extractor = MediaExtractor()
    try {
        extractor.setDataSource(path)
        (0 until extractor.trackCount).firstNotNullOfOrNull { index ->
            extractor.getTrackFormat(index).getString(MediaFormat.KEY_MIME)?.takeIf { it.startsWith("audio/") }
        }
    } finally { extractor.release() }
}.getOrNull()

/**
 * Refait le son en AAC (M4A), à partir des passages donnés (microsecondes), collés l'un à l'autre.
 * `removePart` : pour le nom du fichier ; rien quand le son vient d'une vidéo.
 */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
private suspend fun encodeAudio(context: Context, input: File, ranges: List<Pair<Long, Long>>, removePart: Boolean?): Result<File> = runCatching {
    val output = if (removePart == null) uniqueAudioFile(input) else uniqueEditedAudioFile(input, removePart, "m4a")
    val items = ranges.filter { (from, to) -> to - from > 100_000L }.map { (from, to) ->
        val clip = MediaItem.ClippingConfiguration.Builder().setStartPositionMs(from / 1000)
        if (to != Long.MAX_VALUE) clip.setEndPositionMs(to / 1000)
        EditedMediaItem.Builder(MediaItem.Builder().setUri(Uri.fromFile(input)).setClippingConfiguration(clip.build()).build())
            .setRemoveVideo(true).build()
    }
    require(items.isNotEmpty()) { context.getString(R.string.va_bad_range) }
    // Transformer se pilote depuis le fil de l'interface ; il travaille dans le sien.
    withContext(Dispatchers.Main) {
        try {
            suspendCancellableCoroutine<Unit> { waiting ->
                val transformer = Transformer.Builder(context.applicationContext).setAudioMimeType(MimeTypes.AUDIO_AAC)
                    .addListener(object : Transformer.Listener {
                        override fun onCompleted(composition: Composition, result: ExportResult) {
                            if (waiting.isActive) waiting.resume(Unit)
                        }

                        override fun onError(composition: Composition, result: ExportResult, exception: ExportException) {
                            if (waiting.isActive) waiting.resumeWithException(exception)
                        }
                    }).build()
                waiting.invokeOnCancellation { Handler(Looper.getMainLooper()).post { runCatching { transformer.cancel() } } }
                transformer.start(Composition.Builder(listOf(EditedMediaItemSequence(items))).build(), output.absolutePath)
            }
        } catch (failure: Throwable) {
            output.delete()
            throw failure
        }
    }
    output
}

private fun uniqueEditedAudioFile(input: File, removePart: Boolean, kind: String? = null): File {
    val parent = input.parentFile ?: input.absoluteFile.parentFile ?: error(str(R.string.va_no_folder))
    val base = "${input.nameWithoutExtension} (${str(if (removePart) R.string.va_name_edited else R.string.va_name_clip)})"
    val extension = kind ?: if (soundMime(input.absolutePath) == MediaFormat.MIMETYPE_AUDIO_MPEG) "mp3" else "m4a"
    var file = File(parent, "$base.$extension")
    var suffix = 2
    while (file.exists()) file = File(parent, "$base ${suffix++}.$extension")
    return file
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun VideoAudioConversion(entry: Entry, onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val duration = remember(entry.path) { readDurationSeconds(entry.path).coerceAtLeast(1f) }
    var whole by remember(entry.path) { mutableStateOf(true) }
    var start by remember(entry.path) { mutableStateOf(0f) }
    var end by remember(entry.path) { mutableStateOf(duration) }
    var working by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var result by remember { mutableStateOf<File?>(null) }

    ModalBottomSheet(onDismissRequest = { if (!working) onClose() }, containerColor = Surface1) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 22.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(str(R.string.va_convert), color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            Text(entry.title, color = Color.LightGray, fontSize = 14.sp)
            Text(str(R.string.va_output), color = accent, fontSize = 13.sp)
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                Text(str(R.string.va_whole_video), color = Ink)
                Switch(checked = whole, onCheckedChange = { whole = it })
            }
            if (!whole) {
                Text(str(R.string.va_start_at, clock(start)), color = Color.LightGray)
                Slider(value = start, onValueChange = { start = it.coerceAtMost(end - 0.25f) }, valueRange = 0f..(duration - 0.25f).coerceAtLeast(0.25f))
                Text(str(R.string.va_end_at, clock(end)), color = Color.LightGray)
                Slider(value = end, onValueChange = { end = it.coerceAtLeast(start + 0.25f) }, valueRange = (start + 0.25f).coerceAtMost(duration)..duration)
            }
            error?.let { Text(it, color = Color(0xFFFF7373), fontSize = 13.sp) }
            result?.let { Text(str(R.string.va_audio_created, it.name), color = Color(0xFF7BE0A3), fontSize = 13.sp) }
            if (working) LinearProgressIndicator(Modifier.fillMaxWidth(), color = accent)
            Button(
                onClick = {
                    working = true
                    error = null
                    scope.launch {
                        val from = if (whole) 0L else (start * 1_000_000.0).toLong()
                        val to = if (whole) Long.MAX_VALUE else (end * 1_000_000.0).toLong()
                        // AAC : recopié sans perte. Opus, Vorbis, AC-3… (vidéos YouTube en WebM) : refaits en AAC.
                        val converted = when (withContext(Dispatchers.IO) { soundMime(entry.path) }) {
                            null -> Result.failure(IllegalStateException(context.getString(R.string.va_no_track_video)))
                            MediaFormat.MIMETYPE_AUDIO_AAC -> withContext(Dispatchers.IO) { extractAudio(entry.path, from, to) }
                            else -> encodeAudio(context, File(entry.path), listOf(from to to), null)
                        }
                        working = false
                        converted.onSuccess { file -> result = file; Engine.rescan() }
                            .onFailure { error = it.localizedMessage ?: str(R.string.va_convert_failed) }
                    }
                },
                enabled = !working && (whole || end > start),
                modifier = Modifier.fillMaxWidth(),
            ) { Text(if (working) str(R.string.va_working) else if (result == null) str(R.string.va_convert) else str(R.string.va_again)) }
            TextButton(onClick = onClose, enabled = !working, modifier = Modifier.fillMaxWidth()) { Text(str(R.string.close), color = Color.LightGray) }
            Spacer(Modifier.height(16.dp))
        }
    }
}

private fun readDurationSeconds(path: String): Float = runCatching {
    val extractor = MediaExtractor()
    try {
        extractor.setDataSource(path)
        (0 until extractor.trackCount).firstNotNullOfOrNull { index ->
            val format = extractor.getTrackFormat(index)
            if (format.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true && format.containsKey(MediaFormat.KEY_DURATION)) {
                format.getLong(MediaFormat.KEY_DURATION) / 1_000_000f
            } else null
        } ?: 1f
    } finally { extractor.release() }
}.getOrDefault(1f).coerceAtLeast(1f)

private fun extractAudio(path: String, startUs: Long, requestedEndUs: Long): Result<File> = runCatching {
    val input = File(path)
    require(input.isFile) { str(R.string.va_no_video) }
    val extractor = MediaExtractor()
    var muxer: MediaMuxer? = null
    var started = false
    val output = uniqueAudioFile(input)
    try {
        extractor.setDataSource(input.absolutePath)
        val trackIndex = (0 until extractor.trackCount).firstOrNull { index ->
            extractor.getTrackFormat(index).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
        } ?: error(str(R.string.va_no_track_video))
        val format = extractor.getTrackFormat(trackIndex)
        require(format.getString(MediaFormat.KEY_MIME) == "audio/mp4a-latm") {
            str(R.string.va_codec)
        }
        val actualEnd = if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION) else requestedEndUs
        val endUs = minOf(requestedEndUs, actualEnd)
        require(endUs > startUs) { str(R.string.va_bad_cut) }
        muxer = MediaMuxer(output.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        val outputTrack = muxer.addTrack(format)
        muxer.start(); started = true
        extractor.selectTrack(trackIndex)
        extractor.seekTo(startUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
        val buffer = ByteBuffer.allocate(2 * 1024 * 1024)
        val info = MediaCodec.BufferInfo()
        while (true) {
            info.offset = 0
            info.size = extractor.readSampleData(buffer, 0)
            if (info.size < 0) break
            val time = extractor.sampleTime
            if (time > endUs) break
            if (time >= startUs) {
                info.presentationTimeUs = time - startUs
                info.flags = extractor.sampleFlags
                muxer.writeSampleData(outputTrack, buffer, info)
            }
            if (!extractor.advance()) break
        }
        muxer.stop(); started = false
        require(output.isFile && output.length() > 0) { str(R.string.va_no_sound) }
        output
    } catch (failure: Throwable) {
        output.delete()
        throw failure
    } finally {
        if (started) runCatching { muxer?.stop() }
        muxer?.release()
        extractor.release()
    }
}

private fun uniqueAudioFile(input: File): File {
    val parent = input.parentFile ?: input.absoluteFile.parentFile ?: error(str(R.string.va_no_folder))
    val base = "${input.nameWithoutExtension} (audio)"
    var file = File(parent, "$base.m4a")
    var suffix = 2
    while (file.exists()) file = File(parent, "$base ${suffix++}.m4a")
    return file
}

private fun clock(seconds: Float): String {
    val total = seconds.toInt().coerceAtLeast(0)
    return "%02d:%02d".format(total / 60, total % 60)
}
