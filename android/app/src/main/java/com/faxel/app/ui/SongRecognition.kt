package com.faxel.app.ui

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import com.faxel.app.R
import com.faxel.app.data.Fingerprint
import com.faxel.app.data.PhoneRecognition
import com.faxel.app.data.Prefs
import com.faxel.app.data.SearchResult
import com.faxel.app.data.SoundLibrary
import com.faxel.app.data.SoundStore
import com.faxel.app.data.VoskEngine
import com.faxel.app.engine.Engine
import java.util.Locale
import kotlin.math.abs

/**
 * Reconnaissance d'un morceau :
 * 1. l'empreinte de l'extrait est comparée à celles de la bibliothèque (hors ligne, en quelques secondes) ;
 * 2. sinon, les paroles entendues sont transcrites puis cherchées en ligne ;
 * 3. à tout moment, la recherche musicale du téléphone peut prendre le relais ([PhoneRecognition]).
 */
class SongRecognizer(private val context: Context) {
    enum class State { IDLE, LISTENING, LYRICS_LISTEN, SEARCHING, FOUND, CANDIDATES, FAILED }

    var state by mutableStateOf(State.IDLE); private set
    var message by mutableStateOf<String?>(null); private set
    var found by mutableStateOf<SoundStore.Item?>(null); private set
    /** Où en est le morceau reconnu, en secondes. */
    var position by mutableIntStateOf(0); private set
    var heard by mutableStateOf(""); private set
    var candidates by mutableStateOf<List<SearchResult>>(emptyList()); private set
    var level by mutableFloatStateOf(0f); private set
    var continuous by mutableStateOf(false); private set
    val history = mutableStateListOf<String>()

    private val main = Handler(Looper.getMainLooper())
    @Volatile private var running = false
    private var thread: Thread? = null
    private var speech: SpeechRecognizer? = null

    /** Le micro brut, sans les corrections prévues pour la voix, qui abîment la musique. */
    private fun source(): Int {
        val manager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        val raw = manager?.getProperty(AudioManager.PROPERTY_SUPPORT_AUDIO_SOURCE_UNPROCESSED) == "true"
        return if (raw) MediaRecorder.AudioSource.UNPROCESSED else MediaRecorder.AudioSource.VOICE_RECOGNITION
    }

    @SuppressLint("MissingPermission")
    fun listen(keepListening: Boolean = false) {
        if (running) return
        continuous = keepListening
        found = if (keepListening) found else null
        heard = ""
        candidates = emptyList()
        message = null
        state = State.LISTENING
        running = true
        thread = Thread {
            val rate = Fingerprint.RATE
            val min = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
            // Certains téléphones refusent le micro brut : on revient alors au micro ordinaire.
            val record = listOf(source(), MediaRecorder.AudioSource.MIC).firstNotNullOfOrNull { source ->
                runCatching {
                    AudioRecord(source, rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, maxOf(min, rate * 4))
                }.getOrNull()?.let { if (it.state == AudioRecord.STATE_INITIALIZED) it else { it.release(); null } }
            }
            if (record == null) {
                running = false
                main.post { fail(context.getString(R.string.recx_mic_busy)) }
                return@Thread
            }
            val keep = rate * 16
            val ring = ShortArray(keep)
            var filled = 0
            var written = 0L
            val chunk = ShortArray(rate / 8)
            val confirmation = Fingerprint.Confirmation()
            val began = System.currentTimeMillis()
            var nextTry = began + 3_000
            var lastId: String? = null
            record.startRecording()
            try {
                while (running) {
                    val n = record.read(chunk, 0, chunk.size)
                    if (n <= 0) continue
                    var peak = 0
                    for (i in 0 until n) {
                        ring[((written + i) % keep).toInt()] = chunk[i]
                        peak = maxOf(peak, abs(chunk[i].toInt()))
                    }
                    written += n
                    filled = minOf(keep, filled + n)
                    val shown = minOf(1f, peak / 32_768f * 4f)
                    main.post { level = shown }
                    val now = System.currentTimeMillis()
                    if (now >= nextTry) {
                        val size = minOf(filled, rate * 12)
                        val window = FloatArray(size) { ring[((written - size + it) % keep).toInt()] / 32_768f }
                        val heard = (written - size).toDouble() / rate
                        val match = SoundLibrary.find(context, window)
                        if (match != null && confirmation.accepts(match.item.number, match.score, match.position, heard) && match.item.path != lastId) {
                            lastId = match.item.path
                            main.post {
                                found = match.item
                                position = maxOf(0.0, match.position + size.toDouble() / rate).toInt()
                                if (history.firstOrNull() != match.item.title) history.add(0, match.item.title)
                                state = State.FOUND
                            }
                            if (!continuous) break
                        }
                        nextTry = System.currentTimeMillis() + if (continuous) 3_000 else 1_200
                    }
                    if (!continuous && now - began > 13_000) {
                        // Pas d'empreinte connue : on passe aux paroles.
                        val size = minOf(filled, rate * 12)
                        val pcm = ShortArray(size) { ring[((written - size + it) % keep).toInt()] }
                        record.stop()
                        running = false
                        lyrics(pcm)
                        break
                    }
                }
            } finally {
                runCatching { record.stop() }
                record.release()
                running = false
                main.post { level = 0f; if (state == State.LISTENING) state = if (found != null) State.FOUND else State.IDLE }
            }
        }.apply { name = "song-recognizer"; start() }
    }

