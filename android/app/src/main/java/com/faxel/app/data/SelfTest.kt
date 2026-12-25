package com.faxel.app.data

import android.content.Context
import android.os.Build
import android.util.Log
import com.faxel.app.engine.Engine
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlinx.coroutines.runBlocking

/**
 * Vérification lancée par GitHub dans un simulateur Android (jamais sur un vrai téléphone) : des morceaux fabriqués
 * sont écrits en fichiers, écoutés, rangés, puis un extrait bruité de l'un d'eux est cherché.
 */
object SelfTest {
    private val simulator get() = Build.HARDWARE in listOf("ranchu", "goldfish")

    fun run(context: Context) {
        if (!simulator) return
        val app = context.applicationContext
        Thread {
            Log.i("CinevoEssai", "moteur : " + runCatching { engine() }.getOrElse { "erreur : $it" })
            Log.i("CinevoEssai", "reconnaissance : " + runCatching { recognition(app) }.getOrElse { "erreur : $it" })
            Log.i("CinevoEssai", "video : " + runCatching { SelfTestVideo.run(app) }.getOrElse { "erreur : $it" })
        }.start()
    }

    /** Python démarre-t-il, et sait-il se servir d'un paquet reçu à la place de celui de l'app ? */
    private fun engine(): String {
        var waited = 0
        while (!Engine.ready && Engine.startError == null && waited < 90) {
            Thread.sleep(1_000)
            waited++
        }
        if (!Engine.ready) return Engine.startError ?: "pas démarré"
        val result = runBlocking { Engine.call("engine_rehearse") }
        return result.optString("result", result.optString("error")) + " · Python ${Engine.python} · yt-dlp ${Engine.ytdlp} · prêt en $waited s"
    }

    private fun recognition(context: Context): String {
        val folder = File(context.cacheDir, "essai").apply { deleteRecursively(); mkdirs() }
        try {
            val store = SoundStore(File(folder, "empreintes"))
            for (seed in 1..4) {
                val file = File(folder, "$seed.wav")
                write(SelfTestSound.song(seed, 24, 44_100), file)
                val samples = SoundPrint.decode(file) ?: return "son illisible"
                if (samples.size < Fingerprint.RATE * 20) return "son lu trop court : ${samples.size}"
                val number = store.reserve()
                store.add(SoundStore.Item(number, "$seed", "Essai $seed", 1, null), Fingerprint.ofSong(samples, number))
            }
            val rate = Fingerprint.RATE
            val start = rate * 9 + 333
            val excerpt = SelfTestSound.noisy(SelfTestSound.song(3, 24, rate).copyOfRange(start, start + rate * 6), 0.02f)
            // Rouverte, comme après une fermeture de l'app.
            val again = SoundStore(File(folder, "empreintes"))
            val found = again.find(excerpt) ?: return "extrait non reconnu"
            if (found.item.path != "3") return "mauvais morceau : ${found.item.path}"
            if (kotlin.math.abs(found.position - 9.02) > 0.3) return "mauvais moment : ${found.position}"
            again.find(SelfTestSound.noisy(SelfTestSound.song(9, 6, rate), 0.02f))?.let { return "inconnu pris pour ${it.item.path}" }
            return "ok"
        } finally {
            folder.deleteRecursively()
        }
    }

    /** Fichier WAV stéréo 16 bits. */
    private fun write(sound: FloatArray, file: File) {
        val size = sound.size * 4
        val out = ByteBuffer.allocate(44 + size).order(ByteOrder.LITTLE_ENDIAN)
        out.put("RIFF".toByteArray()).putInt(36 + size).put("WAVEfmt ".toByteArray()).putInt(16)
        out.putShort(1).putShort(2).putInt(44_100).putInt(44_100 * 4).putShort(4).putShort(16)
        out.put("data".toByteArray()).putInt(size)
        for (value in sound) {
            val level = (value.coerceIn(-1f, 1f) * 32_767).toInt().toShort()
            out.putShort(level).putShort(level)
        }
        file.writeBytes(out.array())
    }
}
