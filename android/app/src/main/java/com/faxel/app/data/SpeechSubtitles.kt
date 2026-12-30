package com.faxel.app.data

import com.faxel.app.R

import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import java.io.File
import java.nio.ByteOrder
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * Génération des sous-titres à partir de la voix de la vidéo, sur le téléphone.
 *
 * Android ne sait pas transcrire un fichier directement : l'astuce est de décoder le son
 * nous-mêmes, de le découper en répliques (entre deux silences) et de donner chaque réplique
 * au moteur de reconnaissance du système par un tuyau (EXTRA_AUDIO_SOURCE, Android 12+).
 * Le minutage vient du découpage, pas du moteur : chaque réplique garde sa place exacte.
 */
object SpeechSubtitles {

    private const val RATE = 16_000            // le moteur de reconnaissance attend 16 kHz mono

    /** Vrai si le moteur « sur l'appareil » d'Android existe (Android 13+, rarement fiable). */
    fun systemAvailable(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        return runCatching { SpeechRecognizer.isOnDeviceRecognitionAvailable(context) }.getOrDefault(false)
    }

    /** Vrai si on peut transcrire cette langue maintenant (voix Vosk téléchargée, ou moteur système). */
    fun available(context: Context, language: String = "fr"): Boolean =
        VoskEngine.ready(context, language) || systemAvailable(context)

    /** Dossier « Sous-titres » : un double de chaque sous-titre fait par Cinevo. */
    fun folder(context: Context): File =
        File(com.faxel.app.engine.Storage.privateRoot(context), "Sous-titres").apply { mkdirs() }

    @Volatile
    private var cancelled = false

    /** Raison du dernier échec, à montrer à l'utilisateur (null si tout s'est bien passé). */
    @Volatile
    var lastReason: String? = null
        private set

    /** Dernier code d'erreur renvoyé par le moteur de reconnaissance. */
    @Volatile
    private var lastError: Int = -1

    fun stop() { cancelled = true }

    /**
     * Transcrit la vidéo et écrit un fichier .srt à côté d'elle. Appelez-la hors du fil principal.
     * `progress` reçoit l'avancement de 0 à 1.
     */
    fun generate(
        context: Context,
        video: File,
        language: String = "fr",
        progress: (Float) -> Unit = {},
    ): File? {
        // Une seule à la fois : la deuxième annulait l'arrêt demandé pour la première.
        if (!busy.compareAndSet(false, true)) {
            lastReason = str(R.string.sp_busy)
            return null
        }
        try {
            return write(context, video, language, progress)
        } finally {
            busy.set(false)
        }
    }

    private val busy = java.util.concurrent.atomic.AtomicBoolean(false)

    private fun write(context: Context, video: File, language: String, progress: (Float) -> Unit): File? {
        var cues = transcribe(context, video, language, progress) ?: return null
        // Relecture IA du texte (orthographe, mots mal entendus), minutage inchangé.
        if (SubtitleReviewer.enabled && !cancelled) cues = SubtitleReviewer.review(cues, language, video.nameWithoutExtension)
        // « .ia » : les vrais sous-titres du film, à côté de la vidéo, ne sont plus écrasés.
        val name = video.nameWithoutExtension + "." + language + ".ia.srt"
        val french = language.startsWith("fr")
        val body = SubtitleFormat.write(cues.map { it.copy(text = SubtitleFormat.wrap(SubtitleFormat.typography(it.text, french))) })
        // Dossier de la vidéo protégé (carte SD…) : le fichier va dans « Sous-titres ».
        val written = listOf(File(video.parentFile, name), File(folder(context), name)).firstOrNull { runCatching { it.writeText(body, Charsets.UTF_8) }.isSuccess }
            ?: return null
        // Sons de la scène ([Acclamations], [Rires]…), puis un double dans « Sous-titres ».
        if (Prefs.subtitleSounds.value && !cancelled) {
            progress(1f)
            runCatching { SoundTags.annotate(context, written, video, language) { cancelled } }
        }
        val copy = File(folder(context), name)
        if (copy.absolutePath != written.absolutePath) runCatching { written.copyTo(copy, overwrite = true) }
        return written
    }