    /** Paroles : Vosk (sur le téléphone) si le modèle de la langue est installé, sinon la reconnaissance vocale d'Android. */
    private fun lyrics(pcm: ShortArray) {
        val language = Locale.getDefault().language
        if (VoskEngine.supports(language) && VoskEngine.ready(context, language) && VoskEngine.open(context, language)) {
            val text = VoskEngine.recognize(pcm, language).orEmpty()
            main.post { heard = text; search() }
            return
        }
        main.post { listenWithAndroid() }
    }

    private fun listenWithAndroid() {
        if (!SpeechRecognizer.isRecognitionAvailable(context)) { search(); return }
        state = State.LYRICS_LISTEN
        val recognizer = SpeechRecognizer.createSpeechRecognizer(context)
        speech = recognizer
        recognizer.setRecognitionListener(object : RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) { level = ((rmsdB + 2f) / 12f).coerceIn(0f, 1f) }
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onError(error: Int) { finishSpeech(); search() }
            override fun onResults(results: Bundle?) {
                heard = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty().ifBlank { heard }
                finishSpeech()
                search()
            }
            override fun onPartialResults(partial: Bundle?) {
                partial?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.takeIf { it.isNotBlank() }?.let { heard = it }
            }
            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            .putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 4_000L)
            .putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_MINIMUM_LENGTH_MILLIS, 8_000L)
        runCatching { recognizer.startListening(intent) }.onFailure { finishSpeech(); search() }
    }

    private fun finishSpeech() {
        level = 0f
        speech?.let { runCatching { it.destroy() } }
        speech = null
    }

    private fun search() {
        val words = heard.split(Regex("\\s+")).filter { it.isNotBlank() }
        if (words.size < 3) {
            fail(if (SoundLibrary.count < SoundLibrary.wanted) context.getString(R.string.recx_none_partial, SoundLibrary.count, SoundLibrary.wanted)
                 else context.getString(R.string.recx_none))
            return
        }
        state = State.SEARCHING
        Engine.search(words.takeLast(14).joinToString(" ") + " lyrics") { results ->
            candidates = results.take(6)
            state = if (results.isEmpty()) State.FAILED else State.CANDIDATES
            if (results.isEmpty()) message = context.getString(R.string.recx_none)
        }
    }

    private fun fail(text: String) {
        message = text
        state = State.FAILED
    }

    fun stop() {
        running = false
        finishSpeech()
        continuous = false
        if (state == State.LISTENING || state == State.LYRICS_LISTEN) state = if (found != null) State.FOUND else State.IDLE
    }
}

