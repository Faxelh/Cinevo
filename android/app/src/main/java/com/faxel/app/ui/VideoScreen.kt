package com.faxel.app.ui

import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.pm.ActivityInfo
import android.graphics.Bitmap
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.TextureView
import android.view.View
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.AspectRatio
import androidx.compose.material.icons.rounded.Audiotrack
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.Bookmarks
import androidx.compose.material.icons.rounded.BrightnessMedium
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ClosedCaption
import androidx.compose.material.icons.rounded.ContentCut
import androidx.compose.material.icons.rounded.FastForward
import androidx.compose.material.icons.rounded.FormatListBulleted
import androidx.compose.material.icons.rounded.Forward10
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.LockOpen
import androidx.compose.material.icons.rounded.ManageSearch
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PhotoCamera
import androidx.compose.material.icons.rounded.PictureInPictureAlt
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.RecordVoiceOver
import androidx.compose.material.icons.rounded.Replay10
import androidx.compose.material.icons.rounded.ScreenRotation
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.SkipPrevious
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.Timer
import androidx.compose.material.icons.rounded.Cast
import androidx.compose.material.icons.rounded.VolumeOff
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.PopupProperties
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import com.faxel.app.MainActivity
import com.faxel.app.R
import com.faxel.app.data.IntroFinder
import com.faxel.app.data.Prefs
import com.faxel.app.data.RecapFinder
import com.faxel.app.data.SeriesStore
import com.faxel.app.data.SubtitleFormat
import com.faxel.app.data.SubtitleTranslator
import com.faxel.app.data.Subtitles
import com.faxel.app.data.str
import com.faxel.app.playback.FramePreview
import com.faxel.app.playback.SceneScan
import com.faxel.app.playback.VideoState
import java.io.File
import kotlin.math.abs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private val SPEEDS = listOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f, 2.5f)

/**
 * Lecteur vidéo plein écran : gestes (double-toucher ±10 s, appui long ×2, glisser à gauche
 * pour la luminosité, à droite pour le volume, à l'horizontale pour avancer), sous-titres,
 * pistes audio, vitesse, répétition, minuterie, épisode suivant, verrou, capture, filigrane.
 */