    /**
     * Transcrit la voix d'un fichier (vidéo ou morceau) en répliques minutées, sans rien écrire.
     * Sert aux sous-titres et aux paroles des morceaux. Appelez-la hors du fil principal.
     */
    fun transcribe(
        context: Context,
        video: File,
        language: String = "fr",
        progress: (Float) -> Unit = {},
    ): List<SubtitleFormat.Cue>? {
        cancelled = false
        lastReason = null
        lastError = -1
        // Transcription studio (Whisper, en ligne) si elle est choisie : bien plus précise.
        // En cas d'échec, on repasse par la reconnaissance du téléphone.
        val heard = ArrayList<SpokenWord>()
        val key = com.faxel.app.playback.CloudVoice.apiKey
        if (Prefs.subtitleWhisper.value && key != null && whisper(video, key, language, heard, progress) && heard.isNotEmpty()) {
            return cues(heard, language)
        }
        heard.clear()
        val useVosk = !cancelled && VoskEngine.ready(context, language) && VoskEngine.open(context, language)
        if (!cancelled && !useVosk && !systemAvailable(context)) {
            lastReason = str(R.string.ai_need_model)
            return null
        }
        var heardPassages = 0
        // Chaque passage est transcrit dès qu'il est lu, puis oublié : un long film ne remplit plus la mémoire.
        val read = passages(video, language) { start, samples, done ->
            heardPassages++
            // Son nettoyé avant la reconnaissance : graves de la musique coupés, souffle
            // coupé, niveau remonté. C'est ce qui change le plus la justesse du texte.
            val clean = clean(samples)
            val from = start / 1000.0
            if (useVosk) VoskEngine.listen(clean).mapTo(heard) { it.copy(start = it.start + from, end = it.end + from) }
            else recognize(context, clean, language)?.let { heard += SubtitleBuilder.words(it, from, from + samples.size.toDouble() / RATE, language) }
            progress(done.coerceIn(0f, 0.99f))
        }
        if (heard.isEmpty()) {
            // ERROR_LANGUAGE_UNAVAILABLE (12) et ERROR_LANGUAGE_NOT_SUPPORTED (13) :
            // le modèle de la langue n'est pas téléchargé sur ce téléphone.
            lastReason = when {
                cancelled -> str(R.string.sp_stopped)
                !read && heardPassages == 0 -> str(R.string.sp_no_audio)
                lastError == 12 || lastError == 13 -> str(R.string.sp_lang_missing)
                else -> str(R.string.sp_nothing)
            }
            return null
        }
        return cues(heard, language)
    }

    private fun cues(heard: List<SpokenWord>, language: String) =
        SubtitleBuilder.build(heard, language).map { SubtitleFormat.Cue((it.start * 1000).toLong(), (it.end * 1000).toLong(), it.text) }

    // ---------- Transcription studio (Whisper) ----------

    /**
     * Les passages parlés sont regroupés en paquets d'environ 5 minutes (avec un court silence entre deux), envoyés à
     * Whisper. Chaque mot revient à sa vraie place grâce à la table des décalages. Faux : à refaire sur le téléphone.
     */
    private fun whisper(video: File, key: String, language: String, heard: MutableList<SpokenWord>, progress: (Float) -> Unit): Boolean {
        val gap = RATE * 3 / 10
        val batch = ArrayList<Pair<Long, ShortArray>>()
        var length = 0
        var prompt = video.nameWithoutExtension
        var failed = false
        fun send() {
            if (batch.isEmpty() || cancelled || failed) return
            val pcm = ShortArray(length)
            val table = ArrayList<Pair<Double, Double>>()       // place dans le paquet, place dans la vidéo (s)
            var at = 0
            for ((start, samples) in batch) {
                clean(samples).copyInto(pcm, at)
                table.add(at.toDouble() / RATE to start / 1000.0)
                at += samples.size + gap
            }
            batch.clear()
            length = 0
            val segments = whisperRequest(key, wav(pcm), language, prompt)
            if (segments == null) { failed = true; return }
            for ((start, end, text) in segments) {
                // Le mot est replacé seul : une phrase à cheval sur un silence ne traîne plus sur la suite.
                for (word in SubtitleBuilder.words(text, start, end, language)) {
                    val row = table.lastOrNull { word.start >= it.first - 0.05 } ?: table.first()
                    val from = word.start - row.first + row.second
                    heard.add(SpokenWord(from, from + word.end - word.start, word.text))
                }
            }
            prompt = segments.joinToString(" ") { it.third }.takeLast(220).ifBlank { video.nameWithoutExtension }
        }
        val read = passages(video, language) { start, samples, done ->
            if (length + samples.size > RATE * 300) send()
            batch.add(start to samples)
            length += samples.size + gap
            progress(done.coerceIn(0f, 0.99f))
        }
        send()
        // Arrêté en route : ce qui est transcrit est gardé. Service coupé en plein film : on refait tout sur le téléphone.
        return cancelled || read && !failed
    }

