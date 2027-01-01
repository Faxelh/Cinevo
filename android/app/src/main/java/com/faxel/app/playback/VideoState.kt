package com.faxel.app.playback

import android.content.Context
import android.media.AudioManager
import android.media.audiofx.LoudnessEnhancer
import android.net.Uri
import android.util.Rational
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.exoplayer.ExoPlayer
import com.faxel.app.data.Prefs
import com.faxel.app.data.Subtitles
import com.faxel.app.data.SubtitleFile
import com.faxel.app.data.SubtitleFormat
import java.io.File
import java.util.Locale
import kotlin.math.log10

/** Lecteur vidéo (plein écran, image dans l'image, sous-titres automatiques, reprise). */
object VideoState {
    var player: ExoPlayer? = null
        private set
    var open by mutableStateOf(false)
        private set
    var title by mutableStateOf("")
        private set
    var isPlaying by mutableStateOf(false)
        private set
    var inPip by mutableStateOf(false)
    var aspect by mutableStateOf(Rational(16, 9))
        private set

    /** Fichiers de la liste en cours (pour « épisode suivant », filigrane…). */
    var files by mutableStateOf<List<File>>(emptyList())
        private set
    var index by mutableStateOf(0)
        private set
    var speed by mutableStateOf(1f)
        private set
    var repeatOne by mutableStateOf(false)
        private set
    /** « Épisode suivant » annulé pour cette vidéo. */
    var cancelAutoNext by mutableStateOf(false)
        private set

    /** La vidéo suivante ne démarre pas seule : annulée cette fois, ou réglage désactivé. */
    val stopsAtEnd: Boolean get() = cancelAutoNext || !Prefs.autoNextVideo.value
    var sleepEnd by mutableStateOf<Long?>(null)
        private set
    var sleepAtEnd by mutableStateOf(false)
        private set
    /** Appui long : ×2 tant que le doigt reste posé. */
    var boosted by mutableStateOf(false)
        private set
    var volumeLevel by mutableStateOf(1f)
        private set
    private var volumeEnhancer: LoudnessEnhancer? = null
    private var enhancerSessionId = 0
    /** 0 = image entière, 1 = remplir l'écran, 2 = étirer. */
    var resize by mutableStateOf(0)
    /** Pistes de sous-titres et audio de la vidéo en cours. */
    var tracksVersion by mutableStateOf(0)
        private set
    var notice by mutableStateOf<String?>(null)

    val current: File? get() = files.getOrNull(index)

    // --- Deuxième langue de sous-titres (affichée en haut, en jaune) -------------------------
    var secondSubtitle by mutableStateOf<File?>(null)
        private set
    private var secondCues: List<com.faxel.app.data.SubtitleFormat.Cue> = emptyList()

    fun chooseSecondSubtitle(file: File?) {
        secondSubtitle = file
        secondCues = file?.let { runCatching { com.faxel.app.data.SubtitleFormat.parse(com.faxel.app.data.SubtitleFormat.readText(it)) }.getOrNull() }.orEmpty()
    }

    /** Texte de la deuxième langue à l'instant donné. */
    fun secondText(): String? {
        if (secondCues.isEmpty()) return null
        val position = player?.currentPosition ?: return null
        return secondCues.firstOrNull { position >= it.start && position <= it.end }?.text
    }
    val hasNext: Boolean get() = index + 1 < files.size

    private val handler = android.os.Handler(android.os.Looper.getMainLooper())
    /** Minuterie de sommeil : le son baisse doucement pendant 20 s, puis la vidéo se met en pause. */
    private val sleepRunnable = Runnable {
        val exo = player
        if (exo == null) {
            sleepEnd = null
            return@Runnable
        }
        val start = exo.volume
        val steps = 20
        for (i in 1..steps) {
            handler.postDelayed({
                val current = player ?: return@postDelayed
                if (i < steps) {
                    current.volume = start * (1f - i / steps.toFloat())
                } else {
                    current.pause()
                    current.volume = start
                    sleepEnd = null
                    notice = "sleep"
                }
            }, i * 1_000L)
        }
    }

    private lateinit var appContext: Context
    private val positions by lazy { appContext.getSharedPreferences("positions", Context.MODE_PRIVATE) }

    /** Position enregistrée d'une vidéo (ms), 0 si elle n'a pas été commencée. */
    fun savedPosition(path: String): Long =
        if (::appContext.isInitialized) positions.getLong(path, 0L) else 0L
    private val translatedSubtitles = mutableMapOf<String, MutableList<SubtitleFile>>()

    /** Début demandé pour la prochaine vidéo ouverte (« Trouver une réplique ») : chemin et ms. */
    var pendingStart: Pair<String, Long>? = null