@OptIn(UnstableApi::class)
@Composable
fun VideoScreen(onClose: () -> Unit) {
    val context = LocalContext.current
    val activity = context as? Activity
    val view = LocalView.current
    val pip = VideoState.inPip
    val player = VideoState.player

    var controls by remember { mutableStateOf(true) }
    var locked by remember { mutableStateOf(false) }
    var touchTick by remember { mutableIntStateOf(0) }
    var position by remember { mutableLongStateOf(0L) }
    var duration by remember { mutableLongStateOf(0L) }
    var buffering by remember { mutableStateOf(false) }
    var dragging by remember { mutableStateOf<Float?>(null) }
    var gestureSeek by remember { mutableStateOf<Long?>(null) }
    var gestureStart by remember { mutableLongStateOf(0L) }
    var hudLeft by remember { mutableStateOf<Float?>(null) }
    var hudRight by remember { mutableStateOf<Float?>(null) }
    var flash by remember { mutableStateOf<Pair<Boolean, Int>?>(null) }
    var flashTick by remember { mutableIntStateOf(0) }
    var menu by remember { mutableStateOf<String?>(null) }
    var rotationLocked by remember { mutableStateOf(false) }
    var notice by remember { mutableStateOf<String?>(null) }
    var watermarkFile by remember { mutableStateOf<File?>(null) }
    var surface by remember { mutableStateOf<View?>(null) }
    var videoVolume by remember(player) { mutableFloatStateOf(VideoState.gestureStartVolume()) }
    val episodeListState = rememberLazyListState()
    // Agrandissement de l'image (1 = normal) et déplacement quand elle est agrandie.
    var zoom by remember { mutableFloatStateOf(1f) }
    var panX by remember { mutableFloatStateOf(0f) }
    var panY by remember { mutableFloatStateOf(0f) }
    // Mode nuit : assombrit l'image au-delà du minimum de l'appareil.
    var nightLevel by remember { mutableFloatStateOf(Prefs.videoNight()) }
    // Aperçu de l'image pendant le défilement, et chapitres trouvés sur la vidéo.
    var preview by remember(player) { mutableStateOf<ImageBitmap?>(null) }
    var chaptersOpen by remember { mutableStateOf(false) }
    var searchOpen by remember { mutableStateOf(false) }
    var quizOpen by remember { mutableStateOf(false) }
    var cueDialog by remember { mutableStateOf<String?>(null) }
    // Lisibilité automatique : luminosité du bas de l'image, mesurée toutes les 1,5 s pendant un sous-titre.
    var playerRef by remember { mutableStateOf<PlayerView?>(null) }
    var brightBehind by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(1500)
            if (!Prefs.subtitleAutoContrast.value || !VideoState.cueVisible || !VideoState.isPlaying) continue
            val texture = playerRef?.videoSurfaceView as? android.view.TextureView ?: continue
            val bitmap = runCatching { texture.getBitmap(48, 27) }.getOrNull() ?: continue
            var total = 0L
            var count = 0
            for (y in 20 until 27) for (x in 0 until 48) {
                val c = bitmap.getPixel(x, y)
                total += (android.graphics.Color.red(c) * 299 + android.graphics.Color.green(c) * 587 + android.graphics.Color.blue(c) * 114) / 1000
                count++
            }
            bitmap.recycle()
            val mean = total / maxOf(count, 1)
            val bright = if (brightBehind) mean > 125 else mean > 160
            if (bright != brightBehind) brightBehind = bright
        }
    }
    var burnOpen by remember { mutableStateOf(false) }
    var partyOpen by remember { mutableStateOf(false) }
    if (partyOpen) PartyDialog { partyOpen = false }
    var castOpen by remember { mutableStateOf(false) }
    if (castOpen) CastDialog { castOpen = false }
    // Répliques du fichier de sous-titres de la vidéo : sert à nommer les chapitres
    // et à chercher une phrase dans le film.
    // Lu en arrière-plan : un gros fichier .srt ne fige plus l'ouverture de la vidéo.
    val cues by androidx.compose.runtime.produceState(emptyList<SubtitleFormat.Cue>(), VideoState.current?.absolutePath) {
        val file = VideoState.current
        value = if (file == null) emptyList() else kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            Subtitles.find(file).firstOrNull()?.file?.let { sub ->
                runCatching { SubtitleFormat.parse(SubtitleFormat.readText(sub)) }.getOrDefault(emptyList())
            } ?: emptyList()
        }
    }
    val scanScope = rememberCoroutineScope()
    // Série de la vidéo en cours, pour « Passer l'intro ».
    val seriesName = remember(VideoState.current?.absolutePath) {
        VideoState.current?.let { SeriesStore.parse(it.nameWithoutExtension)?.name?.takeIf { n -> n.isNotBlank() } }
    }
    // Clé du générique : la série, ou pour un film (ou une vidéo seule) la vidéo elle-même.
    val introKey = seriesName ?: VideoState.current?.let { "film " + it.nameWithoutExtension }
    var introStart by remember(introKey) { mutableLongStateOf(-1L) }
    // « Passer l'intro » automatique : sans générique mémorisé, on compare le son de cet épisode
    // avec un épisode voisin de la même série pour trouver le générique commun.
    val introFoundText = str(R.string.intro_auto_found)
    val recapSavedText = str(R.string.recap_saved)
    // Analyse automatique : on compare le début de CET épisode à ses voisins pour trouver son
    // intro (un récapitulatif de longueur variable peut la repousser), puis on regarde comment
    // s'ouvre le premier épisode : intro tout de suite → ce qui précède l'intro ailleurs est un
    // récapitulatif ; une scène avant l'intro dès le premier épisode → scène d'ouverture.
    LaunchedEffect(seriesName, VideoState.current?.absolutePath) {
        val name = seriesName ?: return@LaunchedEffect
        val current = VideoState.current ?: return@LaunchedEffect
        val videos = com.faxel.app.engine.Engine.entries.filter { it.exists && it.isVideo }
        val episodes = SeriesStore.groups(videos).firstOrNull { g -> g.episodes.any { it.entry.path == current.absolutePath } }
            ?.episodes?.map { File(it.entry.path) } ?: return@LaunchedEffect
        if (episodes.size < 2) return@LaunchedEffect
        val position = episodes.indexOfFirst { it.absolutePath == current.absolutePath }.coerceAtLeast(0)
        val neighbours = episodes.drop(position + 1).take(2) + episodes.take(position).takeLast(2).reversed()
        val needEpisode = SeriesStore.episodeIntros[current.absolutePath] == null && AutoIntro.tried.add(current.absolutePath)
        val needOpening = SeriesStore.opening(name) == null && AutoIntro.tried.add("opening $name")
        val needRecap = position > 0 && SeriesStore.recapEnds[current.absolutePath] == null
        if (!needEpisode && !needOpening && !needRecap) return@LaunchedEffect
        val first = episodes[0]
        val firstKnown = SeriesStore.episodeIntros[first.absolutePath]
        var foundHere: LongArray? = null
        if (needEpisode) {
            foundHere = withContext(Dispatchers.IO) {
                neighbours.firstNotNullOfOrNull { runCatching { IntroFinder.common(current, it) }.getOrNull() }
            }
            val found = foundHere
            if (found != null && found.size >= 2) {
                SeriesStore.setEpisodeIntro(current.absolutePath, found[0], found[1])
                if (SeriesStore.intro(name) == null && found[0] < 25_000L) SeriesStore.setIntro(name, found[0], found[1])
                notice = introFoundText
            }
        }
        // Avant l'intro : récapitulatif (extraits de l'épisode précédent) ou scène d'ouverture ?
        val intro = SeriesStore.episodeIntros[current.absolutePath]
        if (intro != null && intro.first >= 15_000L && position > 0 && SeriesStore.recapEnds[current.absolutePath] == null &&
            AutoIntro.tried.add("recap " + current.absolutePath)) {
            val previous = episodes[position - 1]
            val recap = withContext(Dispatchers.IO) { runCatching { RecapFinder.isRecap(current, intro.first, previous) }.getOrNull() }
            if (recap != null) SeriesStore.setRecapEnd(current.absolutePath, if (recap) intro.first else 0L)
        }
        if (needOpening) {
            val firstIntro: Pair<Long, Long>? = firstKnown
                ?: foundHere?.takeIf { first.absolutePath == current.absolutePath && it.size >= 2 }?.let { it[0] to it[1] }
                ?: withContext(Dispatchers.IO) { runCatching { IntroFinder.common(first, episodes[1]) }.getOrNull() }
                    ?.takeIf { it.size >= 2 }?.let { it[0] to it[1] }
            if (firstIntro != null) {
                SeriesStore.setEpisodeIntro(first.absolutePath, firstIntro.first, firstIntro.second)
                SeriesStore.setOpening(name, if (firstIntro.first >= 25_000L) "cold" else "recap")
            }
        }
    }

    // Chapitres déjà calculés pour cette vidéo.
    LaunchedEffect(VideoState.current?.absolutePath) {
        val path = VideoState.current?.absolutePath
        SceneScan.useCache(context.cacheDir)
        if (path != null) SceneScan.load(path)
        FramePreview.close()
        preview = null
    }

    // Aperçu de l'image visée pendant le défilement (une image toutes les 2 secondes).
    LaunchedEffect(dragging, VideoState.current?.absolutePath) {
        val fraction = dragging
        val path = VideoState.current?.absolutePath
        if (fraction == null || path == null || duration <= 0L) {
            preview = null
            return@LaunchedEffect
        }
        val bitmap = FramePreview.frame(path, (fraction * duration).toLong())
        preview = bitmap?.asImageBitmap()
    }

    if (burnOpen) {
        // Pas d'écriture d'état pendant l'affichage : sans vidéo, rien n'est montré.
        VideoState.current?.let { file -> SubtitleBurnDialog(file, cues) { burnOpen = false } }
    }
    if (quizOpen) {
        VideoQuizDialog(cues, onReplay = { ms ->
            quizOpen = false
            VideoState.seekTo((ms - 1000).coerceAtLeast(0))
            VideoState.player?.play()
        }) { quizOpen = false }
    }
    if (searchOpen) {
        var query by remember { mutableStateOf("") }
        AlertDialog(
            onDismissRequest = { searchOpen = false },
            confirmButton = { TextButton({ searchOpen = false }) { Text(stringResource(R.string.close)) } },
            title = { Text(stringResource(R.string.v_find_line)) },
            text = {
                Column(Modifier.heightIn(max = 380.dp)) {
                    OutlinedTextField(
                        value = query,
                        onValueChange = { query = it },
                        singleLine = true,
                        label = {  },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Spacer(Modifier.height(8.dp))
                    if (cues.isEmpty()) {
                        Text(stringResource(R.string.v_find_no_subtitles), color = Muted, fontSize = 13.sp)
                    } else {
                        val needle = query.trim().lowercase()
                        val found = if (needle.length < 2) emptyList() else {
                            cues.filter { it.text.lowercase().contains(needle) }.take(60)
                        }
                        Column(Modifier.verticalScroll(rememberScrollState())) {
                            found.forEach { cue ->
                                Column(
                                    Modifier.fillMaxWidth()
                                        .clickable { VideoState.seekTo(cue.start); searchOpen = false }
                                        .padding(vertical = 8.dp),
                                ) {
                                    Text(formatMs(cue.start), color = accent, fontSize = 12.sp)
                                    Text(
                                        cue.text.replace("\n", " "),
                                        color = Color.White,
                                        fontSize = 14.sp,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        }
                    }
                }
            },
        )
    }

    if (chaptersOpen) {
        val path = VideoState.current?.absolutePath
        AlertDialog(
            onDismissRequest = { chaptersOpen = false },
            confirmButton = {
                TextButton({ chaptersOpen = false }) { Text(stringResource(R.string.close)) }
            },
            dismissButton = {
                if (path != null && !SceneScan.running) {
                    TextButton({ scanScope.launch { SceneScan.scan(path, duration) } }) {
                        Text(stringResource(R.string.v_chapters_scan))
                    }
                } else if (SceneScan.running) {
                    TextButton({ SceneScan.stop() }) { Text(stringResource(R.string.stop)) }
                }
            },
            title = { Text(stringResource(R.string.v_chapters)) },
            text = {
                Column(Modifier.heightIn(max = 360.dp).verticalScroll(rememberScrollState())) {
                    if (SceneScan.running) {
                        Text(stringResource(R.string.v_chapters_running, (SceneScan.progress * 100).toInt()), color = Muted)
                    } else if (SceneScan.chapters.size <= 1) {
                        Text(stringResource(R.string.v_chapters_none), color = Muted)
                    }
                    SceneScan.chapters.forEachIndexed { number, at ->
                        Column(
                            Modifier.fillMaxWidth()
                                .clickable { VideoState.seekTo(at); chaptersOpen = false }
                                .padding(vertical = 10.dp),
                        ) {
                            Text(
                                stringResource(R.string.v_chapter_line, number + 1, formatMs(at)),
                                color = Color.White,
                            )
                            // Première réplique de la scène : un titre qui dit de quoi il s'agit.
                            cues.firstOrNull { it.start >= at - 500 && it.start < at + 45_000 }?.let { cue ->
                                Text(
                                    cue.text.replace("\n", " ").trim('-', '–', ' '),
                                    color = Muted,
                                    fontSize = 13.sp,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            },
        )
    }

    BackHandler(enabled = !pip) {
        when {
            menu != null -> menu = null
            locked -> controls = true
            else -> onClose()
        }
    }

    // Plein écran : barres du système cachées ; tout est rendu à la fermeture.
    DisposableEffect(Unit) {
        val window = activity?.window
        val insets = window?.let { WindowCompat.getInsetsController(it, view) }
        insets?.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        insets?.hide(WindowInsetsCompat.Type.systemBars())
        onDispose {
            insets?.show(WindowInsetsCompat.Type.systemBars())
            view.keepScreenOn = false
            VideoState.setBoost(false)
            activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            window?.let { w -> w.attributes = w.attributes.apply { screenBrightness = -1f } }
        }
    }


    // L'écran reste allumé seulement pendant la lecture : en pause, ou après la minuterie
    // de sommeil, le téléphone peut de nouveau se mettre en veille.
    LaunchedEffect(VideoState.isPlaying, com.faxel.app.playback.CastCenter.active) {
        view.keepScreenOn = VideoState.isPlaying || com.faxel.app.playback.CastCenter.active
    }

    // Position (barre de progression, épisode suivant).
    LaunchedEffect(player) {
        while (true) {
            val exo = VideoState.player ?: break
            position = exo.currentPosition.coerceAtLeast(0)
            duration = exo.duration.takeIf { it > 0 } ?: 0L
            buffering = exo.playbackState == Player.STATE_BUFFERING
            // Barre visible : 4 fois par seconde. Commandes cachées : une fois par seconde suffit
            // (bouton « Passer l'intro », épisode suivant) et l'écran se recalcule 4 fois moins.
            delay(if (controls) 250 else 1000)
        }
    }

    // Les commandes se cachent seules pendant la lecture.
    LaunchedEffect(controls, VideoState.isPlaying, touchTick, menu, dragging) {
        if (controls && VideoState.isPlaying && menu == null && dragging == null) {
            delay(4000)
            controls = false
        }
    }

    LaunchedEffect(flashTick) {
        if (flash != null) {
            delay(800)
            flash = null
        }
    }

    val sleepStopped = stringResource(R.string.v_sleep_stopped)
    val recallDone = stringResource(R.string.recall_done)
    val partyOn = stringResource(R.string.party_on)
    val partyEnd = stringResource(R.string.party_end)
    val resumedElsewhere = stringResource(R.string.dev_resumed)
    LaunchedEffect(VideoState.notice) {
        if (VideoState.notice == "sleep") {
            notice = sleepStopped
            VideoState.notice = null
        } else if (VideoState.notice == "recall") {
            notice = recallDone
            VideoState.notice = null
        } else if (VideoState.notice == "party:on" || VideoState.notice == "party:end") {
            notice = if (VideoState.notice == "party:on") partyOn else partyEnd
            VideoState.notice = null
        } else if (VideoState.notice?.startsWith("voice:") == true) {
            notice = "🎙 " + VideoState.notice.orEmpty().removePrefix("voice:")
            VideoState.notice = null
        } else if (VideoState.notice?.startsWith("link:") == true) {
            notice = String.format(resumedElsewhere, VideoState.notice.orEmpty().removePrefix("link:"))
            VideoState.notice = null
        }
    }
    LaunchedEffect(notice) {
        if (notice != null) {
            delay(1800)
            notice = null
        }
    }
    LaunchedEffect(menu, VideoState.index) {
        if (menu == "episodes" && VideoState.index in VideoState.files.indices) {
            episodeListState.animateScrollToItem(VideoState.index)
        }
    }

    fun show() {
        controls = true
        touchTick++
    }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        AndroidView(
            factory = { ctx ->
                android.view.LayoutInflater.from(ctx)
                    .inflate(com.faxel.app.R.layout.player_view_texture, null, false)
                    .let { it as PlayerView }.apply {
                    useController = false
                    setKeepContentOnPlayerReset(true)
                }
            },
            update = { playerView ->
                if (playerView.player !== VideoState.player) playerView.player = VideoState.player
                playerView.subtitleView?.setFixedTextSize(
                    android.util.TypedValue.COMPLEX_UNIT_SP,
                    // Lisible comme au cinéma : jamais en dessous de 16.
                    Prefs.subtitleTextSize.value.coerceIn(10f, 36f),
                )
                // Style choisi (Netflix, Cinéma, fond noir…), police, contour et position.
                if (playerRef !== playerView) playerRef = playerView
                playerView.subtitleView?.let { SubtitleStyle.applyTo(it, brightBehind, controls && !locked) }
                playerView.resizeMode = when (VideoState.resize) {
                    1 -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                    2 -> AspectRatioFrameLayout.RESIZE_MODE_FILL
                    else -> AspectRatioFrameLayout.RESIZE_MODE_FIT
                }
            },
            modifier = Modifier.fillMaxSize().graphicsLayer {
                scaleX = zoom
                scaleY = zoom
                translationX = panX
                translationY = panY
            },
        )

        // « Mot à mot » : le mot en cours s'illumine. Rien ne tourne quand c'est coupé ou en pause.
        if (Prefs.subtitleWordFollow.value) {
            val spoken = accent.toArgb()
            LaunchedEffect(VideoState.isPlaying, playerRef, spoken) {
                var last: IntRange? = null
                while (VideoState.isPlaying) {
                    if (VideoState.cueVisible) {
                        val word = VideoState.spokenWord()
                        if (word != last) {
                            last = word
                            playerRef?.subtitleView?.setCues(VideoState.cuesWith(word, spoken))
                        }
                    } else last = null
                    kotlinx.coroutines.delay(100)
                }
            }
        }

        // Deuxième langue : en haut de l'image, en jaune, pour ne jamais chevaucher la première.
        if (VideoState.secondSubtitle != null) {
            var second by remember { mutableStateOf<String?>(null) }
            LaunchedEffect(VideoState.secondSubtitle) {
                while (true) {
                    second = VideoState.secondText()
                    kotlinx.coroutines.delay(if (VideoState.isPlaying) 200 else 800)
                }
            }
            second?.let { line ->
                Text(
                    line,
                    color = if (Prefs.subtitleColor.value == "yellow" || Prefs.subtitleColor.value == "orange") Color.White else Color(0xFFFFDB73),
                    fontSize = (Prefs.subtitleTextSize.value * 0.86f).sp,
                    fontStyle = androidx.compose.ui.text.font.FontStyle.Italic,
                    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                    modifier = Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 56.dp, start = 24.dp, end = 24.dp)
                        .background(Color.Black.copy(alpha = 0.45f), RoundedCornerShape(8.dp)).padding(horizontal = 10.dp, vertical = 4.dp),
                )
            }
        }

        // Mode nuit : voile noir par-dessus l'image, sans gêner les gestes.
        FlashShade(position)
        // Toujours visible quand le micro écoute, même commandes cachées ; le toucher coupe le micro.
        if (com.faxel.app.playback.HandsFree.listening) {
            Text(
                "🎙 « " + com.faxel.app.data.VoiceOrders.wake[com.faxel.app.playback.HandsFree.language] + "… »", color = Color.White, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
                modifier = Modifier.align(Alignment.TopStart).statusBarsPadding().padding(start = 20.dp, top = 64.dp).clip(RoundedCornerShape(50))
                    .background(Color(0xBFEF4444)).clickable { com.faxel.app.playback.HandsFree.stop() }.padding(horizontal = 10.dp, vertical = 6.dp),
            )
        }
        if (nightLevel > 0.01f) {
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = minOf(0.85f, nightLevel))))
        }

        if (!pip) {
            BoxWithConstraints(Modifier.fillMaxSize()) {
                val widthPx = constraints.maxWidth.toFloat()
                val heightPx = constraints.maxHeight.toFloat()
                val maxPan = { z: Float -> Pair(widthPx * (z - 1f) / 2f, heightPx * (z - 1f) / 2f) }
                Box(
                    Modifier
                        .fillMaxSize()
                        .pointerInput(locked) {
                            // Pincer pour agrandir l'image. À un seul doigt, on ne consomme rien :
                            // la luminosité, le volume et l'avance continuent de fonctionner.
                            if (locked) return@pointerInput
                            awaitEachGesture {
                                awaitFirstDown(requireUnconsumed = false)
                                while (true) {
                                    val event = awaitPointerEvent()
                                    val pressed = event.changes.count { it.pressed }
                                    if (pressed == 0) break
                                    if (pressed >= 2) {
                                        zoom = (zoom * event.calculateZoom()).coerceIn(1f, 4f)
                                        val move = event.calculatePan()
                                        val (limitX, limitY) = maxPan(zoom)
                                        panX = (panX + move.x).coerceIn(-limitX, limitX)
                                        panY = (panY + move.y).coerceIn(-limitY, limitY)
                                        if (zoom <= 1.01f) {
                                            zoom = 1f
                                            panX = 0f
                                            panY = 0f
                                        }
                                        event.changes.forEach { it.consume() }
                                    }
                                }
                            }
                        }
                        .pointerInput(locked) {
                            // Un toucher agit tout de suite (plus d'attente pour savoir si un 2e suit) ;
                            // deux touchers rapprochés du même côté : ±10 s, et chaque toucher suivant ajoute 10 s.
                            var lastTap = 0L
                            var lastForward = false
                            var visibleBefore = false
                            var seekingUntil = 0L
                            detectTapGestures(
                                onTap = { offset ->
                                    val now = System.currentTimeMillis()
                                    val forward = offset.x > widthPx / 2
                                    if (!locked && forward == lastForward && (now - lastTap < 300 || now < seekingUntil)) {
                                        val firstSeek = now >= seekingUntil
                                        VideoState.seekBy(if (forward) 10_000 else -10_000)
                                        val amount = (flash?.takeIf { it.first == forward }?.second ?: 0) + 10
                                        flash = forward to amount
                                        flashTick++
                                        // Les commandes reviennent comme avant le premier toucher.
                                        if (firstSeek) { if (visibleBefore) show() else controls = false }
                                        seekingUntil = now + 650
                                        lastTap = now
                                        return@detectTapGestures
                                    }
                                    visibleBefore = controls
                                    lastTap = now
                                    lastForward = forward
                                    if (controls && !locked) controls = false else show()
                                },
                                onLongPress = {
                                    if (!locked && VideoState.isPlaying) VideoState.setBoost(true)
                                },
                                onPress = {
                                    tryAwaitRelease()
                                    VideoState.setBoost(false)
                                },
                            )
                        }
                        .pointerInput(locked) {
                            if (locked) return@pointerInput
                            var kind = 0
                            var startX = 0f
                            var total = Offset.Zero
                            var startLevel = 0f
                            detectDragGestures(
                                onDragStart = { offset ->
                                    kind = 0
                                    startX = offset.x
                                    total = Offset.Zero
                                },
                                onDragEnd = {
                                    gestureSeek?.let { VideoState.seekTo(it) }
                                    gestureSeek = null
                                    hudLeft = null
                                    hudRight = null
                                    kind = 0
                                },
                                onDragCancel = {
                                    gestureSeek = null
                                    hudLeft = null
                                    hudRight = null
                                    kind = 0
                                },
                            ) { change, amount ->
                                change.consume()
                                total += amount
                                if (kind == 0) {
                                    if (abs(total.x) < 18 && abs(total.y) < 18) return@detectDragGestures
                                    if (zoom > 1.01f) {
                                        // Image agrandie : le glissement la déplace.
                                        kind = 4
                                    } else if (abs(total.y) > abs(total.x)) {
                                        kind = if (startX < widthPx / 2) 1 else 2
                                        startLevel = if (kind == 1) currentBrightness(activity) else VideoState.gestureStartVolume()
                                    } else {
                                        kind = 3
                                        gestureStart = VideoState.player?.currentPosition ?: 0L
                                        show()
                                    }
                                }
                                when (kind) {
                                    4 -> {
                                        val (limitX, limitY) = maxPan(zoom)
                                        panX = (panX + amount.x).coerceIn(-limitX, limitX)
                                        panY = (panY + amount.y).coerceIn(-limitY, limitY)
                                    }
                                    1, 2 -> {
                                        val maxLevel = if (kind == 1) 1f else 2f
                                        val level = (startLevel - total.y / (heightPx * 0.6f) * maxLevel).coerceIn(0f, maxLevel)
                                        if (kind == 1) {
                                            activity?.window?.let { window ->
                                                window.attributes = window.attributes.apply { screenBrightness = level.coerceAtLeast(0.01f) }
                                            }
                                            hudLeft = level
                                        } else {
                                            videoVolume = level
                                            VideoState.applyVolumeLevelFromGesture(level)
                                            hudRight = level
                                        }
                                    }
                                    3 -> {
                                        val span = minOf(maxOf(duration, 1L), 180_000L)
                                        val target = gestureStart + (total.x / widthPx * span).toLong()
                                        gestureSeek = target.coerceIn(0L, maxOf(duration, 0L))
                                    }
                                }
                            }
                        },
                )
            }
        }

        if (buffering && dragging == null) {
            CircularProgressIndicator(Modifier.align(Alignment.Center).size(48.dp), color = Color.White)
        }

        // Bulles ±10 s
        flash?.let { (forward, amount) ->
            Box(
                Modifier.align(if (forward) Alignment.CenterEnd else Alignment.CenterStart)
                    .padding(horizontal = 48.dp).size(110.dp).clip(CircleShape).background(Color.White.copy(alpha = 0.18f)),
                contentAlignment = Alignment.Center,
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Icon(if (forward) Icons.Rounded.Forward10 else Icons.Rounded.Replay10, null, tint = Color.White, modifier = Modifier.size(34.dp))
                    Text((if (forward) "+" else "−") + "$amount s", color = Color.White, fontWeight = FontWeight.Bold)
                }
            }
        }

        // Luminosité (gauche) et volume (droite)
        hudLeft?.let { VerticalHud(it, Icons.Rounded.BrightnessMedium, Modifier.align(Alignment.CenterStart).padding(start = 36.dp)) }
        hudRight?.let {
            VerticalHud(it, if (it == 0f) Icons.Rounded.VolumeOff else Icons.Rounded.VolumeUp,
                Modifier.align(Alignment.CenterEnd).padding(end = 36.dp), maxValue = 2f)
        }

        // Avance / recul en glissant
        gestureSeek?.let { target ->
            val delta = target - gestureStart
            Column(
                Modifier.align(Alignment.Center).clip(RoundedCornerShape(18.dp)).background(Color.Black.copy(alpha = 0.65f))
                    .padding(horizontal = 22.dp, vertical = 14.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(formatMs(target), color = Color.White, fontSize = 30.sp, fontWeight = FontWeight.Bold)
                Text((if (delta >= 0) "+" else "−") + formatMs(abs(delta)), color = Color.White.copy(alpha = 0.75f), fontSize = 15.sp)
            }
        }

        if (VideoState.boosted) {
            Row(
                Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 24.dp)
                    .clip(RoundedCornerShape(50)).background(Color.Black.copy(alpha = 0.65f)).padding(horizontal = 14.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Rounded.FastForward, null, tint = Color.White, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text(stringResource(R.string.v_speed2), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp)
            }
        }

        // Épisode suivant : 5, 4, 3, 2, 1 en vraies secondes (VideoState mène le compte).
        val remaining = ((duration - position) / VideoState.speed.coerceAtLeast(0.25f)).toLong()
        val canNext = VideoState.hasNext && !VideoState.repeatOne && !VideoState.stopsAtEnd &&
            !VideoState.sleepAtEnd && duration > 30_000
        LaunchedEffect(canNext, remaining / 500, VideoState.isPlaying) {
            when {
                !canNext -> VideoState.stopCountdown()
                VideoState.nextCountdown == null && VideoState.isPlaying && remaining in 1..5_000 ->
                    VideoState.startCountdown(((remaining + 999) / 1000).toInt())
                VideoState.nextCountdown != null && remaining > 5_500 -> VideoState.stopCountdown()
            }
        }
        val countdown = VideoState.nextCountdown
        // « Passer l'intro » : toujours visible pendant le générique, même quand les commandes
        // sont cachées (comme Netflix). Générique mémorisé (série ou film) : saut à sa fin.
        // Épisode sans générique connu : le bouton est proposé au début et avance de 85 s.
        if (!pip && !locked) {
            val file = VideoState.current
            val (recap, intro) = when {
                file == null -> null to null
                seriesName != null -> SeriesStore.openingOf(file, seriesName)
                else -> null to introKey?.let { SeriesStore.intro(it) }
            }
            val skip: Pair<Int, Long>? = when {
                recap != null && position in maxOf(1_000L, recap.first)..(recap.second - 1_000L) -> R.string.skip_recap to recap.second
                intro != null -> if (position in intro.first..(intro.second - 1_000L)) R.string.skip_intro to intro.second else null
                seriesName != null && file != null && duration > 10 * 60_000L &&
                    position in 5_000L..150_000L -> R.string.skip_intro to (position + 85_000L).coerceAtMost(duration - 5_000L)
                else -> null
            }
            // « Où en étais-je ? » passe avant : le rappel ne contient ni intro ni récapitulatif à sauter.
            val recall = VideoState.recallStep
            val label = when {
                recall != null -> stringResource(R.string.recall_skip, recall + 1, VideoState.recallClips.size)
                VideoState.recallOffered -> stringResource(R.string.recall_offer, com.faxel.app.data.Recall.CLIP.toInt() * VideoState.recallClips.size)
                else -> skip?.let { stringResource(it.first) }
            }
            if (label != null) {
                Text(
                    label,
                    color = Color.White,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier.align(Alignment.BottomEnd)
                        .navigationBarsPadding()
                        .padding(end = 20.dp, bottom = if (controls) 120.dp else 40.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(Color.Black.copy(alpha = 0.72f))
                        .border(1.dp, Color.White.copy(alpha = 0.6f), RoundedCornerShape(10.dp))
                        .clickable {
                            when {
                                VideoState.recallStep != null -> VideoState.endRecall()
                                VideoState.recallOffered -> VideoState.startRecall()
                                skip != null -> VideoState.seekTo(skip.second)
                            }
                        }
                        .padding(horizontal = 18.dp, vertical = 11.dp),
                )
            }
        }

        // Réplique affichée : la revoir, la copier ou la traduire (bouton avec les commandes).
        val cue = VideoState.cueText
        if (!pip && !locked && controls && cue != null) {
            Text(
                "💬 " + stringResource(R.string.cue_title),
                color = Color.White,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier.align(Alignment.BottomStart)
                    .navigationBarsPadding()
                    .padding(start = 20.dp, bottom = 120.dp)
                    .clip(RoundedCornerShape(50))
                    .background(Color.Black.copy(alpha = 0.6f))
                    .clickable { cueDialog = cue }
                    .padding(horizontal = 14.dp, vertical = 8.dp),
            )
        }
        cueDialog?.let { line ->
            val wasPlaying = remember(line) { VideoState.isPlaying }
            LaunchedEffect(line) { if (VideoState.isPlaying) VideoState.pause() }
            fun close() { cueDialog = null; if (wasPlaying) VideoState.player?.play() }
            AlertDialog(
                onDismissRequest = { close() },
                title = { Text(stringResource(R.string.cue_title)) },
                text = { Text(line) },
                confirmButton = {
                    Column {
                        TextButton(onClick = {
                            cueDialog = null
                            VideoState.seekTo((VideoState.cueStartMs - 300).coerceAtLeast(0))
                            VideoState.player?.play()
                        }) { Text(stringResource(R.string.cue_replay)) }
                        TextButton(onClick = {
                            val clip = context.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
                            clip.setPrimaryClip(android.content.ClipData.newPlainText("réplique", line))
                            close()
                        }) { Text(stringResource(R.string.cue_copy)) }
                        TextButton(onClick = {
                            close()
                            // Traduction : appli de traduction du téléphone, sinon Google Traduction dans le navigateur.
                            val translate = android.content.Intent(android.content.Intent.ACTION_PROCESS_TEXT)
                                .setType("text/plain").putExtra(android.content.Intent.EXTRA_PROCESS_TEXT, line)
                                .putExtra(android.content.Intent.EXTRA_PROCESS_TEXT_READONLY, true)
                            val chooser = android.content.Intent.createChooser(translate, null)
                            if (runCatching { context.startActivity(chooser) }.isFailure) {
                                val url = "https://translate.google.com/?sl=auto&tl=" + java.util.Locale.getDefault().language +
                                    "&op=translate&text=" + android.net.Uri.encode(line)
                                runCatching { context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(url))) }
                            }
                        }) { Text(stringResource(R.string.cue_translate)) }
                    }
                },
                dismissButton = { TextButton(onClick = { close() }) { Text(stringResource(R.string.cancel)) } },
            )
        }

        if (!pip && !locked && canNext && countdown != null) {
            NextCard(
                seconds = countdown,
                title = VideoState.files.getOrNull(VideoState.index + 1)?.nameWithoutExtension ?: "",
                modifier = Modifier.align(Alignment.BottomEnd).navigationBarsPadding().padding(end = 24.dp, bottom = 110.dp),
            )
        }

        notice?.let {
            Text(
                it, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 14.sp,
                maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center,
                modifier = Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 70.dp, start = 24.dp, end = 24.dp)
                    .clip(RoundedCornerShape(17.dp)).background(Color.Black.copy(alpha = 0.7f)).padding(horizontal = 14.dp, vertical = 8.dp),
            )
        }

        // Écran verrouillé : seul le cadenas apparaît.
        if (locked && controls && !pip) {
            IconButton(
                onClick = { locked = false; show() },
                modifier = Modifier.align(Alignment.CenterStart).padding(start = 24.dp).size(56.dp)
                    .clip(CircleShape).background(Color.Black.copy(alpha = 0.6f)),
            ) { Icon(Icons.Rounded.Lock, null, tint = Color.White) }
        }

        AnimatedVisibility(visible = controls && !locked && !pip, enter = fadeIn(), exit = fadeOut()) {
            val lockedText = stringResource(R.string.v_locked)
            val shotText = stringResource(R.string.v_shot_saved)
            val introSavedText = stringResource(R.string.intro_saved)
            Box(Modifier.fillMaxSize()) {
                // Haut : retour, titre, sous-titres, pistes audio, plus
                Row(
                    Modifier.fillMaxWidth().align(Alignment.TopCenter)
                        .background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.75f), Color.Transparent)))
                        .statusBarsPadding().padding(horizontal = 4.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(onClick = onClose) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, null, tint = Color.White) }
                    Column(Modifier.weight(1f)) {
                        Text(VideoState.title, color = Color.White, fontSize = 16.sp, fontWeight = FontWeight.SemiBold,
                            maxLines = 1, overflow = TextOverflow.Ellipsis)
                        val episode = seriesName?.let { SeriesStore.parse(VideoState.title) }
                        if (episode != null) {
                            Text("$seriesName · S${episode.season} : E${episode.number}",
                                color = Color.White.copy(alpha = 0.75f), fontSize = 12.sp,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                        } else if (VideoState.files.size > 1) {
                            Text(stringResource(R.string.index_of, VideoState.index + 1, VideoState.files.size),
                                color = Color.White.copy(alpha = 0.65f), fontSize = 12.sp)
                        }
                    }
                    // Place libre (paysage, grand écran) : les réglages les plus utilisés en boutons
                    // directs, au lieu de tout ranger dans le menu ⋮ (qui garde la liste complète).
                    val screenWidth = LocalConfiguration.current.screenWidthDp
                    if (screenWidth >= 380) {
                        QuickButton(Icons.Rounded.Speed, str(R.string.v_speed), VideoState.speed != 1f, accent) { menu = "speed"; show() }
                    }
                    if (screenWidth >= 560 || com.faxel.app.playback.CastCenter.active) {
                        QuickButton(Icons.Rounded.Cast, str(R.string.cast_title), com.faxel.app.playback.CastCenter.active, accent) { castOpen = true }
                    }
                    if (screenWidth >= 560) {
                        QuickButton(Icons.Rounded.Bedtime, str(R.string.v_night), nightLevel > 0f, accent) { menu = "night"; show() }
                        QuickButton(Icons.Rounded.Timer, str(R.string.v_sleep), VideoState.sleepEnd != null || VideoState.sleepAtEnd, accent) { menu = "sleep"; show() }
                        QuickButton(Icons.Rounded.Bookmarks, str(R.string.v_chapters), false, accent) { chaptersOpen = true }
                        QuickButton(Icons.Rounded.ManageSearch, str(R.string.v_find_line), false, accent) { searchOpen = true }
                        QuickButton(Icons.Rounded.PhotoCamera, str(R.string.v_screenshot), false, accent) {
                            capture(context, surface) { ok -> if (ok) notice = shotText }
                        }
                    }
                    if (screenWidth >= 720) {
                        QuickButton(Icons.Rounded.ContentCut, str(R.string.ve_title), false, accent) { VideoState.pause(); menu = "edit" }
                    }
                    IconButton(onClick = { menu = "dub"; show() }) {
                        Icon(Icons.Rounded.RecordVoiceOver, null,
                            tint = if (com.faxel.app.playback.VideoDubber.active) accent else Color.White)
                    }
                    Box {
                        IconButton(onClick = { menu = "subs"; show() }) { Icon(Icons.Rounded.ClosedCaption, null, tint = Color.White) }
                        TrackMenu(
                            menu == "subs", C.TRACK_TYPE_TEXT, allowOff = true,
                            onAi = { menu = "ai" }, onLibrary = { menu = "sublib" },
                        ) { if (menu == "subs") menu = null }
                    }
                    Box {
                        IconButton(onClick = { menu = "audio"; show() }) { Icon(Icons.Rounded.Audiotrack, null, tint = Color.White) }
                        TrackMenu(menu == "audio", C.TRACK_TYPE_AUDIO, allowOff = false) { menu = null }
                    }
                    Box {
                        IconButton(onClick = { menu = "more"; show() }) { Icon(Icons.Rounded.MoreVert, null, tint = Color.White) }
                        MoreMenu(
                            open = menu == "more" || menu == "speed" || menu == "sleep" || menu == "night",
                            page = menu ?: "more",
                            onPage = { menu = it },
                            onClose = { menu = null },
                            onShot = {
                                capture(context, surface) { ok -> if (ok) notice = shotText }
                            },
                            onWatermark = {
                                VideoState.pause()
                                watermarkFile = VideoState.current
                            },
                            onEdit = {
                                VideoState.pause()
                                menu = "edit"
                            },
                            night = nightLevel,
                            onNight = {
                                nightLevel = it
                                Prefs.setVideoNight(it)
                            },
                            onChapters = { chaptersOpen = true },
                            onFindLine = { searchOpen = true },
                            onQuiz = { quizOpen = true },
                            onBurn = { VideoState.pause(); burnOpen = true },
                            onParty = { partyOpen = true },
                            onCast = { castOpen = true },
                            seriesIntro = introKey != null,
                            introStarted = introStart >= 0,
                            onIntroStart = { introStart = VideoState.player?.currentPosition ?: 0L },
                            onIntroEnd = {
                                val name = introKey
                                val end = VideoState.player?.currentPosition ?: 0L
                                if (name != null) {
                                    val begin = if (introStart >= 0) introStart else 0L
                                    SeriesStore.setIntro(name, begin, end)
                                    VideoState.current?.let { SeriesStore.setEpisodeIntro(it.absolutePath, begin, end) }
                                    introStart = -1L
                                    notice = introSavedText
                                }
                            },
                            onRecapEnd = if (seriesName == null) null else ({
                                val file = VideoState.current
                                if (file != null) {
                                    SeriesStore.setRecapEnd(file.absolutePath, VideoState.player?.currentPosition ?: 0L)
                                    seriesName?.let { SeriesStore.setOpening(it, "recap") }
                                    notice = recapSavedText
                                }
                            }),
                            onOpening = if (seriesName == null) null else ({ style -> seriesName?.let { SeriesStore.setOpening(it, style) } }),
                            zoomed = zoom > 1.01f,
                            onResetZoom = {
                                zoom = 1f
                                panX = 0f
                                panY = 0f
                            },
                        )
                    }
                }

                // Centre : commandes de lecture, inspirées du lecteur de streaming fourni.
                // De grandes cases côte à côte, sans vide entre elles : un doigt posé un peu à côté de l'icône
                // touche quand même le bouton, au lieu de cacher les commandes.
                val several = VideoState.files.size > 1
                val lastText = stringResource(R.string.v_last_video)
                val firstText = stringResource(R.string.v_first_video)
                val placeText = stringResource(R.string.index_of)
                fun tellVideo() {
                    val file = VideoState.files.getOrNull(VideoState.player?.currentMediaItemIndex ?: VideoState.index) ?: return
                    val number = VideoState.files.indexOf(file) + 1
                    notice = placeText.format(number, VideoState.files.size) + " · " + file.nameWithoutExtension
                }
                Row(
                    Modifier.align(Alignment.Center).widthIn(max = 560.dp).fillMaxWidth().padding(horizontal = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (several) PlayerKey(Icons.Rounded.SkipPrevious, 56, stringResource(R.string.v_previous_video), dimmed = VideoState.index == 0) {
                        if (VideoState.goBack()) tellVideo() else notice = firstText
                        show()
                    }
                    PlayerKey(Icons.Rounded.Replay10, 58, stringResource(R.string.v_back_10)) { VideoState.seekBy(-10_000); show() }
                    PlayerKey(if (VideoState.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, 78, stringResource(R.string.v_play_pause)) {
                        VideoState.toggle()
                        show()
                    }
                    PlayerKey(Icons.Rounded.Forward10, 58, stringResource(R.string.v_forward_10)) { VideoState.seekBy(10_000); show() }
                    if (several) PlayerKey(Icons.Rounded.SkipNext, 56, stringResource(R.string.v_next_video), dimmed = !VideoState.hasNext) {
                        if (VideoState.hasNext) {
                            VideoState.next()
                            tellVideo()
                        } else {
                            notice = lastText
                        }
                        show()
                    }
                }

                // Bas : barre de progression et outils
                Column(
                    Modifier.fillMaxWidth().align(Alignment.BottomCenter)
                        .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.75f))))
                        .navigationBarsPadding().padding(horizontal = 16.dp, vertical = 6.dp),
                ) {
                    val shown = dragging?.let { (it * duration).toLong() } ?: position
                    // Aperçu de l'image visée pendant le défilement.
                    preview?.let { image ->
                        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                Image(
                                    bitmap = image,
                                    contentDescription = null,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier.width(168.dp).height(96.dp)
                                        .clip(RoundedCornerShape(10.dp))
                                        .border(1.dp, Color.White.copy(alpha = 0.5f), RoundedCornerShape(10.dp)),
                                )
                                Text(formatMs(shown), color = Color.White, fontSize = 12.sp,
                                    modifier = Modifier.padding(top = 4.dp, bottom = 4.dp))
                            }
                        }
                    }
                    // Repères de chapitre sur la barre.
                    if (SceneScan.chapters.size > 1 && duration > 0) {
                        Box(Modifier.fillMaxWidth().height(4.dp).padding(horizontal = 52.dp)) {
                            SceneScan.chapters.drop(1).forEach { at ->
                                val part = (at.toFloat() / duration).coerceIn(0f, 1f)
                                Box(
                                    Modifier.fillMaxWidth(part).height(4.dp),
                                    contentAlignment = Alignment.CenterEnd,
                                ) {
                                    Box(Modifier.width(2.dp).height(4.dp).background(Color.White.copy(alpha = 0.8f)))
                                }
                            }
                        }
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(formatMs(shown), color = Color.White, fontSize = 12.sp)
                        Slider(
                            value = dragging ?: if (duration > 0) (position.toFloat() / duration).coerceIn(0f, 1f) else 0f,
                            onValueChange = { dragging = it; show() },
                            onValueChangeFinished = {
                                dragging?.let { VideoState.seekTo((it * duration).toLong()) }
                                dragging = null
                            },
                            colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = accent,
                                inactiveTrackColor = Color.White.copy(alpha = 0.25f)),
                            modifier = Modifier.weight(1f).padding(horizontal = 10.dp),
                        )
                        Text("-" + formatMs((duration - shown).coerceAtLeast(0)), color = Color.White, fontSize = 12.sp)
                    }
                    TrackChips { show() }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly, verticalAlignment = Alignment.CenterVertically) {
                        ToolButton(Icons.Rounded.AspectRatio, stringResource(
                            when (VideoState.resize) { 1 -> R.string.v_fill; 2 -> R.string.v_stretch; else -> R.string.v_fit },
                        )) { VideoState.resize = (VideoState.resize + 1) % 3; show() }
                        ToolButton(Icons.Rounded.ScreenRotation, stringResource(if (rotationLocked) R.string.v_rotation_locked else R.string.v_rotate)) {
                            val landscape = context.resources.configuration.orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE
                            activity?.requestedOrientation = if (landscape) ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
                            else ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                            rotationLocked = true
                            show()
                        }
                        ToolButton(Icons.Rounded.Lock, stringResource(R.string.v_lock)) {
                            locked = true
                            notice = lockedText
                        }
                        ToolButton(null, "${formatSpeed(if (VideoState.boosted) 2f else VideoState.speed)}×") {
                            menu = "speed"
                        }
                        if (Build.VERSION.SDK_INT >= 26) {
                            ToolButton(Icons.Rounded.PictureInPictureAlt, stringResource(R.string.v_pip)) {
                                (activity as? MainActivity)?.enterPip()
                            }
                        }
                    }
                    if (VideoState.files.size > 1) {
                        Row(
                            Modifier.fillMaxWidth().padding(top = 4.dp, bottom = 2.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            EpisodeAction(
                                icon = Icons.Rounded.FormatListBulleted,
                                label = stringResource(R.string.v_all_episodes),
                                onClick = { menu = "episodes"; show() },
                            )
                            EpisodeAction(
                                icon = Icons.Rounded.SkipNext,
                                label = stringResource(R.string.v_next_episode),
                                enabled = VideoState.hasNext,
                                onClick = { VideoState.next(); show() },
                            )
                        }
                    }
                }
            }
        }
    }

        if (menu == "dub") DubDialog(onClose = { menu = null })
        if (menu == "ai") AiSubtitlesDialog(onClose = { menu = null })
        if (menu == "sublib") SubtitleLibraryDialog(onClose = { menu = null })
        if (menu == "edit") VideoEditDialog(onClose = { menu = null })
        if (menu == "episodes") {
            EpisodesSheet(
                onPick = { episode -> VideoState.playEpisode(episode); menu = null; show() },
                onClose = { menu = null },
            )
        }

    watermarkFile?.let { file ->
        WatermarkScreen(file, onClose = { watermarkFile = null })
    }
}