    private fun wav(samples: ShortArray): ByteArray {
        val data = samples.size * 2
        val out = java.io.ByteArrayOutputStream(44 + data)
        fun int(v: Int) { out.write(v and 0xFF); out.write(v shr 8 and 0xFF); out.write(v shr 16 and 0xFF); out.write(v shr 24 and 0xFF) }
        fun short(v: Int) { out.write(v and 0xFF); out.write(v shr 8 and 0xFF) }
        out.write("RIFF".toByteArray()); int(36 + data); out.write("WAVE".toByteArray())
        out.write("fmt ".toByteArray()); int(16); short(1); short(1); int(RATE); int(RATE * 2); short(2); short(16)
        out.write("data".toByteArray()); int(data)
        val bytes = ByteArray(data)
        var j = 0
        for (v in samples) { bytes[j++] = (v.toInt() and 0xFF).toByte(); bytes[j++] = (v.toInt() shr 8 and 0xFF).toByte() }
        out.write(bytes)
        return out.toByteArray()
    }

    /** Envoie un paquet à Whisper ; renvoie (début s, fin s, texte) par phrase, ou null. */
    private fun whisperRequest(key: String, audio: ByteArray, language: String, prompt: String): List<Triple<Double, Double, String>>? {
        repeat(2) { attempt ->
            val boundary = "Cinevo-" + java.util.UUID.randomUUID()
            val body = java.io.ByteArrayOutputStream()
            fun field(name: String, value: String) {
                body.write("--$boundary\r\nContent-Disposition: form-data; name=\"$name\"\r\n\r\n$value\r\n".toByteArray())
            }
            field("model", "whisper-1")
            field("response_format", "verbose_json")
            field("temperature", "0")
            if (language.length >= 2) field("language", language.take(2).lowercase())
            if (prompt.isNotBlank()) field("prompt", prompt.takeLast(220))
            body.write("--$boundary\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n".toByteArray())
            body.write(audio)
            body.write("\r\n--$boundary--\r\n".toByteArray())
            val connection = java.net.URL("https://api.openai.com/v1/audio/transcriptions").openConnection() as java.net.HttpURLConnection
            try {
                connection.requestMethod = "POST"
                connection.doOutput = true
                connection.connectTimeout = 30_000
                connection.readTimeout = 300_000
                connection.setRequestProperty("Authorization", "Bearer $key")
                connection.setRequestProperty("Content-Type", "multipart/form-data; boundary=$boundary")
                connection.outputStream.use { it.write(body.toByteArray()) }
                val code = connection.responseCode
                if (code in 200..299) {
                    val json = org.json.JSONObject(connection.inputStream.bufferedReader().readText())
                    val list = json.optJSONArray("segments") ?: return emptyList()
                    return (0 until list.length()).mapNotNull { i ->
                        val item = list.getJSONObject(i)
                        val text = item.optString("text").trim()
                        val silent = item.optDouble("no_speech_prob", 0.0)
                        val unsure = item.optDouble("avg_logprob", 0.0)
                        // Phrase « imaginée » sur un silence : écartée.
                        val looping = item.optDouble("compression_ratio", 0.0) > 2.4 && unsure < -0.5
                        if (text.isEmpty() || (silent > 0.6 && unsure < -1) || looping || SubtitleBuilder.isPhantom(text, silent)) null
                        else Triple(item.optDouble("start"), item.optDouble("end"), text)
                    }
                }
                if (code == 401) { lastReason = str(R.string.cv_key_refused); return null }
                if (code != 429 && code < 500) return null
            } catch (_: Throwable) {
            } finally {
                connection.disconnect()
            }
            if (attempt == 0) Thread.sleep(3_000)
        }
        return null
    }