    fun play(context: Context, files: List<File>, start: Int) {
        appContext = context.applicationContext
        if (files.isEmpty()) return
        // Un passage précis a été demandé, ou le lecteur est déjà ouvert : c'est celui de Cinevo.
        if (Prefs.videoPlayer.value != "cinevo" && pendingStart == null && !open) {
            val file = files[start.coerceIn(files.indices)]
            if (OtherPlayer.open(appContext, file, Prefs.videoPlayer.value, savedPosition(file.absolutePath))) return AudioConnection.pause()
        }
        VideoDubber.stop()
        AudioConnection.pause()
        val exo = player ?: ExoPlayer.Builder(appContext)
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), true)
            .setHandleAudioBecomingNoisy(true)
            .setSeekBackIncrementMs(10_000)
            .setSeekForwardIncrementMs(10_000)
            .build().also { created ->
                player = created
                created.addListener(listener)
                com.faxel.app.data.MySpace.watch(created, video = true)
            }
        exo.trackSelectionParameters = exo.trackSelectionParameters.buildUpon()
            .setPreferredTextLanguage(if (Prefs.autoSubtitles.value) Locale.getDefault().language else null)
            .setPreferredAudioLanguage(Locale.getDefault().language)
            .build()
        // Seule la vidéo ouverte reçoit tout de suite ses sous-titres : chercher et préparer ceux de
        // toute la liste (parfois des centaines de fichiers) bloquait l'écran à l'ouverture.
        val index = start.coerceIn(files.indices)
        val items = files.mapIndexed { i, f -> if (i == index) item(f) else plainItem(f) }
        val saved = positions.getLong(files[index].absolutePath, 0L)
        resetRecall()
        val asked = pendingStart?.takeIf { it.first == files[index].absolutePath }?.second
        pendingStart = null
        exo.setMediaItems(items, index, asked?.let { (it - 1_500).coerceAtLeast(0L) } ?: if (saved > 10_000) saved else 0L)
        exo.repeatMode = if (repeatOne) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
        handler.removeCallbacks(countdownTick)
        nextCountdown = null
        exo.pauseAtEndOfMediaItems = sleepAtEnd || stopsAtEnd
        exo.setPlaybackSpeed(speed)
        exo.prepare()
        exo.play()
        completeItems(files, index)
        bindVolumeEnhancer(exo.audioSessionId)
        this.files = files
        this.index = index
        cancelAutoNext = false
        title = files[index].nameWithoutExtension
        open = true
        if (asked == null && saved > 10_000) prepareRecall(files[index], saved)
        if (asked == null) resumeFromElsewhere(files[index])
        watchFlashes()
        HandsFree.start(appContext)
    }

    /** L'image d'abord : l'examen des flashs commence deux secondes après. */
    fun watchFlashes() {
        FlashGuard.stop()
        if (!Prefs.flashAlert.value) return
        val path = current?.absolutePath ?: return
        handler.postDelayed({
            val exo = player ?: return@postDelayed
            if (current?.absolutePath == path) FlashGuard.start(appContext, File(path), exo.currentPosition / 1000.0)
        }, 2_000)
    }

    // --- Reprise partout -------------------------------------------------------------------------

    private fun languageOf(type: Int): String? =
        choices(type).firstOrNull { it.selected }?.let { it.group.getFormat(it.index).language.orEmpty() }

    private fun tellDevices(path: String, position: Long, duration: Long, now: Boolean) {
        if (!com.faxel.app.data.DeviceLink.isOn) return
        com.faxel.app.data.DeviceLink.mark(path, position / 1000.0, duration.coerceAtLeast(0L) / 1000.0, languageOf(C.TRACK_TYPE_AUDIO).orEmpty(),
            languageOf(C.TRACK_TYPE_TEXT) ?: "off", now)
    }

    /** Un autre appareil associé est allé ailleurs dans cette vidéo depuis la dernière fois : on continue là-bas. */
    private fun resumeFromElsewhere(file: File) {
        if (!com.faxel.app.data.DeviceLink.isOn) return
        val path = file.absolutePath
        val since = lastSeen(path)
        // La durée et les pistes sont connues un instant après l'ouverture.
        handler.postDelayed({
            val shown = player ?: return@postDelayed
            if (current?.absolutePath != path) return@postDelayed
            val opened = shown.currentPosition
            com.faxel.app.data.DeviceLink.newer(path, shown.duration.coerceAtLeast(0L) / 1000.0, since) { mark ->
                val exo = player ?: return@newer
                // On n'interrompt pas quelqu'un qui a déjà avancé, ou qui regarde le rappel.
                if (current?.absolutePath != path || recallStep != null || kotlin.math.abs(exo.currentPosition - opened) > 8_000) return@newer
                val target = (mark.position * 1000).toLong()
                if (kotlin.math.abs(target - exo.currentPosition) > 5_000) {
                    resetRecall()
                    exo.seekTo(if (target > 10_000) target else 0L)
                    if (target > 10_000) notice = "link:" + mark.name
                }
                useLanguage(C.TRACK_TYPE_AUDIO, mark.audio)
                if (mark.subtitles == "off") select(C.TRACK_TYPE_TEXT, null) else useLanguage(C.TRACK_TYPE_TEXT, mark.subtitles)
            }
        }, 1_200)
    }

    private fun useLanguage(type: Int, wanted: String) {
        if (wanted.isBlank()) return
        val all = choices(type)
        fun same(choice: TrackChoice) = choice.group.getFormat(choice.index).language.orEmpty().take(2).equals(wanted.take(2), ignoreCase = true)
        if (all.none { it.selected && same(it) }) all.firstOrNull { same(it) }?.let { select(type, it) }
    }

    // --- « Où en étais-je ? » ------------------------------------------------------------------

    private val seen by lazy { appContext.getSharedPreferences("positions_dates", Context.MODE_PRIVATE) }
    /** Le bouton est proposé (vidéo laissée depuis trois jours ou plus). */
    var recallOffered by mutableStateOf(false)
        private set
    /** Passage en cours du rappel (null : pas de rappel). */
    var recallStep by mutableStateOf<Int?>(null)
        private set
    var recallClips: List<com.faxel.app.data.Recall.Clip> = emptyList()
        private set
    /** L'endroit de l'arrêt : le rappel y ramène toujours. */
    private var recallStop = 0L
    private var openedAt = -1L

    private fun resetRecall() {
        handler.removeCallbacks(recallTick)
        handler.removeCallbacks(recallHide)
        recallStep = null
        recallOffered = false
        recallClips = emptyList()
        openedAt = -1L
    }

    private val recallHide = Runnable { recallOffered = false }

    private val recallTick = object : Runnable {
        override fun run() {
            val step = recallStep ?: return
            val exo = player ?: return resetRecall()
            val clip = recallClips.getOrNull(step) ?: return resetRecall()
            if (exo.currentPosition >= (clip.end * 1000).toLong()) {
                moveRecall(step + 1)
                if (recallStep == null) return
            }
            handler.postDelayed(this, 150)
        }
    }

    /** La date ne change qu'après 30 s de film : ouvrir puis refermer ne compte pas comme regarder. */
    private fun rememberSeen(path: String, position: Long) {
        if (openedAt >= 0 && kotlin.math.abs(position - openedAt) < 30_000) return
        openedAt = -1L
        seen.edit().putLong(path, System.currentTimeMillis()).apply()
    }

    /** Dernière fois (s) : notée par le lecteur, sinon dans l'historique ; 0 si inconnue. */
    private fun lastSeen(path: String): Double {
        val date = seen.getLong(path, 0L)
        if (date > 0) return date / 1000.0
        return com.faxel.app.data.MySpace.journal.events.firstOrNull { it.path == path }?.let { it.start + it.seconds } ?: 0.0
    }

    private fun prepareRecall(file: File, stop: Long) {
        openedAt = stop
        val path = file.absolutePath
        if (!Prefs.recallOffer.value || !com.faxel.app.data.Recall.due(lastSeen(path), System.currentTimeMillis() / 1000.0)) return
        val delay = delayFor(file)
        Thread {
            val clips = runCatching {
                val lines = Subtitles.find(file).firstOrNull()?.file?.let { SubtitleFormat.parse(SubtitleFormat.readText(it)) }.orEmpty()
                    .map { com.faxel.app.data.Recall.Line((it.start + delay) / 1000.0, (it.end + delay) / 1000.0, com.faxel.app.data.Recall.spoken(it.text)) }
                    .sortedBy { it.start }
                com.faxel.app.data.Recall.plan(stop / 1000.0, lines, SceneScan.saved(path).map { it / 1000.0 })
            }.getOrDefault(emptyList())
            if (clips.isNotEmpty()) handler.post {
                if (player == null || current?.absolutePath != path || openedAt != stop) return@post
                recallClips = clips
                recallStop = stop
                recallOffered = true
                handler.postDelayed(recallHide, 20_000)
            }
        }.apply { priority = Thread.MIN_PRIORITY; isDaemon = true; name = "recall" }.start()
    }

    fun startRecall() {
        if (!recallOffered || recallClips.isEmpty()) return
        handler.removeCallbacks(recallHide)
        recallOffered = false
        showRecall(0)
        player?.play()
        handler.removeCallbacks(recallTick)
        handler.postDelayed(recallTick, 150)
    }

    private fun moveRecall(step: Int) = if (step < recallClips.size) showRecall(step) else endRecall()

    private fun showRecall(step: Int) {
        recallStep = step
        player?.seekTo((recallClips[step].start * 1000).toLong())
    }

    /** Fin du rappel, ou « Passer le rappel » : retour à l'endroit de l'arrêt. */
    fun endRecall() {
        if (recallStep == null) return
        handler.removeCallbacks(recallTick)
        recallStep = null
        player?.seekTo(recallStop)
        notice = "recall"
    }

    /**
     * Copie nettoyée d'un fichier de sous-titres (deux lignes équilibrées, typographie,
     * minutage à la vitesse de lecture). L'original de l'utilisateur n'est jamais modifié.
     */
    private fun polished(sub: SubtitleFile): File {
        if (!sub.file.name.endsWith(".srt", true) && !sub.file.name.endsWith(".vtt", true)) return sub.file
        if (!::appContext.isInitialized) return sub.file
        return runCatching {
            val bytes = sub.file.readBytes()
            val utf8 = SubtitleFormat.isUtf8(bytes)
            val polish = Prefs.subtitlePolish.value
            // Déjà en UTF-8 et pas de mise en forme : le fichier d'origine sert tel quel.
            if (!polish && utf8) return sub.file
            val folder = File(appContext.cacheDir, "sous-titres").apply { mkdirs() }
            val out = File(folder, "${sub.file.absolutePath.hashCode()}${if (polish) "_v2" else "_utf8"}.srt")
            if (!out.exists() || out.lastModified() < sub.file.lastModified()) {
                val french = (sub.language ?: "").startsWith("fr") ||
                    Locale.getDefault().language.startsWith("fr")
                // Accents corrigés (Windows-1252 → UTF-8) et, au choix, mise en forme soignée.
                val source = SubtitleFormat.decode(bytes)
                val text = if (polish) SubtitleFormat.comfort(source, french) else SubtitleFormat.write(SubtitleFormat.parse(source))
                if (text.isBlank()) return sub.file
                out.writeText(text, Charsets.UTF_8)
            }
            out
        }.getOrDefault(sub.file)
    }

    /** Type du fichier réellement donné au lecteur (une copie soignée est toujours en SRT). */
    private fun mimeOf(file: File, sub: SubtitleFile): String =
        if (file.absolutePath != sub.file.absolutePath && file.name.endsWith(".srt", true)) "application/x-subrip" else sub.mime

    // MARK: Décalage des sous-titres (gardé pour chaque vidéo)

    private fun delayKey(video: File) = "subdelay:" + video.absolutePath
    fun delayFor(video: File?): Long =
        if (video == null || !::appContext.isInitialized) 0 else Prefs.prefs.getLong(delayKey(video), 0L)

    /** Copie décalée des sous-titres (ExoPlayer n'a pas de réglage de décalage). */
    private fun shifted(sub: File, video: File): File {
        val delay = delayFor(video)
        if (delay == 0L || !::appContext.isInitialized) return sub
        if (!sub.name.endsWith(".srt", true) && !sub.name.endsWith(".vtt", true)) return sub
        return runCatching {
            val folder = File(appContext.cacheDir, "sous-titres").apply { mkdirs() }
            val out = File(folder, "${sub.absolutePath.hashCode()}_$delay.srt")
            if (!out.exists() || out.lastModified() < sub.lastModified()) {
                val cues = SubtitleFormat.parse(SubtitleFormat.readText(sub))
                if (cues.isEmpty()) return sub
                for (cue in cues) {
                    cue.start = (cue.start + delay).coerceAtLeast(0)
                    cue.end = (cue.end + delay).coerceAtLeast(cue.start + 200)
                }
                out.writeText(SubtitleFormat.write(cues), Charsets.UTF_8)
            }
            out
        }.getOrDefault(sub)
    }

    /** Fichier de sous-titres choisi dans le lecteur (d'après le nom de la piste). */
    fun selectedSubtitleFile(): File? {
        val video = current ?: return null
        val all = translatedSubtitles[video.absolutePath].orEmpty() + Subtitles.find(video)
        val label = choices(C.TRACK_TYPE_TEXT).firstOrNull { it.selected }?.label
        return (all.firstOrNull { it.label == label } ?: all.firstOrNull())?.file
    }

    /** Change le décalage (ms, positif = plus tard) et recharge les sous-titres sans perdre la position. */
    fun setSubtitleDelay(ms: Long) {
        val video = current ?: return
        val value = ms.coerceIn(-30_000L, 30_000L)
        if (value == delayFor(video)) return
        Prefs.prefs.edit().apply { if (value == 0L) remove(delayKey(video)) else putLong(delayKey(video), value) }.apply()
        val exo = player ?: return
        val wasPlaying = exo.isPlaying
        val position = exo.currentPosition
        val language = choices(C.TRACK_TYPE_TEXT).firstOrNull { it.selected }?.let { it.group.getFormat(it.index).language }
        if (language != null) {
            exo.trackSelectionParameters = exo.trackSelectionParameters.buildUpon().setPreferredTextLanguage(language).build()
        }
        val currentIndex = exo.currentMediaItemIndex.coerceAtLeast(0)
        val mediaItems = (0 until exo.mediaItemCount).map { i -> if (i == currentIndex) item(video) else exo.getMediaItemAt(i) }
        if (mediaItems.isNotEmpty()) exo.setMediaItems(mediaItems, currentIndex, position) else exo.setMediaItem(item(video), position)
        exo.prepare()
        exo.playWhenReady = wasPlaying
        tracksVersion++
    }

    private fun plainItem(file: File): MediaItem = MediaItem.Builder()
        .setUri(Uri.fromFile(file))
        .setMediaId(file.absolutePath)
        .setMediaMetadata(MediaMetadata.Builder().setTitle(file.nameWithoutExtension).build())
        .build()

    private var buildGeneration = 0

    /** Prépare en arrière-plan les sous-titres des autres vidéos de la liste, puis les ajoute sans couper la lecture. */
    private fun completeItems(files: List<File>, skip: Int) {
        val generation = ++buildGeneration
        if (files.size < 2) return
        Thread {
            val built = files.mapIndexed { i, f ->
                if (i == skip || generation != buildGeneration) null
                else runCatching { item(f) }.getOrNull()?.takeIf { it.localConfiguration?.subtitleConfigurations?.isNotEmpty() == true }
            }
            handler.post {
                val exo = player ?: return@post
                if (generation != buildGeneration) return@post
                built.forEachIndexed { i, ready ->
                    if (ready != null && i < exo.mediaItemCount && i != exo.currentMediaItemIndex &&
                        exo.getMediaItemAt(i).mediaId == files[i].absolutePath) {
                        runCatching { exo.replaceMediaItem(i, ready) }
                    }
                }
            }
        }.apply { priority = Thread.MIN_PRIORITY; isDaemon = true; name = "subtitles-prepare" }.start()
    }

    private fun item(file: File): MediaItem {
        val subtitles = (translatedSubtitles[file.absolutePath].orEmpty() + Subtitles.find(file))
            .distinctBy { it.file.absolutePath }
        val configs = subtitles.mapIndexed { i, sub ->
            val ready = shifted(polished(sub), file)
            MediaItem.SubtitleConfiguration.Builder(Uri.fromFile(ready))
                .setMimeType(mimeOf(ready, sub))
                .setLanguage(sub.language)
                .setLabel(sub.label)
                .setSelectionFlags(if (i == 0 && Prefs.autoSubtitles.value) C.SELECTION_FLAG_DEFAULT else 0)
                .build()
        }
        return MediaItem.Builder()
            .setUri(Uri.fromFile(file))
            .setMediaId(file.absolutePath)
            .setMediaMetadata(MediaMetadata.Builder().setTitle(file.nameWithoutExtension).build())
            .setSubtitleConfigurations(configs)
            .build()
    }

    /** Ajoute la piste traduite au média courant sans perdre sa position de lecture. */
    fun attachTranslatedSubtitle(subtitle: File) {
        val exo = player ?: return
        val currentFile = current ?: return
        val wasPlaying = exo.isPlaying
        val position = exo.currentPosition
        val language = subtitle.nameWithoutExtension.removeSuffix(".ia").substringAfterLast('.', "fr").takeIf { it.length in 2..3 } ?: "fr"
        val translated = SubtitleFile(
            file = subtitle,
            language = language,
            label = Locale(language).getDisplayLanguage(Locale.getDefault()).replaceFirstChar { it.titlecase() },
            forced = false,
        )
        translatedSubtitles.getOrPut(currentFile.absolutePath) { mutableListOf() }
            .apply { if (none { it.file.absolutePath == subtitle.absolutePath }) add(translated) }
        run {
            exo.trackSelectionParameters = exo.trackSelectionParameters.buildUpon()
                .setPreferredTextLanguage(language)
                .build()
        }
        val currentIndex = exo.currentMediaItemIndex.coerceAtLeast(0)
        val mediaItems = (0 until exo.mediaItemCount).map { mediaIndex ->
            if (mediaIndex == currentIndex) item(currentFile) else exo.getMediaItemAt(mediaIndex)
        }
        if (mediaItems.isNotEmpty()) {
            exo.setMediaItems(mediaItems, currentIndex, position)
        } else {
            exo.setMediaItem(item(currentFile), position)
        }
        exo.prepare()
        exo.playWhenReady = wasPlaying
        tracksVersion++
    }

    /** Dernière réplique affichée (pour la revoir, la copier ou la traduire) et son début (ms). */
    var cueText by mutableStateOf<String?>(null)
        private set
    var cueStartMs = 0L
        private set
    private var shownCues: List<androidx.media3.common.text.Cue> = emptyList()

    /** Mot en cours de la réplique affichée (« Mot à mot »), ou null. */
    fun spokenWord(): IntRange? {
        val text = shownCues.singleOrNull()?.text?.toString() ?: return null
        val start = cueStartMs / 1000.0
        return com.faxel.app.data.SubtitlePacing.spoken(text, start, Double.MAX_VALUE, (player?.currentPosition ?: return null) / 1000.0)
    }

    /** La réplique affichée, avec le mot en couleur. */
    fun cuesWith(word: IntRange?, color: Int): List<androidx.media3.common.text.Cue> {
        val cue = shownCues.singleOrNull() ?: return shownCues
        val text = cue.text ?: return shownCues
        if (word == null || word.last >= text.length) return shownCues
        val styled = android.text.SpannableString(text)
        styled.setSpan(android.text.style.ForegroundColorSpan(color), word.first, word.last + 1, android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        return listOf(cue.buildUpon().setText(styled).build())
    }

    /** Un sous-titre est affiché en ce moment. */
    var cueVisible by mutableStateOf(false)
        private set

    private val listener = object : Player.Listener {
        override fun onCues(cueGroup: androidx.media3.common.text.CueGroup) {
            val text = cueGroup.cues.mapNotNull { it.text?.toString()?.trim() }.filter { it.isNotEmpty() }.joinToString("\n")
            // Mode apprentissage : la vidéo s'arrête quand la réplique disparaît.
            if (cueVisible && text.isEmpty() && Prefs.pauseAfterCue.value) player?.let { if (it.isPlaying) it.pause() }
            if (cueVisible != text.isNotEmpty()) cueVisible = text.isNotEmpty()
            shownCues = cueGroup.cues
            if (text.isNotEmpty() && text != cueText) cueText = text
            // Le vrai début de la réplique, même après un saut au milieu.
            if (text.isNotEmpty()) cueStartMs = (cueGroup.presentationTimeUs / 1000).takeIf { it in 0..(player?.currentPosition ?: 0L) } ?: (player?.currentPosition ?: 0L)
        }

        override fun onAudioSessionIdChanged(audioSessionId: Int) {
            bindVolumeEnhancer(audioSessionId)
        }

        override fun onIsPlayingChanged(playing: Boolean) {
            isPlaying = playing
            if (!playing) savePosition()
        }

        override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
            title = mediaItem?.mediaMetadata?.title?.toString() ?: ""
            // Vidéo suivante atteinte avant la fin de la préparation : ses sous-titres tout de suite.
            val path = mediaItem?.mediaId
            if (mediaItem != null && path != null && mediaItem.localConfiguration?.subtitleConfigurations.isNullOrEmpty()) {
                val file = File(path)
                if (Subtitles.find(file).isNotEmpty()) {
                    handler.post {
                        val exo = player ?: return@post
                        val i = exo.currentMediaItemIndex
                        if (i >= 0 && exo.getMediaItemAt(i).mediaId == path) runCatching { exo.replaceMediaItem(i, item(file)) }
                    }
                }
            }
            index = player?.currentMediaItemIndex ?: index
            // Une autre vidéo : son rappel n'a rien à voir avec celle-ci.
            if (path != null && reason != Player.MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED) resetRecall()
            if (reason != Player.MEDIA_ITEM_TRANSITION_REASON_REPEAT) {
                chooseSecondSubtitle(null)
                if (reason != Player.MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED) watchFlashes()
                handler.removeCallbacks(countdownTick)
                nextCountdown = null
                cancelAutoNext = false
                player?.pauseAtEndOfMediaItems = sleepAtEnd || stopsAtEnd
            }
        }

        override fun onTracksChanged(tracks: androidx.media3.common.Tracks) {
            tracksVersion++
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            if (videoSize.width > 0 && videoSize.height > 0) {
                val ratio = videoSize.width.toFloat() * videoSize.pixelWidthHeightRatio / videoSize.height
                // Android n'accepte que des proportions entre 1:2,39 et 2,39:1 pour l'image dans l'image.
                val clamped = ratio.coerceIn(0.42f, 2.38f)
                aspect = Rational((clamped * 1000).toInt(), 1000)
            }
        }

        override fun onPlaybackStateChanged(state: Int) {
            if (state == Player.STATE_ENDED) {
                player?.currentMediaItem?.mediaId?.let {
                    positions.edit().remove(it).apply()
                    tellDevices(it, 0L, player?.duration ?: 0L, now = true)
                    // Vidéo regardée jusqu'au bout : comptée comme vue (suivi des séries, nettoyage).
                    com.faxel.app.data.SeriesStore.markWatched(it)
                }
            }
        }
    }

    private fun bindVolumeEnhancer(sessionId: Int) {
        if (sessionId <= 0 || sessionId == enhancerSessionId) return
        runCatching { volumeEnhancer?.release() }
        enhancerSessionId = sessionId
        volumeEnhancer = runCatching { LoudnessEnhancer(sessionId).apply { enabled = true } }.getOrNull()
        applyVolumeLevel()
        applyClearVoice()
    }

    /** Android 9 et plus : le traitement est fait par le téléphone lui-même. */
    val clearVoicePossible: Boolean get() = android.os.Build.VERSION.SDK_INT >= 28
    private var clearVoice: android.media.audiofx.DynamicsProcessing? = null

    /** Branche ou retire « Voix claire ». Éteinte, aucun traitement n'est branché. */
    fun applyClearVoice() {
        runCatching { clearVoice?.release() }
        clearVoice = null
        if (!clearVoicePossible || !Prefs.clearVoice.value || enhancerSessionId <= 0) return
        clearVoice = runCatching { clearVoiceEffect(enhancerSessionId) }.getOrNull()
    }

    @androidx.annotation.RequiresApi(28)
    private fun clearVoiceEffect(sessionId: Int): android.media.audiofx.DynamicsProcessing {
        val config = android.media.audiofx.DynamicsProcessing.Config.Builder(
            android.media.audiofx.DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION, 2, true, 4, true, 1, false, 0, true,
        )
        // Grondements baissés, consonnes montées (mêmes réglages que sur iPhone et Windows).
        val tone = android.media.audiofx.DynamicsProcessing.Eq(true, true, 4)
        listOf(120f to -4f, 1_000f to 0f, 4_500f to 4f, 20_000f to 0f).forEachIndexed { i, (cutoff, gain) ->
            tone.setBand(i, android.media.audiofx.DynamicsProcessing.EqBand(true, cutoff, gain))
        }
        config.setPreEqAllChannelsTo(tone)
        // Compression douce au-dessus de -28 dB, souffle non monté sous -60 dB, puis 8 dB rendus aux voix.
        val squeeze = android.media.audiofx.DynamicsProcessing.Mbc(true, true, 1)
        squeeze.setBand(0, android.media.audiofx.DynamicsProcessing.MbcBand(true, 20_000f, 10f, 250f, 2f, -28f, 6f, -60f, 1.5f, 0f, 8f))
        config.setMbcAllChannelsTo(squeeze)
        config.setLimiterAllChannelsTo(android.media.audiofx.DynamicsProcessing.Limiter(true, true, 0, 1f, 60f, 10f, -1f, 0f))
        return android.media.audiofx.DynamicsProcessing(0, sessionId, config.build()).apply { enabled = true }
    }

    /** Geste vertical à droite : on agit sur le volume du téléphone, comme les autres lecteurs.
     *  Au-delà de 100 %, le volume du téléphone reste au maximum et on amplifie le son. */
    fun applyVolumeLevelFromGesture(level: Float) {
        volumeLevel = level.coerceIn(0f, 2f)
        setDeviceVolume(volumeLevel.coerceAtMost(1f))
        applyVolumeLevel()
    }

    /** Le vrai volume du téléphone (flux multimédia), de 0 à 1. */
    private fun setDeviceVolume(fraction: Float) {
        if (!::appContext.isInitialized) return
        val manager = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        runCatching {
            val max = manager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
            val index = Math.round(fraction.coerceIn(0f, 1f) * max)
            manager.setStreamVolume(AudioManager.STREAM_MUSIC, index, 0)
        }
    }

    /** Niveau de départ du geste : le volume du téléphone, ou le niveau amplifié en cours. */
    fun gestureStartVolume(): Float = if (volumeLevel > 1f) volumeLevel else deviceVolumeFraction()

    /** Volume du téléphone au moment où l'on pose le doigt (0 à 1). */
    fun deviceVolumeFraction(): Float {
        if (!::appContext.isInitialized) return volumeLevel.coerceAtMost(1f)
        val manager = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            ?: return volumeLevel.coerceAtMost(1f)
        val max = manager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (max <= 0) return volumeLevel.coerceAtMost(1f)
        return manager.getStreamVolume(AudioManager.STREAM_MUSIC).toFloat() / max
    }

    fun refreshVolume() = applyVolumeLevel()

    private fun applyVolumeLevel() {
        // Le niveau du geste passe par le volume du téléphone : le lecteur reste à fond,
        // sinon les deux réglages se multiplieraient et le son deviendrait inaudible.
        player?.volume = if (VideoDubber.active) 0f else 1f
        val gainMb = if (volumeLevel > 1f) (2000f * log10(volumeLevel)).toInt() else 0
        runCatching {
            volumeEnhancer?.setTargetGain(gainMb)
            volumeEnhancer?.enabled = true
        }
    }

    fun savePosition() {
        val exo = player ?: return
        val id = exo.currentMediaItem?.mediaId ?: return
        if (!::appContext.isInitialized) return
        // Pendant le rappel, l'endroit de l'arrêt ne bouge pas.
        val position = if (recallStep != null) recallStop else exo.currentPosition
        val duration = exo.duration
        val editor = positions.edit()
        if (duration > 0 && position > duration - 30_000) editor.remove(id) else editor.putLong(id, position)
        editor.apply()
        rememberSeen(id, position)
        if (openedAt < 0 && duration > 60_000) tellDevices(id, if (position > duration - 30_000) 0L else position, duration, now = !exo.isPlaying)
    }

    fun pause() {
        player?.pause()
    }

    fun toggle() {
        val exo = player ?: return
        if (exo.isPlaying) exo.pause() else {
            if (exo.playbackState == Player.STATE_ENDED) exo.seekTo(0)
            exo.play()
        }
    }

    fun seekBy(ms: Long) {
        val exo = player ?: return
        // Pendant le rappel, ±10 s change de passage : l'endroit de l'arrêt n'est pas perdu.
        recallStep?.let { step -> return moveRecall(if (ms > 0) step + 1 else step) }
        val duration = exo.duration.takeIf { it > 0 } ?: Long.MAX_VALUE
        exo.seekTo((exo.currentPosition + ms).coerceIn(0, duration))
    }

    fun seekTo(ms: Long) {
        // On va ailleurs soi-même : le rappel s'arrête là.
        if (recallStep != null) resetRecall()
        player?.seekTo(ms.coerceAtLeast(0))
    }

    fun next() {
        val exo = player ?: return
        if (!exo.hasNextMediaItem()) return
        savePosition()
        exo.seekToNextMediaItem()
        wake(exo)
    }

    /** Bouton « vidéo précédente » du lecteur : toujours la vidéo d'avant. Faux s'il n'y en a pas (retour au début). */
    fun goBack(): Boolean {
        val exo = player ?: return false
        if (!exo.hasPreviousMediaItem()) {
            exo.seekTo(0)
            return false
        }
        savePosition()
        exo.seekToPreviousMediaItem()
        wake(exo)
        return true
    }

    /** Après une vidéo illisible, le lecteur est à l'arrêt : il est relancé, sinon le bouton semblait mort. */
    private fun wake(exo: ExoPlayer) {
        if (exo.playbackState == Player.STATE_IDLE) exo.prepare()
        exo.play()
    }

    fun playEpisode(target: Int) {
        val exo = player ?: return
        if (target !in files.indices || target == index) return
        savePosition()
        exo.seekTo(target, 0L)
        exo.play()
    }

    fun previous() {
        val exo = player ?: return
        if (exo.currentPosition > 5_000 || !exo.hasPreviousMediaItem()) exo.seekTo(0) else exo.seekToPreviousMediaItem()
    }

    @JvmName("changeSpeed")
    fun setSpeed(value: Float) {
        speed = value
        if (!boosted) player?.setPlaybackSpeed(value)
    }

    @JvmName("changeBoost")
    fun setBoost(on: Boolean) {
        if (on == boosted) return
        boosted = on
        player?.setPlaybackSpeed(if (on) maxOf(2f, speed) else speed)
    }

    fun toggleRepeat() {
        repeatOne = !repeatOne
        player?.repeatMode = if (repeatOne) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
    }

    /** « Épisode suivant » annulé : la vidéo s'arrête à la fin au lieu d'enchaîner. */
    fun cancelNext() {
        cancelAutoNext = true
        stopCountdown()
        player?.pauseAtEndOfMediaItems = true
    }

    /** Compte à rebours « Épisode suivant dans 5, 4, 3, 2, 1 », mené par une vraie horloge. */
    var nextCountdown by mutableStateOf<Int?>(null)
        private set

    private val countdownTick = object : Runnable {
        override fun run() {
            val count = nextCountdown ?: return
            val exo = player ?: return stopCountdown()
            val duration = exo.duration
            val atEnd = exo.playbackState == Player.STATE_ENDED ||
                (duration > 0 && exo.currentPosition >= duration - 1_500)
            if (!exo.isPlaying && !atEnd) {
                // En pause : le compte attend.
                handler.postDelayed(this, 1_000)
                return
            }
            if (count > 1) {
                nextCountdown = count - 1
                handler.postDelayed(this, 1_000)
            } else {
                stopCountdown()
                if (exo.hasNextMediaItem() && !stopsAtEnd) {
                    exo.seekToNextMediaItem()
                    exo.play()
                }
            }
        }
    }

    fun startCountdown(seconds: Int) {
        if (nextCountdown != null) return
        nextCountdown = seconds.coerceIn(1, 5)
        // La vidéo attend la fin du compte (au lieu d'enchaîner seule sur « 2 »).
        player?.pauseAtEndOfMediaItems = true
        handler.removeCallbacks(countdownTick)
        handler.postDelayed(countdownTick, 1_000)
    }

    fun stopCountdown() {
        handler.removeCallbacks(countdownTick)
        if (nextCountdown != null) {
            nextCountdown = null
            player?.pauseAtEndOfMediaItems = sleepAtEnd || stopsAtEnd
        }
    }

    /** Minuterie : 0 = désactivée, -1 = fin de la vidéo. */
    fun setSleep(minutes: Int) {
        handler.removeCallbacks(sleepRunnable)
        sleepEnd = null
        sleepAtEnd = minutes == -1
        player?.pauseAtEndOfMediaItems = sleepAtEnd || stopsAtEnd
        if (minutes > 0) {
            sleepEnd = System.currentTimeMillis() + minutes * 60_000L
            handler.postDelayed(sleepRunnable, minutes * 60_000L)
        }
    }

    // Pistes : sous-titres et audio

    data class TrackChoice(val label: String, val group: androidx.media3.common.TrackGroup, val index: Int, val selected: Boolean)

    fun choices(type: Int): List<TrackChoice> {
        val exo = player ?: return emptyList()
        val out = ArrayList<TrackChoice>()
        for (group in exo.currentTracks.groups) {
            if (group.type != type) continue
            for (i in 0 until group.length) {
                if (!group.isTrackSupported(i)) continue
                val format = group.getTrackFormat(i)
                val label = format.label
                    ?: format.language?.let { Locale(it).getDisplayLanguage(Locale.getDefault()).replaceFirstChar { c -> c.titlecase() } }
                    ?: "#${out.size + 1}"
                out += TrackChoice(label, group.mediaTrackGroup, i, group.isTrackSelected(i))
            }
        }
        return out
    }

    fun select(type: Int, choice: TrackChoice?) {
        val exo = player ?: return
        val builder = exo.trackSelectionParameters.buildUpon()
        if (choice == null) {
            builder.setTrackTypeDisabled(type, true)
        } else {
            builder.setTrackTypeDisabled(type, false)
                .setOverrideForType(androidx.media3.common.TrackSelectionOverride(choice.group, choice.index))
        }
        exo.trackSelectionParameters = builder.build()
    }

    fun close() {
        VideoDubber.stop()
        handler.removeCallbacks(countdownTick)
        nextCountdown = null
        savePosition()
        resetRecall()
        CastCenter.stop(back = false)
        WatchParty.leave()
        FlashGuard.stop()
        HandsFree.stop()
        player?.run {
            removeListener(listener)
            release()
        }
        player = null
        runCatching { volumeEnhancer?.release() }
        volumeEnhancer = null
        runCatching { clearVoice?.release() }
        clearVoice = null
        enhancerSessionId = 0
        volumeLevel = 1f
        isPlaying = false
        open = false
        inPip = false
        boosted = false
        handler.removeCallbacks(sleepRunnable)
        sleepEnd = null
        sleepAtEnd = false
    }
}