private fun formatSpeed(value: Float): String =
    if (value % 1f == 0f) value.toInt().toString() else value.toString().trimEnd('0')

private fun currentBrightness(activity: Activity?): Float {
    val value = activity?.window?.attributes?.screenBrightness ?: -1f
    if (value >= 0f) return value
    return runCatching {
        android.provider.Settings.System.getInt(activity?.contentResolver, android.provider.Settings.System.SCREEN_BRIGHTNESS) / 255f
    }.getOrDefault(0.5f)
}

/** Capture de l'image affichée, enregistrée dans Images › Faxel. */
private fun capture(context: Context, surface: View?, done: (Boolean) -> Unit) {
    val view = surface ?: return done(false)
    if (view.width <= 0 || view.height <= 0) return done(false)
    val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
    fun saveFrame(frame: Bitmap) {
        val ok = runCatching {
            val name = "Faxel_${System.currentTimeMillis()}.jpg"
            if (Build.VERSION.SDK_INT >= 29) {
                val values = ContentValues().apply {
                    put(MediaStore.Images.Media.DISPLAY_NAME, name)
                    put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
                    put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/Faxel")
                }
                val uri = context.contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: error("uri")
                context.contentResolver.openOutputStream(uri)?.use { frame.compress(Bitmap.CompressFormat.JPEG, 92, it) }
            } else {
                val folder = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "Faxel").apply { mkdirs() }
                val file = File(folder, name)
                file.outputStream().use { frame.compress(Bitmap.CompressFormat.JPEG, 92, it) }
                android.media.MediaScannerConnection.scanFile(context, arrayOf(file.absolutePath), null, null)
            }
            true
        }.getOrDefault(false)
        done(ok)
    }
    when (view) {
        is TextureView -> view.bitmap?.let(::saveFrame) ?: done(false)
        is SurfaceView -> {
            if (Build.VERSION.SDK_INT < 24) return done(false)
            PixelCopy.request(view, bitmap, { result ->
                if (result == PixelCopy.SUCCESS) saveFrame(bitmap) else done(false)
            }, Handler(Looper.getMainLooper()))
        }
        else -> done(false)
    }
}

