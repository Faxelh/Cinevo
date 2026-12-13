package com.faxel.app.playback

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.faxel.app.R
import com.faxel.app.data.Prefs
import com.faxel.app.data.str
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID

/**
 * « Doublage studio » : comme les traductions Meta AI de Facebook, la vidéo est doublée dans une
 * autre langue AVEC LES VOIX D'ORIGINE (clonées), sans garder l'ancienne voix. Le travail est fait
 * en ligne par ElevenLabs (clé personnelle, payante à l'usage). La version doublée rejoint la
 * bibliothèque à côté de l'originale (« Titre (FR).mp4 ») ; l'original n'est jamais modifié.
 */
object StudioDubbing {
    private const val BASE = "https://api.elevenlabs.io/v1/dubbing"
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    /** "", "upload", "dubbing", "download", "done", "failed". */
    var stage by mutableStateOf("")
        private set
    var progress by mutableStateOf(0f)
        private set
    var message by mutableStateOf<String?>(null)
        private set
    var result by mutableStateOf<File?>(null)
        private set
    @Volatile private var cancelled = false

    var apiKey: String?
        get() = Prefs.prefs.getString("studioDubKey", null)?.takeIf { it.isNotBlank() }
        set(value) { Prefs.prefs.edit().putString("studioDubKey", value?.trim()?.takeIf { it.isNotEmpty() }).apply() }

    val busy: Boolean get() = stage == "upload" || stage == "dubbing" || stage == "download"

    fun cancel() {
        cancelled = true
        stage = ""
    }

    private class Failure(message: String) : Exception(message)

    fun start(video: File, language: String, done: (File) -> Unit) {
        val key = apiKey ?: run {
            stage = "failed"; message = str(R.string.sd_need_key); return
        }
        cancelled = false
        stage = "upload"
        progress = 0f
        message = null
        result = null
        scope.launch {
            try {
                val id = withContext(Dispatchers.IO) { upload(video, language, key) }
                stage = "dubbing"
                var ready = false
                for (attempt in 0 until 360) {
                    if (cancelled) return@launch
                    val json = withContext(Dispatchers.IO) { status(id, key) }
                    val status = json.optString("status").lowercase()
                    val error = json.optString("error").takeIf { it.isNotBlank() && it != "null" }
                    if (status == "dubbed") { ready = true; break }
                    if (status == "failed" || error != null) throw Failure(error ?: str(R.string.sd_failed))
                    delay(10_000)
                }
                if (!ready) throw Failure(str(R.string.sd_too_long))
                stage = "download"
                val file = withContext(Dispatchers.IO) { download(id, language, video, key) }
                result = file
                stage = "done"
                done(file)
            } catch (error: Throwable) {
                if (!cancelled) {
                    stage = "failed"
                    message = error.message ?: str(R.string.sd_failed)
                }
            }
        }
    }

    private fun check(connection: HttpURLConnection) {
        val code = connection.responseCode
        if (code in 200..299) return
        val detail = runCatching { connection.errorStream?.bufferedReader()?.readText()?.take(200) }.getOrNull().orEmpty()
        throw Failure(
            when (code) {
                401 -> str(R.string.sd_key_refused)
                402, 429 -> str(R.string.sd_quota)
                else -> str(R.string.sd_error, code) + if (detail.isNotBlank()) " $detail" else ""
            }
        )
    }

    /** Envoi en plusieurs parties, en flux : la vidéo n'est jamais chargée entière en mémoire. */
    private fun upload(video: File, language: String, key: String): String {
        val boundary = "Cinevo-" + UUID.randomUUID()
        val fields = linkedMapOf(
            "target_lang" to language, "source_lang" to "auto", "num_speakers" to "0",
            "watermark" to "false", "name" to video.nameWithoutExtension.take(80),
        )
        val head = StringBuilder()
        fields.forEach { (name, value) ->
            head.append("--$boundary\r\nContent-Disposition: form-data; name=\"$name\"\r\n\r\n$value\r\n")
        }
        val mime = if (video.extension.equals("mov", true)) "video/quicktime" else "video/mp4"
        head.append("--$boundary\r\nContent-Disposition: form-data; name=\"file\"; filename=\"${video.name.replace("\"", "")}\"\r\nContent-Type: $mime\r\n\r\n")
        val headBytes = head.toString().toByteArray()
        val tailBytes = "\r\n--$boundary--\r\n".toByteArray()
        val connection = URL(BASE).openConnection() as HttpURLConnection
        connection.requestMethod = "POST"
        connection.doOutput = true
        connection.connectTimeout = 30_000
        connection.readTimeout = 600_000
        connection.setRequestProperty("xi-api-key", key)
        connection.setRequestProperty("Content-Type", "multipart/form-data; boundary=$boundary")
        val total = headBytes.size + video.length() + tailBytes.size
        connection.setFixedLengthStreamingMode(total)
        try {
            connection.outputStream.use { out ->
                out.write(headBytes)
                var sent = headBytes.size.toLong()
                video.inputStream().use { input ->
                    val buffer = ByteArray(1 shl 16)
                    while (true) {
                        if (cancelled) throw Failure(str(R.string.sd_failed))
                        val read = input.read(buffer)
                        if (read < 0) break
                        out.write(buffer, 0, read)
                        sent += read
                        val value = sent.toFloat() / total
                        scope.launch { progress = value }
                    }
                }
                out.write(tailBytes)
            }
            check(connection)
            val json = JSONObject(connection.inputStream.bufferedReader().readText())
            return json.optString("dubbing_id").takeIf { it.isNotBlank() } ?: throw Failure(str(R.string.sd_failed))
        } finally {
            connection.disconnect()
        }
    }

    private fun status(id: String, key: String): JSONObject {
        val connection = URL("$BASE/$id").openConnection() as HttpURLConnection
        connection.setRequestProperty("xi-api-key", key)
        connection.connectTimeout = 30_000
        connection.readTimeout = 60_000
        try {
            check(connection)
            return JSONObject(connection.inputStream.bufferedReader().readText())
        } finally {
            connection.disconnect()
        }
    }

    /** Récupère la version doublée et la range à côté de l'originale. */
    private fun download(id: String, language: String, video: File, key: String): File {
        val connection = URL("$BASE/$id/audio/$language").openConnection() as HttpURLConnection
        connection.setRequestProperty("xi-api-key", key)
        connection.connectTimeout = 30_000
        connection.readTimeout = 600_000
        try {
            check(connection)
            val type = connection.contentType.orEmpty()
            val ext = if (type.contains("audio") || type.contains("mpeg")) "mp3" else "mp4"
            val folder = video.parentFile ?: throw Failure(str(R.string.sd_failed))
            var target = File(folder, "${video.nameWithoutExtension} (${language.uppercase()}).$ext")
            var index = 2
            while (target.exists()) {
                target = File(folder, "${video.nameWithoutExtension} (${language.uppercase()} $index).$ext")
                index++
            }
            val partial = File(folder, target.name + ".part")
            connection.inputStream.use { input -> partial.outputStream().use { input.copyTo(it) } }
            if (!partial.renameTo(target)) {
                partial.copyTo(target, overwrite = true)
                partial.delete()
            }
            return target
        } finally {
            connection.disconnect()
        }
    }
}
