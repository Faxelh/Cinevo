package com.faxel.app.data

import android.content.Context
import com.faxel.app.R
import org.json.JSONObject
import org.vosk.LibVosk
import org.vosk.LogLevel
import org.vosk.Model
import org.vosk.Recognizer
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.zip.ZipInputStream

/**
 * Moteur de reconnaissance vocale embarqué (Vosk), qui marche sur tous les Android, sans
 * Google ni Internet une fois la langue téléchargée (environ 40 à 50 Mo par langue).
 * C'est lui qui rend la génération de sous-titres possible sur les téléphones où le moteur
 * « sur l'appareil » d'Android n'existe pas ou refuse un fichier son.
 */
object VoskEngine {

    /** Langue → (dossier du modèle, taille approximative en Mo). */
    private val models = mapOf(
        "fr" to ("vosk-model-small-fr-0.22" to 41),
        "en" to ("vosk-model-small-en-us-0.15" to 40),
        "es" to ("vosk-model-small-es-0.42" to 39),
        "de" to ("vosk-model-small-de-0.15" to 45),
        "ru" to ("vosk-model-small-ru-0.22" to 45),
        "pt" to ("vosk-model-small-pt-0.3" to 31),
        "it" to ("vosk-model-small-it-0.22" to 48),
        "ko" to ("vosk-model-small-ko-0.22" to 82),
        "ja" to ("vosk-model-small-ja-0.22" to 48),
        "zh" to ("vosk-model-small-cn-0.22" to 42),
        "nl" to ("vosk-model-small-nl-0.22" to 39),
    )

    val languages: List<String> get() = models.keys.toList()

    fun supports(language: String): Boolean = models.containsKey(language)

    fun sizeMb(language: String): Int = models[language]?.second ?: 45

    private fun folder(context: Context, language: String) = File(context.filesDir, "vosk/$language")

    /** Vrai si la langue est déjà téléchargée sur ce téléphone. */
    fun ready(context: Context, language: String): Boolean =
        File(folder(context, language), "am").isDirectory || File(folder(context, language), "conf").isDirectory

    @Volatile
    private var cancelled = false

    fun cancelDownload() { cancelled = true }

    /**
     * Télécharge et décompresse la langue. `progress` reçoit 0..1. Appelez-la hors du fil principal.
     * Renvoie null si tout va bien, sinon le message d'erreur.
     */
    fun download(context: Context, language: String, progress: (Float) -> Unit): String? {
        val name = models[language]?.first ?: return str(R.string.ai_lang_unsupported)
        cancelled = false
        val target = folder(context, language)
        val temp = File(context.cacheDir, "$name.zip")
        return try {
            val connection = URL("https://alphacephei.com/vosk/models/$name.zip").openConnection() as HttpURLConnection
            connection.connectTimeout = 20_000
            connection.readTimeout = 30_000
            connection.connect()
            if (connection.responseCode !in 200..299) return str(R.string.ai_download_failed)
            val total = connection.contentLengthLong.takeIf { it > 0 } ?: (sizeMb(language) * 1_048_576L)
            var done = 0L
            connection.inputStream.use { input ->
                temp.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        if (cancelled) return str(R.string.ai_download_cancelled)
                        val read = input.read(buffer)
                        if (read < 0) break
                        output.write(buffer, 0, read)
                        done += read
                        progress((done.toFloat() / total).coerceIn(0f, 0.98f))
                    }
                }
            }
            // Décompression : on retire le dossier de tête du zip (« vosk-model-small-fr-0.22/… »).
            target.deleteRecursively()
            target.mkdirs()
            ZipInputStream(temp.inputStream().buffered()).use { zip ->
                while (true) {
                    val entry = zip.nextEntry ?: break
                    val relative = entry.name.substringAfter('/', "")
                    if (relative.isEmpty() || relative.contains("..")) continue
                    val file = File(target, relative)
                    if (entry.isDirectory) {
                        file.mkdirs()
                    } else {
                        file.parentFile?.mkdirs()
                        file.outputStream().use { zip.copyTo(it) }
                    }
                }
            }
            progress(1f)
            if (ready(context, language)) null else str(R.string.ai_download_failed)
        } catch (error: Throwable) {
            target.deleteRecursively()
            str(R.string.ai_download_failed)
        } finally {
            temp.delete()
        }
    }

    fun delete(context: Context, language: String) { folder(context, language).deleteRecursively() }

    private var model: Model? = null
    private var modelLanguage: String? = null

    /** Ouvre le modèle (gardé en mémoire tant que la langue ne change pas). */
    @Synchronized
    fun open(context: Context, language: String): Boolean {
        if (model != null && modelLanguage == language) return true
        close()
        if (!ready(context, language)) return false
        return runCatching {
            LibVosk.setLogLevel(LogLevel.WARNINGS)
            model = Model(folder(context, language).absolutePath)
            modelLanguage = language
            true
        }.getOrDefault(false)
    }

    @Synchronized
    fun close() {
        runCatching { model?.close() }
        model = null
        modelLanguage = null
    }

    /** Reconnaissance limitée à quelques phrases (« mains libres »). À fermer par l'appelant. */
    fun commands(context: Context, language: String, phrases: List<String>): Recognizer? {
        if (!open(context, language)) return null
        val current = model ?: return null
        val grammar = org.json.JSONArray().apply { phrases.forEach { put(it) }; put("[unk]") }
        return runCatching { Recognizer(current, 16_000f, grammar.toString()) }.getOrNull()
    }

    /** Mots d'un passage (16 kHz mono), minutés depuis son début. */
    fun listen(samples: ShortArray): List<SpokenWord> {
        val current = model ?: return emptyList()
        return runCatching {
            val recognizer = Recognizer(current, 16_000f).apply { setWords(true) }
            try {
                val words = ArrayList<SpokenWord>()
                fun keep(json: String) {
                    val list = JSONObject(json).optJSONArray("result") ?: return
                    for (i in 0 until list.length()) {
                        val item = list.getJSONObject(i)
                        words.add(SpokenWord(item.getDouble("start"), item.getDouble("end"), item.getString("word")))
                    }
                }
                var offset = 0
                while (offset < samples.size) {
                    val count = minOf(8_000, samples.size - offset)
                    // Vrai à chaque courte pause : la phrase est finie et il faut la prendre maintenant. Elle était perdue.
                    if (recognizer.acceptWaveForm(samples.copyOfRange(offset, offset + count), count)) keep(recognizer.result)
                    offset += count
                }
                keep(recognizer.finalResult)
                words
            } finally {
                recognizer.close()
            }
        }.getOrDefault(emptyList())
    }

    /** Texte d'un passage, sans ponctuation. */
    fun recognize(samples: ShortArray): String = listen(samples).joinToString(" ") { it.text }
}