@Composable
private fun VerticalHud(value: Float, icon: ImageVector, modifier: Modifier, maxValue: Float = 1f) {
    Column(
        modifier.clip(RoundedCornerShape(26.dp)).background(Color.Black.copy(alpha = 0.6f)).padding(vertical = 14.dp).width(52.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text("${(value * 100).toInt()}", color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(8.dp))
        Box(Modifier.width(8.dp).height(150.dp).clip(RoundedCornerShape(4.dp)).background(Color.White.copy(alpha = 0.25f)),
            contentAlignment = Alignment.BottomCenter) {
            Box(Modifier.width(8.dp).height((150 * (value / maxValue).coerceIn(0f, 1f)).coerceAtLeast(6f).dp).clip(RoundedCornerShape(4.dp)).background(Color.White))
        }
        Spacer(Modifier.height(8.dp))
        Icon(icon, null, tint = Color.White, modifier = Modifier.size(20.dp))
    }
}

/** Bouton du centre du lecteur : toute sa case répond ; il s'enfonce et vibre dès que le doigt se pose. */
@Composable
private fun RowScope.PlayerKey(icon: ImageVector, circle: Int, label: String, dimmed: Boolean = false, onClick: () -> Unit) {
    val view = LocalView.current
    val touches = remember { MutableInteractionSource() }
    val pressed by touches.collectIsPressedAsState()
    val scale by animateFloatAsState(if (pressed) 0.86f else 1f, tween(110), label = "touche")
    LaunchedEffect(pressed) {
        if (pressed) view.performHapticFeedback(android.view.HapticFeedbackConstants.KEYBOARD_TAP)
    }
    Box(
        Modifier.weight(1f).height(100.dp)
            .clickable(interactionSource = touches, indication = null, role = Role.Button, onClickLabel = label, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier.size(circle.dp).graphicsLayer { scaleX = scale; scaleY = scale }
                .clip(CircleShape).background(Color.White.copy(alpha = if (pressed) 0.38f else 0.15f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, label, tint = Color.White.copy(alpha = if (dimmed) 0.4f else 1f), modifier = Modifier.size((circle * 0.6f).dp))
        }
    }
}

@Composable
private fun ToolButton(icon: ImageVector?, label: String, onClick: () -> Unit) {
    Column(
        Modifier.clip(RoundedCornerShape(10.dp)).clickable(onClick = onClick).padding(horizontal = 10.dp, vertical = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        if (icon != null) {
            Icon(icon, null, tint = Color.White, modifier = Modifier.size(22.dp))
        } else {
            Text(label, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp, modifier = Modifier.height(22.dp))
        }
        if (icon != null) Text(label, color = Color.White.copy(alpha = 0.8f), fontSize = 11.sp, maxLines = 1)
    }
}

@Composable
private fun EpisodeAction(icon: ImageVector, label: String, enabled: Boolean = true, onClick: () -> Unit) {
    Row(
        Modifier.clip(RoundedCornerShape(8.dp))
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = Color.White.copy(alpha = if (enabled) 1f else 0.42f), modifier = Modifier.size(19.dp))
        Text(
            label.uppercase(),
            color = Color.White.copy(alpha = if (enabled) 1f else 0.42f),
            fontWeight = FontWeight.Bold,
            fontSize = 11.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun NextCard(seconds: Int, title: String, modifier: Modifier) {
    Column(
        modifier.widthIn(max = 300.dp).clip(RoundedCornerShape(16.dp)).background(Color.Black.copy(alpha = 0.78f)).padding(14.dp),
    ) {
        Text(stringResource(R.string.v_next_in, seconds), color = Color.White.copy(alpha = 0.75f), fontSize = 13.sp)
        if (title.isNotBlank()) {
            Text(title, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        Spacer(Modifier.height(8.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(
                stringResource(R.string.v_play), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 14.sp,
                modifier = Modifier.clip(RoundedCornerShape(50)).background(Color.White).clickable { VideoState.next() }
                    .padding(horizontal = 14.dp, vertical = 8.dp),
            )
            Text(
                stringResource(R.string.cancel), color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 14.sp,
                modifier = Modifier.clip(RoundedCornerShape(50)).background(Color.White.copy(alpha = 0.18f)).clickable { VideoState.cancelNext() }
                    .padding(horizontal = 14.dp, vertical = 8.dp),
            )
        }
    }
}

@Composable
private fun TrackMenu(open: Boolean, type: Int, allowOff: Boolean, onAi: () -> Unit = {}, onLibrary: () -> Unit = {}, onClose: () -> Unit) {
    val context = LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    // Relu quand les pistes changent.
    val version = VideoState.tracksVersion
    val choices = remember(version, open) { VideoState.choices(type) }
    var translateDialog by remember { mutableStateOf(false) }
    var styleDialog by remember { mutableStateOf(false) }
    var syncDialog by remember { mutableStateOf(false) }
    var targetLanguage by remember { mutableStateOf("fr") }
    var languageMenu by remember { mutableStateOf(false) }
    var sourceLanguage by remember(version, open) {
        mutableStateOf(VideoState.current?.let { Subtitles.find(it).firstOrNull()?.language } ?: "en")
    }
    var sourceMenu by remember { mutableStateOf(false) }
    var translating by remember { mutableStateOf(false) }
    var translationError by remember { mutableStateOf<String?>(null) }
    DropdownMenu(
        expanded = open,
        onDismissRequest = onClose,
        properties = PopupProperties(focusable = true, dismissOnClickOutside = false, dismissOnBackPress = true),
    ) {
        if (allowOff) {
            val anySelected = choices.any { it.selected }
            DropdownMenuItem(
                text = { Text((if (!anySelected) "✓ " else "") + stringResource(R.string.v_subs_off)) },
                onClick = { VideoState.select(type, null); onClose() },
            )
        }
        if (choices.isEmpty()) {
            DropdownMenuItem(text = { Text(stringResource(R.string.v_none)) }, onClick = onClose, enabled = false)
        }
        choices.forEach { choice ->
            DropdownMenuItem(
                text = { Text((if (choice.selected) "✓ " else "") + choice.label) },
                onClick = { VideoState.select(type, choice); onClose() },
            )
        }
        if (type == C.TRACK_TYPE_TEXT && VideoState.current != null) {
            // Deuxième langue : un autre fichier de sous-titres, affiché en haut de l'image.
            val others = remember(version, open) { VideoState.current?.let { Subtitles.find(it) }.orEmpty() }
            if (others.isNotEmpty()) {
                HorizontalDivider()
                Text(str(R.string.v_second_language), color = Muted, fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
                DropdownMenuItem(
                    text = { Text((if (VideoState.secondSubtitle == null) "✓ " else "") + stringResource(R.string.v_subs_off)) },
                    onClick = { VideoState.chooseSecondSubtitle(null); onClose() },
                )
                others.forEach { sub ->
                    DropdownMenuItem(
                        text = { Text((if (VideoState.secondSubtitle == sub.file) "✓ " else "") + sub.label) },
                        onClick = { VideoState.chooseSecondSubtitle(sub.file); onClose() },
                    )
                }
            }
            // Style des sous-titres, directement depuis le lecteur.
            HorizontalDivider()
            DropdownMenuItem(text = { Text(str(R.string.ss_title)) }, onClick = { onClose(); styleDialog = true })
            DropdownMenuItem(text = { Text(str(R.string.sync_title)) }, onClick = { onClose(); syncDialog = true })
            DropdownMenuItem(
                text = { Text((if (Prefs.pauseAfterCue.value) "✓ " else "") + str(R.string.v_pause_after_cue)) },
                onClick = { Prefs.pauseAfterCue.value = !Prefs.pauseAfterCue.value; onClose() },
            )
            DropdownMenuItem(
                text = { Text((if (Prefs.subtitleWordFollow.value) "✓ " else "") + str(R.string.v_word_follow)) },
                onClick = { Prefs.subtitleWordFollow.value = !Prefs.subtitleWordFollow.value; onClose() },
            )
            HorizontalDivider()
            DropdownMenuItem(text = { Text(str(R.string.ai_menu)) }, onClick = { onClose(); onAi() })
            DropdownMenuItem(text = { Text(str(R.string.ai_my_subtitles)) }, onClick = { onClose(); onLibrary() })
            DropdownMenuItem(
                text = { Text(str(R.string.vs_translate_menu)) },
                onClick = {
                    onClose()
                    translationError = null
                    translateDialog = true
                },
            )
        }
        HorizontalDivider()
        DropdownMenuItem(text = { Text(stringResource(R.string.close)) }, onClick = onClose)
    }
    if (styleDialog) SubtitleStyleDialog { styleDialog = false }
    if (syncDialog) SubtitleSyncDialog { syncDialog = false }
    if (translateDialog) {
        AlertDialog(
            onDismissRequest = { if (!translating) translateDialog = false },
            title = { Text(str(R.string.vs_translate)) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(str(R.string.vs_translate_desc))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(str(R.string.vs_from), modifier = Modifier.weight(1f))
                        Box {
                            TextButton(onClick = { sourceMenu = true }) {
                                Text(SubtitleTranslator.languages.firstOrNull { it.first == sourceLanguage }?.second ?: sourceLanguage)
                            }
                            DropdownMenu(expanded = sourceMenu, onDismissRequest = { sourceMenu = false },
                                properties = PopupProperties(focusable = true, dismissOnClickOutside = false, dismissOnBackPress = true)) {
                                SubtitleTranslator.languages.forEach { (code, label) ->
                                    DropdownMenuItem(text = { Text(label) }, onClick = { sourceLanguage = code; sourceMenu = false })
                                }
                                DropdownMenuItem(text = { Text(stringResource(R.string.close)) }, onClick = { sourceMenu = false })
                            }
                        }
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("Vers", modifier = Modifier.weight(1f))
                        Box {
                            TextButton(onClick = { languageMenu = true }) {
                                Text(SubtitleTranslator.languages.first { it.first == targetLanguage }.second)
                            }
                            DropdownMenu(expanded = languageMenu, onDismissRequest = { languageMenu = false },
                                properties = PopupProperties(focusable = true, dismissOnClickOutside = false, dismissOnBackPress = true)) {
                                SubtitleTranslator.languages.forEach { (code, label) ->
                                    DropdownMenuItem(
                                        text = { Text(label) },
                                        onClick = { targetLanguage = code; languageMenu = false },
                                    )
                                }
                                DropdownMenuItem(text = { Text(stringResource(R.string.close)) }, onClick = { languageMenu = false })
                            }
                        }
                    }
                    if (translating) {
                        CircularProgressIndicator(modifier = Modifier.size(22.dp), color = accent, strokeWidth = 2.dp)
                        Text(str(R.string.vs_downloading), fontSize = 12.sp)
                    }
                    translationError?.let { Text(it, color = Color(0xFFFF7373), fontSize = 12.sp) }
                }
            },
            confirmButton = {
                TextButton(enabled = !translating, onClick = {
                    val current = VideoState.current ?: return@TextButton
                    val subtitle = Subtitles.find(current).firstOrNull()?.file
                    if (subtitle == null) {
                        translationError = str(R.string.vs_no_subs)
                        return@TextButton
                    }
                    translating = true
                    translationError = null
                    scope.launch {
                        val result = runCatching {
                            withContext(Dispatchers.IO) {
                                SubtitleTranslator.translate(context, subtitle, sourceLanguage, targetLanguage)
                            }
                        }
                        translating = false
                        result.onSuccess { file ->
                            VideoState.attachTranslatedSubtitle(file)
                            translateDialog = false
                        }.onFailure { failure ->
                            translationError = failure.localizedMessage ?: str(R.string.vs_translate_failed)
                        }
                    }
                }) { Text(str(if (translating) R.string.va_working else R.string.vs_translate_do)) }
            },
            dismissButton = { TextButton(enabled = !translating, onClick = { translateDialog = false }) { Text(str(R.string.close)) } },
        )
    }
}

@Composable
private fun MoreMenu(
    open: Boolean,
    page: String,
    onPage: (String) -> Unit,
    onClose: () -> Unit,
    onShot: () -> Unit,
    onWatermark: () -> Unit,
    onEdit: () -> Unit = {},
    night: Float,
    onNight: (Float) -> Unit,
    onChapters: () -> Unit,
    onFindLine: () -> Unit,
    onQuiz: () -> Unit = {},
    onCast: () -> Unit = {},
    onBurn: () -> Unit = {},
    onParty: () -> Unit = {},
    seriesIntro: Boolean,
    introStarted: Boolean,
    onIntroStart: () -> Unit,
    onIntroEnd: () -> Unit,
    onRecapEnd: (() -> Unit)? = null,
    onOpening: ((String) -> Unit)? = null,
    zoomed: Boolean,
    onResetZoom: () -> Unit,
) {
    DropdownMenu(
        expanded = open,
        onDismissRequest = onClose,
        properties = PopupProperties(focusable = true, dismissOnClickOutside = false, dismissOnBackPress = true),
    ) {
        when (page) {
            "speed" -> {
                Column(Modifier.width(260.dp).padding(horizontal = 16.dp, vertical = 8.dp)) {
                    Text("${str(R.string.ve_speed)} ${formatSpeed(VideoState.speed)}×", color = Color.White, fontWeight = FontWeight.SemiBold)
                    Slider(
                        value = VideoState.speed.coerceIn(0.5f, 2.5f),
                        onValueChange = { VideoState.setSpeed(it) },
                        valueRange = 0.5f..2.5f,
                        steps = 7,
                        colors = SliderDefaults.colors(thumbColor = accent, activeTrackColor = accent),
                    )
                }
                HorizontalDivider()
                SPEEDS.forEach { value ->
                    DropdownMenuItem(
                        text = { Text((if (VideoState.speed == value) "✓ " else "") + formatSpeed(value) + "×") },
                        onClick = { VideoState.setSpeed(value); onClose() },
                    )
                }
                DropdownMenuItem(text = { Text(stringResource(R.string.close)) }, onClick = onClose)
            }
            "night" -> {
                Column(Modifier.width(260.dp).padding(horizontal = 16.dp, vertical = 8.dp)) {
                    Text(stringResource(R.string.v_night) + " : " + (night * 100).toInt() + " %",
                        color = Color.White, fontWeight = FontWeight.SemiBold)
                    Slider(
                        value = night,
                        onValueChange = onNight,
                        valueRange = 0f..0.85f,
                        colors = SliderDefaults.colors(thumbColor = accent, activeTrackColor = accent),
                    )
                }
                HorizontalDivider()
                DropdownMenuItem(text = { Text(stringResource(R.string.v_night_off)) }, onClick = { onNight(0f); onClose() })
                DropdownMenuItem(text = { Text(stringResource(R.string.close)) }, onClick = onClose)
            }
            "sleep" -> {
                DropdownMenuItem(text = { Text(stringResource(R.string.v_sleep_off)) }, onClick = { VideoState.setSleep(0); onClose() })
                DropdownMenuItem(text = { Text(stringResource(R.string.v_sleep_end)) }, onClick = { VideoState.setSleep(-1); onClose() })
                listOf(15, 30, 45, 60, 90).forEach { minutes ->
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.v_minutes, minutes)) },
                        onClick = { VideoState.setSleep(minutes); onClose() },
                    )
                }
                DropdownMenuItem(text = { Text(stringResource(R.string.close)) }, onClick = onClose)
            }
            else -> {
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.v_speed) + " : " + formatSpeed(VideoState.speed) + "×") },
                    onClick = { onPage("speed") },
                )
                DropdownMenuItem(
                    text = { Text((if (VideoState.repeatOne) "✓ " else "") + stringResource(R.string.v_repeat)) },
                    onClick = { VideoState.toggleRepeat(); onClose() },
                )
                val sleepText = when {
                    VideoState.sleepAtEnd -> stringResource(R.string.v_sleep_end)
                    VideoState.sleepEnd != null -> stringResource(R.string.v_minutes,
                        (((VideoState.sleepEnd ?: 0L) - System.currentTimeMillis()) / 60_000L + 1).toInt())
                    else -> stringResource(R.string.v_sleep_off)
                }
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.v_sleep) + " : " + sleepText) },
                    onClick = { onPage("sleep") },
                )
                DropdownMenuItem(
                    text = { Text(stringResource(R.string.v_night) + " : " + (night * 100).toInt() + " %") },
                    onClick = { onPage("night") },
                )
                if (zoomed) {
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.v_zoom_reset)) },
                        onClick = { onResetZoom(); onClose() },
                    )
                }
                HorizontalDivider()
                DropdownMenuItem(text = { Text(stringResource(R.string.v_chapters) + "…") }, onClick = { onClose(); onChapters() })
                DropdownMenuItem(text = { Text(stringResource(R.string.v_find_line) + "…") }, onClick = { onClose(); onFindLine() })
                DropdownMenuItem(text = { Text(stringResource(R.string.vq_title)) }, onClick = { onClose(); onQuiz() })
                DropdownMenuItem(text = { Text(stringResource(R.string.sb_title)) }, onClick = { onClose(); onBurn() })
                if (VideoState.clearVoicePossible) DropdownMenuItem(
                    text = { Text((if (Prefs.clearVoice.value) "✓ " else "") + stringResource(R.string.cv_title)) },
                    onClick = {
                        Prefs.clearVoice.value = !Prefs.clearVoice.value
                        VideoState.applyClearVoice()
                    },
                )
                DropdownMenuItem(text = { Text(stringResource(R.string.cast_title) + "…") }, onClick = { onClose(); onCast() })
                val shownFile = VideoState.current
                if (shownFile != null && com.faxel.app.playback.OtherPlayer.allowed(shownFile)) {
                    val owner = LocalContext.current
                    val missing = stringResource(R.string.player_missing)
                    listOf("vlc" to R.string.player_open_vlc, "system" to R.string.player_open_system).forEach { (kind, label) ->
                        DropdownMenuItem(text = { Text(stringResource(label)) }, onClick = {
                            onClose()
                            val at = VideoState.player?.currentPosition ?: 0L
                            VideoState.pause()
                            if (!com.faxel.app.playback.OtherPlayer.open(owner, shownFile, kind, at)) {
                                android.widget.Toast.makeText(owner, missing, android.widget.Toast.LENGTH_LONG).show()
                            }
                        })
                    }
                }
                if (Prefs.watchParty.value) DropdownMenuItem(text = { Text(stringResource(R.string.party_title) + "…") }, onClick = { onClose(); onParty() })
                if (seriesIntro) {
                    DropdownMenuItem(
                        text = { Text(stringResource(if (introStarted) R.string.intro_end_here else R.string.intro_start_here)) },
                        onClick = { if (introStarted) { onClose(); onIntroEnd() } else onIntroStart() },
                    )
                }
                // Récapitulatif marqué à la main, et façon dont s'ouvrent les épisodes de la série.
                if (onRecapEnd != null) {
                    DropdownMenuItem(text = { Text(str(R.string.recap_end_here)) }, onClick = { onClose(); onRecapEnd() })
                }
                if (onOpening != null) {
                    var openingMenu by remember { mutableStateOf(false) }
                    DropdownMenuItem(text = { Text(str(R.string.opening_title) + "…") }, onClick = { openingMenu = true })
                    DropdownMenu(openingMenu, onDismissRequest = { openingMenu = false }) {
                        listOf("recap" to R.string.opening_recap, "cold" to R.string.opening_cold, "intro" to R.string.opening_intro).forEach { (id, label) ->
                            DropdownMenuItem(text = { Text(str(label)) }, onClick = { openingMenu = false; onClose(); onOpening(id) })
                        }
                    }
                }
                DropdownMenuItem(text = { Text(stringResource(R.string.v_screenshot)) }, onClick = { onClose(); onShot() })
                DropdownMenuItem(text = { Text(str(R.string.ve_title)) }, onClick = { onClose(); onEdit() })
                DropdownMenuItem(text = { Text(stringResource(R.string.wm_title) + "…") }, onClick = { onClose(); onWatermark() })
                DropdownMenuItem(text = { Text(stringResource(R.string.close)) }, onClick = onClose)
            }
        }
    }
}