/** Écran « Reconnaître un morceau » (micro, empreinte maison, paroles). */
@Composable
fun SongRecognitionDialog(onClose: () -> Unit) {
    val context = LocalContext.current
    val recognizer = remember { SongRecognizer(context.applicationContext) }
    var query by remember { mutableStateOf("") }
    var working by remember { mutableStateOf(false) }
    var note by remember { mutableStateOf<String?>(null) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) recognizer.listen() else note = context.getString(R.string.recx_mic_denied)
    }
    fun start(continuous: Boolean = false) {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            recognizer.listen(continuous)
        } else permission.launch(Manifest.permission.RECORD_AUDIO)
    }
    LaunchedEffect(Unit) {
        SoundLibrary.urgent = true
        SoundLibrary.refresh(context, Engine.entries)
        start()
    }
    DisposableEffect(Unit) { onDispose { recognizer.stop(); SoundLibrary.urgent = false } }

    fun download(text: String, media: String, name: String?) {
        working = true
        note = null
        Engine.search(text.trim() + if (media == "audio") " audio" else " clip officiel") { results ->
            working = false
            val first = results.firstOrNull()
            if (first == null) { note = context.getString(R.string.rec_none); return@search }
            Engine.download(listOf(Triple(first.url, name ?: first.title, null)), media, if (media == "audio") "Meilleure" else Prefs.defaultQuality.value) {
                DownloadModel.sent = it
            }
        }
    }
    fun downloadResult(result: SearchResult, media: String) {
        Engine.download(listOf(Triple(result.url, result.title, null)), media, if (media == "audio") "Meilleure" else Prefs.defaultQuality.value) {
            DownloadModel.sent = it
        }
    }

    val busy = recognizer.state == SongRecognizer.State.LISTENING || recognizer.state == SongRecognizer.State.LYRICS_LISTEN
    val pulse = rememberInfiniteTransition(label = "pulse")
    val grow by pulse.animateFloat(1f, 1.18f, infiniteRepeatable(tween(900), RepeatMode.Reverse), label = "grow")

    AlertDialog(
        onDismissRequest = { recognizer.stop(); onClose() },
        title = { Text(stringResource(R.string.rec_title)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp),
                horizontalAlignment = Alignment.CenterHorizontally) {
                Box(
                    Modifier.size(120.dp).scale(if (busy) grow + recognizer.level * 0.15f else 1f).clip(CircleShape)
                        .background(Brush.linearGradient(listOf(Color(0xFF14B8A6), Color(0xFF2563EB), Color(0xFF8B5CF6))))
                        .clickable { if (busy) recognizer.stop() else start() },
                    contentAlignment = Alignment.Center,
                ) { Icon(Icons.Rounded.GraphicEq, null, tint = Color.White, modifier = Modifier.size(52.dp)) }
                val status = when (recognizer.state) {
                    SongRecognizer.State.IDLE -> stringResource(R.string.recx_tap)
                    SongRecognizer.State.LISTENING -> stringResource(if (recognizer.continuous) R.string.recx_listening_cont else R.string.recx_listening)
                    SongRecognizer.State.LYRICS_LISTEN -> stringResource(R.string.recx_lyrics_listen)
                    SongRecognizer.State.SEARCHING -> stringResource(R.string.recx_searching)
                    SongRecognizer.State.FOUND -> stringResource(R.string.recx_found)
                    SongRecognizer.State.CANDIDATES -> stringResource(R.string.recx_candidates)
                    SongRecognizer.State.FAILED -> recognizer.message ?: stringResource(R.string.recx_none)
                }
                Text(status, textAlign = TextAlign.Center, fontWeight = FontWeight.SemiBold,
                    color = if (recognizer.state == SongRecognizer.State.FAILED) Color(0xFFFF9F0A) else Color.Unspecified)
                if (recognizer.heard.isNotBlank()) Text("« ${recognizer.heard} »", fontStyle = FontStyle.Italic, fontSize = 13.sp, color = Muted, textAlign = TextAlign.Center)
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                    Text(stringResource(R.string.recx_continuous), Modifier.weight(1f))
                    Switch(checked = recognizer.continuous, onCheckedChange = { on -> recognizer.stop(); if (on) start(true) })
                }

                recognizer.found?.let { match ->
                    val title = match.title
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Color(0x2214B8A6)).padding(12.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(title, fontWeight = FontWeight.Bold, fontSize = 17.sp)
                        val total = recognizer.position
                        Text(stringResource(R.string.recx_in_library, "%d:%02d".format(total / 60, total % 60)), fontSize = 12.sp, color = Color(0xFF14B8A6))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Engine.entry(match.path)?.let { entry ->
                                Button(onClick = {
                                    recognizer.stop()
                                    onClose()
                                    openEntry(context, entry, listOf(entry)) {}
                                }) { Text(stringResource(R.string.open)) }
                            }
                            OutlinedButton(onClick = { download(title, "video", title) }, enabled = !working) { Text(stringResource(R.string.rec_video)) }
                        }
                    }
                }

                recognizer.candidates.forEach { result ->
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) {
                            Text(result.title, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 2)
                            Text(result.uploader, fontSize = 12.sp, color = Muted, maxLines = 1)
                        }
                        TextButton(onClick = { downloadResult(result, "audio") }) { Text(stringResource(R.string.recx_sound)) }
                        TextButton(onClick = { downloadResult(result, "video") }) { Text(stringResource(R.string.recx_clip)) }
                    }
                }

                if (recognizer.history.size > 1) {
                    Text(stringResource(R.string.recx_history), fontWeight = FontWeight.Bold, modifier = Modifier.fillMaxWidth())
                    recognizer.history.forEach { Text("• $it", fontSize = 13.sp, modifier = Modifier.fillMaxWidth()) }
                }

                HorizontalDivider()
                Text(stringResource(R.string.recx_phone_title), fontWeight = FontWeight.SemiBold, modifier = Modifier.fillMaxWidth())
                Text(stringResource(R.string.recx_phone_text), fontSize = 12.sp, color = Muted, modifier = Modifier.fillMaxWidth())
                Button(onClick = {
                    recognizer.stop()
                    note = if (PhoneRecognition.ask(context)) null else context.getString(R.string.rec_no_app)
                }, modifier = Modifier.fillMaxWidth()) { Text(stringResource(R.string.recx_phone_button)) }
                OutlinedTextField(query, { query = it }, singleLine = true, modifier = Modifier.fillMaxWidth(),
                    placeholder = { Text(stringResource(R.string.rec_field)) })
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    Button(onClick = { download(query, "audio", query.trim()) }, enabled = query.trim().length >= 2 && !working, modifier = Modifier.weight(1f)) {
                        Text(stringResource(R.string.recx_sound))
                    }
                    OutlinedButton(onClick = { download(query, "video", query.trim()) }, enabled = query.trim().length >= 2 && !working, modifier = Modifier.weight(1f)) {
                        Text(stringResource(R.string.recx_clip))
                    }
                }
                if (working) LinearProgressIndicator(Modifier.fillMaxWidth())
                note?.let { Text(it, color = Color(0xFFFF9F0A), fontSize = 13.sp) }

                HorizontalDivider()
                Text(stringResource(R.string.recx_library_known, SoundLibrary.count, maxOf(SoundLibrary.count, SoundLibrary.wanted)), fontWeight = FontWeight.SemiBold, modifier = Modifier.fillMaxWidth())
                if (SoundLibrary.indexing) {
                    LinearProgressIndicator(progress = { SoundLibrary.count.toFloat() / maxOf(1, SoundLibrary.wanted) }, modifier = Modifier.fillMaxWidth())
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(stringResource(if (SoundLibrary.cooling) R.string.recx_cooling else R.string.recx_usable), fontSize = 12.sp, color = Muted, modifier = Modifier.weight(1f))
                        TextButton(onClick = { SoundLibrary.stop() }) { Text(stringResource(R.string.recx_stop)) }
                    }
                }
                if (SoundLibrary.unreadable > 0) Text(stringResource(R.string.recx_unreadable, SoundLibrary.unreadable), fontSize = 12.sp, color = Muted, modifier = Modifier.fillMaxWidth())
                Text(stringResource(R.string.recx_explain2), fontSize = 12.sp, color = Muted)
            }
        },
        confirmButton = { TextButton(onClick = { recognizer.stop(); onClose() }) { Text(stringResource(R.string.close)) } },
    )
}