    // ---------- Découpage en répliques ----------

    /**
     * Décode le son en 16 kHz mono et donne chaque passage parlé à [found] (début en ms, son, avancement), l'un après
     * l'autre. Renvoie faux si le son n'a pas pu être lu jusqu'au bout.
     */
    private fun passages(video: File, language: String, found: (start: Long, samples: ShortArray, done: Float) -> Unit): Boolean {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(video.absolutePath)
            val tracks = (0 until extractor.trackCount).filter { extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
            // Film à plusieurs pistes : celle de la langue choisie, sinon la première.
            val wanted = runCatching { Locale(language).isO3Language }.getOrNull()
            val index = tracks.firstOrNull { i ->
                val tag = extractor.getTrackFormat(i).getString(MediaFormat.KEY_LANGUAGE) ?: return@firstOrNull false
                wanted != null && runCatching { Locale(tag.substringBefore('-')).isO3Language }.getOrNull() == wanted
            } ?: tracks.firstOrNull() ?: return false
            val track = extractor.getTrackFormat(index)
            extractor.selectTrack(index)
            val total = if (track.containsKey(MediaFormat.KEY_DURATION)) track.getLong(MediaFormat.KEY_DURATION) / 1000f else 0f
            var channels = track.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            var float = false
            val decoder = MediaCodec.createDecoderByType(track.getString(MediaFormat.KEY_MIME)!!)
            codec = decoder
            decoder.configure(track, null, null, 0)
            decoder.start()

            val cutter = SpeechCutter { start, samples -> if (!cancelled) found(start, samples, if (total > 0) (start + samples.size / 16) / total else 0f) }
            val narrow = To16k(cutter::add).apply { setRate(track.getInteger(MediaFormat.KEY_SAMPLE_RATE)) }
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var idle = 0
            while (!cancelled) {
                if (!inputDone) {
                    val input = decoder.dequeueInputBuffer(10_000)
                    if (input >= 0) {
                        val size = decoder.getInputBuffer(input)?.let { extractor.readSampleData(it, 0) } ?: -1
                        if (size < 0) {
                            decoder.queueInputBuffer(input, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            decoder.queueInputBuffer(input, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val output = decoder.dequeueOutputBuffer(info, 10_000)
                if (output == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    // Le vrai débit n'est connu qu'ici : avec le son HE-AAC, il est le double de celui annoncé, et tout était décalé.
                    val real = decoder.outputFormat
                    narrow.setRate(real.getInteger(MediaFormat.KEY_SAMPLE_RATE))
                    channels = real.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
                    float = real.containsKey(MediaFormat.KEY_PCM_ENCODING) && real.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                }
                if (output < 0) {
                    // Décodeur muet pendant une minute après la fin du fichier : on garde ce qui est lu.
                    if (inputDone && ++idle > 6_000) break
                    continue
                }
                idle = 0
                val buffer = decoder.getOutputBuffer(output)
                if (buffer != null && info.size > 0) {
                    // Piste qui commence plus tard, ou trouée : la suite garde sa vraie place.
                    val missing = info.presentationTimeUs / 1000 - cutter.position
                    if (missing > 80) cutter.skip(minOf(missing, 36_000_000L))
                    buffer.position(info.offset)
                    buffer.limit(info.offset + info.size)
                    val pcm = buffer.slice().order(ByteOrder.nativeOrder())
                    if (float) {
                        val values = pcm.asFloatBuffer()
                        while (values.remaining() >= channels) {
                            var sum = 0.0
                            repeat(channels) { sum += values.get() }
                            narrow.add(sum / channels * 32_767)
                        }
                    } else {
                        val values = pcm.asShortBuffer()
                        while (values.remaining() >= channels) {
                            var sum = 0.0
                            repeat(channels) { sum += values.get() }
                            narrow.add(sum / channels)
                        }
                    }
                }
                decoder.releaseOutputBuffer(output, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
            }
            cutter.finish()
            return true
        } catch (_: Throwable) {
            return false
        } finally {
            runCatching { codec?.stop() }
            runCatching { codec?.release() }
            runCatching { extractor.release() }
        }
    }

    /**
     * Passe-haut 120 Hz, passe-bas 6 kHz et remontée du niveau : la voix ressort de la
     * musique et des bruits, et la reconnaissance se trompe beaucoup moins.
     */
    private fun clean(samples: ShortArray): ShortArray {
        val n = samples.size
        if (n < 32) return samples
        val x = FloatArray(n) { samples[it] / 32_768f }
        // Passe-haut
        val dt = 1f / RATE
        var rc = (1.0 / (2 * Math.PI * 120)).toFloat()
        var alpha = rc / (rc + dt)
        var prevIn = x[0]
        var prevOut = 0f
        for (i in 0 until n) {
            val input = x[i]
            val out = alpha * (prevOut + input - prevIn)
            prevIn = input
            prevOut = out
            x[i] = out
        }
        // Passe-bas
        rc = (1.0 / (2 * Math.PI * 6_000)).toFloat()
        alpha = dt / (rc + dt)
        var prev = x[0]
        for (i in 0 until n) {
            prev += alpha * (x[i] - prev)
            x[i] = prev
        }
        // Niveau
        var sum = 0.0
        var peak = 0f
        for (v in x) {
            sum += (v * v).toDouble()
            if (abs(v) > peak) peak = abs(v)
        }
        val rms = Math.sqrt(sum / n).toFloat()
        if (rms > 0.00001f) {
            var gain = min(12f, 0.12f / rms)
            if (peak * gain > 0.97f) gain = 0.97f / max(peak, 0.0001f)
            if (gain > 1.02f || gain < 0.98f) for (i in 0 until n) x[i] *= gain
        }
        return ShortArray(n) { (max(-1f, min(1f, x[it])) * 32_767).toInt().toShort() }
    }

    // ---------- Reconnaissance d'une réplique ----------

    /**
     * Donne une réplique au moteur du système par un tuyau et attend son texte.
     * Le moteur doit être piloté depuis le fil principal : on y saute le temps de l'appel.
     */
    private fun recognize(context: Context, samples: ShortArray, language: String): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return null
        val pipe = runCatching { ParcelFileDescriptor.createPipe() }.getOrNull() ?: return null
        val read = pipe[0]
        val write = pipe[1]
        val latch = CountDownLatch(1)
        var text: String? = null
        var recognizer: SpeechRecognizer? = null

        val main = Handler(Looper.getMainLooper())
        main.post {
            // Seul le moteur « sur l'appareil » accepte un fichier son par tuyau :
            // le moteur en ligne écoute le micro et ne donnerait jamais rien ici.
            recognizer = runCatching {
                SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
            }.getOrNull()
            if (recognizer == null) {
                latch.countDown()
                return@post
            }
            recognizer?.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onError(error: Int) {
                    lastError = error
                    latch.countDown()
                }
                override fun onPartialResults(partialResults: Bundle?) {}
                override fun onEvent(eventType: Int, params: Bundle?) {}
                override fun onResults(results: Bundle?) {
                    text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                    latch.countDown()
                }
            })
            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, Locale(language).toLanguageTag())
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, read)
                putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, RATE)
                putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
            }
            runCatching { recognizer?.startListening(intent) }
        }

        // Le son part dans le tuyau pendant que le moteur écoute.
        val writer = Thread {
            runCatching {
                ParcelFileDescriptor.AutoCloseOutputStream(write).use { stream ->
                    val bytes = ByteArray(samples.size * 2)
                    var j = 0
                    for (value in samples) {
                        bytes[j++] = (value.toInt() and 0xFF).toByte()
                        bytes[j++] = ((value.toInt() shr 8) and 0xFF).toByte()
                    }
                    stream.write(bytes)
                    stream.flush()
                }
            }
        }
        writer.start()

        val finished = runCatching { latch.await(30, TimeUnit.SECONDS) }.getOrDefault(false)
        runCatching { writer.join(1_000) }
        main.post { runCatching { recognizer?.destroy() } }
        runCatching { read.close() }
        return if (finished) text else null
    }
}