/** Image assombrie pendant un passage qui clignote, et avertissement au premier trouvé. */
@Composable
private fun FlashShade(position: Long) {
    val guard = com.faxel.app.playback.FlashGuard
    var warned by remember { mutableStateOf(false) }
    val any = guard.spans.isNotEmpty()
    LaunchedEffect(any) {
        if (any) {
            warned = true
            delay(6_000)
        }
        warned = false
    }
    val flashing = guard.isFlashing(position / 1000.0)
    if (!flashing && !warned) return
    Box(Modifier.fillMaxSize().background(if (flashing) Color.Black.copy(alpha = 0.72f) else Color.Transparent)) {
        Text(
            "⚠ " + stringResource(R.string.fl_warning), color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
            modifier = Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 90.dp).clip(RoundedCornerShape(50))
                .background(Color.Black.copy(alpha = 0.75f)).padding(horizontal = 16.dp, vertical = 10.dp),
        )
    }
}

/**
 * Pastilles de pistes sous la barre de progression : les langues audio et les sous-titres
 * d'un seul toucher, comme sur les grandes plateformes, au lieu d'ouvrir un menu.
 */
@Composable
private fun TrackChips(onAction: () -> Unit) {
    val audio = VideoState.choices(C.TRACK_TYPE_AUDIO)
    val subs = VideoState.choices(C.TRACK_TYPE_TEXT)
    if (audio.size <= 1 && subs.isEmpty()) return
    val subsOn = subs.any { it.selected }
    LazyRow(
        Modifier.fillMaxWidth().padding(vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (audio.size > 1) {
            items(audio.size) { i ->
                val choice = audio[i]
                TrackChip(choice.label, choice.selected) {
                    VideoState.select(C.TRACK_TYPE_AUDIO, choice)
                    onAction()
                }
            }
        }
        if (subs.isNotEmpty()) {
            item {
                TrackChip(stringResource(R.string.v_subs_off), !subsOn) {
                    VideoState.select(C.TRACK_TYPE_TEXT, null)
                    onAction()
                }
            }
            items(subs.size) { i ->
                val choice = subs[i]
                TrackChip(stringResource(R.string.v_subs_with, choice.label), choice.selected) {
                    VideoState.select(C.TRACK_TYPE_TEXT, choice)
                    onAction()
                }
            }
        }
    }
}

@Composable
private fun TrackChip(label: String, selected: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.clip(RoundedCornerShape(50))
            .background(if (selected) Color.White.copy(alpha = 0.28f) else Color.White.copy(alpha = 0.10f))
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (selected) {
            Icon(Icons.Rounded.Check, null, tint = Color.White, modifier = Modifier.size(15.dp))
            Spacer(Modifier.size(5.dp))
        }
        Text(label, color = Color.White, fontSize = 13.sp, maxLines = 1)
    }
}


