package com.faxel.app.playback

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import com.faxel.app.data.Prefs
import com.faxel.app.data.VoiceOrders
import com.faxel.app.data.VoskEngine
import org.json.JSONObject
import java.util.Locale

/**
 * Mains libres dans le lecteur vidéo : « cinéma, pause ». Reconnu sur le téléphone par Vosk, sans Internet, rien n'est enregistré.
 * Le micro n'est ouvert que si la fonction est allumée, le lecteur à l'écran et l'app au premier plan ; un repère le montre.
 */
object HandsFree {
    /** Le micro écoute en ce moment. */
    var listening by mutableStateOf(false)
        private set

    private val main = Handler(Looper.getMainLooper())
    @Volatile private var turn = 0

    val language: String get() = Locale.getDefault().language.takeIf { it in VoiceOrders.words } ?: "en"

    fun allowed(context: Context): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    @SuppressLint("MissingPermission")
    fun start(context: Context) {
        val app = context.applicationContext
        if (listening || !Prefs.handsFree.value || !allowed(app) || !VoskEngine.ready(app, language)) return
        val mine = ++turn
        listening = true
        Thread {
            var recorder: AudioRecord? = null
            var echo: AcousticEchoCanceler? = null
            try {
                val recognizer = VoskEngine.commands(app, language, VoiceOrders.phrases(language)) ?: return@Thread
                try {
                    val size = maxOf(AudioRecord.getMinBufferSize(16_000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT), 6_400)
                    val record = AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, 16_000, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, size)
                    recorder = record
                    if (record.state != AudioRecord.STATE_INITIALIZED) return@Thread
                    // Le son du film lui-même est retiré de ce qu'entend le micro, quand le téléphone sait le faire.
                    if (AcousticEchoCanceler.isAvailable()) echo = runCatching { AcousticEchoCanceler.create(record.audioSessionId)?.apply { enabled = true } }.getOrNull()
                    record.startRecording()
                    val buffer = ShortArray(3_200)
                    while (turn == mine) {
                        val read = record.read(buffer, 0, buffer.size)
                        if (read <= 0) break
                        if (recognizer.acceptWaveForm(buffer, read)) {
                            val text = JSONObject(recognizer.result).optString("text")
                            VoiceOrders.parse(text, language)?.let { main.post { if (turn == mine) obey(it.first, text) } }
                        }
                    }
                } finally {
                    recognizer.close()
                }
            } catch (_: Throwable) {
                // Micro pris par une autre app (appel…) : on n'écoute simplement plus.
            } finally {
                runCatching { echo?.release() }
                runCatching { recorder?.stop() }
                runCatching { recorder?.release() }
                main.post { if (turn == mine) listening = false }
            }
        }.apply { isDaemon = true; name = "mains-libres" }.start()
    }

    fun stop() {
        turn++
        listening = false
    }

    private fun obey(order: String, text: String) {
        when (order) {
            "pause" -> VideoState.pause()
            "play" -> VideoState.player?.play()
            "forward" -> VideoState.seekBy(10_000)
            "back" -> VideoState.seekBy(-10_000)
            "next" -> VideoState.next()
            "louder" -> VideoState.applyVolumeLevelFromGesture((VideoState.gestureStartVolume() + 0.15f).coerceAtMost(1f))
            "quieter" -> VideoState.applyVolumeLevelFromGesture(VideoState.gestureStartVolume() - 0.15f)
        }
        VideoState.notice = "voice:$text"
    }
}