/** Séries déjà analysées pendant cette session (pas de nouvelle analyse à chaque épisode). */
private object AutoIntro {
    val tried = mutableSetOf<String>()
}

/** Couleurs proposées pour le texte des sous-titres. */
object SubtitleColors {
    val all = listOf(
        "white" to 0xFFFFFFFF.toInt(),
        "yellow" to 0xFFFFE033.toInt(),
        "cyan" to 0xFF73E6FF.toInt(),
        "green" to 0xFF80FF8C.toInt(),
        "pink" to 0xFFFF99D9.toInt(),
        "orange" to 0xFFFFAD4D.toInt(),
    )

    fun argb(id: String): Int = all.firstOrNull { it.first == id }?.second ?: 0xFFFFFFFF.toInt()
}

/**
 * Liste des épisodes du lecteur, comme sur Netflix : saisons séparées, image, « S1 · E3 »,
 * avancement et épisodes vus. Pour des vidéos simples, une liste claire des vidéos du dossier.
 */
@kotlin.OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun EpisodesSheet(onPick: (Int) -> Unit, onClose: () -> Unit) {
    val files = VideoState.files
    val byPath = remember(files) {
        val videos = com.faxel.app.engine.Engine.entries.filter { it.exists && it.isVideo }
        val group = SeriesStore.groups(videos).firstOrNull { g -> g.episodes.any { e -> e.entry.path == files.getOrNull(VideoState.index)?.absolutePath } }
        group?.episodes?.associateBy { it.entry.path } ?: emptyMap()
    }
    val seasons = remember(byPath) { byPath.values.map { it.season }.distinct().sorted() }
    val currentSeason = byPath[files.getOrNull(VideoState.index)?.absolutePath]?.season
    var season by remember { mutableStateOf(currentSeason ?: seasons.firstOrNull() ?: 1) }
    val shown = files.indices.filter { index ->
        seasons.size < 2 || byPath[files[index].absolutePath]?.season == season
    }
    val listState = androidx.compose.foundation.lazy.rememberLazyListState(
        initialFirstVisibleItemIndex = shown.indexOf(VideoState.index).coerceAtLeast(0)
    )
    androidx.compose.material3.ModalBottomSheet(onDismissRequest = onClose, containerColor = Color(0xFF141418)) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
            Text(str(R.string.vs_episodes), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            if (seasons.size > 1) {
                Row(
                    Modifier.horizontalScroll(rememberScrollState()).padding(vertical = 10.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    seasons.forEach { value ->
                        val chosen = value == season
                        Text(
                            str(R.string.season_number, value), color = if (chosen) Color.Black else Color.White, fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            modifier = Modifier.clip(RoundedCornerShape(50)).background(if (chosen) Color.White else Color.White.copy(alpha = 0.12f))
                                .clickable { season = value }.padding(horizontal = 14.dp, vertical = 7.dp),
                        )
                    }
                }
            }
            androidx.compose.foundation.lazy.LazyColumn(state = listState, modifier = Modifier.heightIn(max = 520.dp)) {
                items(shown.size) { position ->
                    val index = shown[position]
                    val file = files[index]
                    val episode = byPath[file.absolutePath]
                    val playing = index == VideoState.index
                    val watched = file.absolutePath in SeriesStore.watched
                    val total = com.faxel.app.engine.Engine.entries.firstOrNull { it.path == file.absolutePath }?.duration ?: 0.0
                    val fraction = if (total > 0) (VideoState.savedPosition(file.absolutePath) / (total * 1000)).toFloat().coerceIn(0f, 1f) else 0f
                    Row(
                        Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp))
                            .background(if (playing) Color.White.copy(alpha = 0.08f) else Color.Transparent)
                            .clickable { onPick(index) }.padding(8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(Modifier.width(128.dp).aspectRatio(16f / 9f).clip(RoundedCornerShape(8.dp))) {
                            Thumb(null, file.absolutePath, modifier = Modifier.fillMaxSize())
                            if (fraction > 0.02f && !watched) {
                                Box(Modifier.align(Alignment.BottomStart).fillMaxWidth().height(3.dp).background(Color.White.copy(alpha = 0.3f)))
                                Box(Modifier.align(Alignment.BottomStart).fillMaxWidth(fraction).height(3.dp).background(accent))
                            }
                            if (playing) {
                                Icon(Icons.Rounded.PlayArrow, null, tint = Color.White,
                                    modifier = Modifier.align(Alignment.Center).size(30.dp).background(Color.Black.copy(alpha = 0.5f), CircleShape).padding(3.dp))
                            }
                        }
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            val head = if (episode != null) "S${episode.season} · E${episode.number}" else "${index + 1}"
                            Text(head, color = if (playing) accent else Color.White.copy(alpha = 0.6f), fontSize = 12.sp, fontWeight = FontWeight.Bold)
                            Text(file.nameWithoutExtension, color = Color.White, fontSize = 14.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            if (watched) Text(str(R.string.films_seen_one), color = Color(0xFF66BB6A), fontSize = 12.sp)
                        }
                    }
                }
            }
            Spacer(Modifier.height(16.dp))
        }
    }
}


/** Bouton direct de la barre du haut (vitesse, mode nuit, minuterie…), coloré quand le réglage est actif. */
@Composable
private fun QuickButton(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, active: Boolean, accent: Color, onClick: () -> Unit) {
    IconButton(onClick = onClick) {
        Icon(icon, contentDescription = label, tint = if (active) accent else Color.White)
    }
}
