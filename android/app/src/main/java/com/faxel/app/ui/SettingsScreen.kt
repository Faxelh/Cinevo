package com.faxel.app.ui

import androidx.compose.foundation.layout.height
import androidx.compose.runtime.rememberCoroutineScope
import kotlinx.coroutines.launch
import androidx.compose.material3.TextButton
import kotlin.math.roundToInt
import androidx.compose.material3.MaterialTheme
import androidx.appcompat.app.AppCompatDelegate
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AddAPhoto
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.ui.layout.ContentScale
import coil.compose.AsyncImage
import androidx.core.os.LocaleListCompat
import com.faxel.app.R
import com.faxel.app.data.Prefs
import com.faxel.app.engine.Engine
import com.faxel.app.engine.Storage

private val languages = listOf(
    "" to R.string.lang_system, "fr" to R.string.lang_fr, "en" to R.string.lang_en,
    "es" to R.string.lang_es, "de" to R.string.lang_de, "ru" to R.string.lang_ru,
)

@Composable
fun SettingsScreen() {
    val context = LocalContext.current
    val lang = AppCompatDelegate.getApplicationLocales().toLanguageTags().substringBefore('-')
    val engine = Engine.settings
    var rescanned by remember { mutableStateOf<Int?>(null) }
    var iconDialog by remember { mutableStateOf(false) }
    val profilePicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) {
            runCatching { context.contentResolver.takePersistableUriPermission(uri, android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            Prefs.profilePhoto.value = uri.toString()
        }
    }
    val backgroundPicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) {
            runCatching { context.contentResolver.takePersistableUriPermission(uri, android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            Prefs.playerBackgroundPhoto.value = uri.toString()
            Prefs.playerBackground.value = "photo"
        }
    }

    if (iconDialog) AppIconDialog { iconDialog = false }

    // « Ma photo » alors qu'une photo existe déjà : la reprendre ou en choisir une autre.
    var askingPhoto by remember { mutableStateOf(false) }
    if (askingPhoto) {
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { askingPhoto = false },
            title = { Text(stringResource(R.string.player_background_photo)) },
            confirmButton = {
                TextButton({
                    askingPhoto = false
                    Prefs.playerBackground.value = "photo"
                }) { Text(stringResource(R.string.photo_use_current)) }
            },
            dismissButton = {
                TextButton({
                    askingPhoto = false
                    backgroundPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                }) { Text(stringResource(R.string.photo_change)) }
            },
        )
    }

    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        LazyColumn(Modifier.fillMaxSize().widthIn(max = 720.dp), contentPadding = PaddingValues(bottom = 32.dp)) {
            item { ScreenTitle(stringResource(R.string.tab_settings)) }
            item { ThemeQuickPicker(Prefs.theme.value) { Prefs.theme.value = it } }

            item { Group(stringResource(R.string.profile)) }
            item { ProfileSection(onRemovePhoto = { Prefs.profilePhoto.value = "" }) {
                profilePicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
            } }

            item { Group(stringResource(R.string.general)) }
            item {
                ChoiceText(
                    stringResource(R.string.theme_title),
                    listOf(
                        "dark" to stringResource(R.string.theme_dark),
                        "light" to stringResource(R.string.theme_light),
                        "system" to stringResource(R.string.theme_system),
                    ),
                    Prefs.theme.value,
                ) { Prefs.theme.value = it }
            }
            item {
                ChoiceText(
                    stringResource(R.string.font_title),
                    listOf(
                        "default" to stringResource(R.string.font_default),
                        "condensed" to stringResource(R.string.font_condensed),
                        "serif" to stringResource(R.string.font_serif),
                        "mono" to stringResource(R.string.font_mono),
                        "cursive" to stringResource(R.string.font_cursive),
                        "light" to stringResource(R.string.font_light),
                        "thin" to stringResource(R.string.font_thin),
                        "medium" to stringResource(R.string.font_medium),
                        "black" to stringResource(R.string.font_black),
                        "condensed_light" to stringResource(R.string.font_condensed_light),
                        "condensed_medium" to stringResource(R.string.font_condensed_medium),
                        "smallcaps" to stringResource(R.string.font_smallcaps),
                        "casual" to stringResource(R.string.font_casual),
                        "serif_mono" to stringResource(R.string.font_serif_mono),
                    ),
                    Prefs.appFont.value,
                ) { Prefs.appFont.value = it }
            }
            item {
                SizeSlider(stringResource(R.string.text_size), Prefs.textScale.value, 0.85f..1.25f, 1f, { "${(it * 100).toInt()} %" }) {
                    Prefs.textScale.value = (it * 20).roundToInt() / 20f
                }
            }
            item {
                Choice(stringResource(R.string.language), languages, lang) { tag ->
                    AppCompatDelegate.setApplicationLocales(
                        if (tag.isEmpty()) LocaleListCompat.getEmptyLocaleList() else LocaleListCompat.forLanguageTags(tag),
                    )
                    Engine.setLanguage(tag)
                }
            }
            item {
                Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                    Text(stringResource(R.string.accent_color), color = Ink, fontSize = 16.sp)
                    Spacer(Modifier.size(10.dp))
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        items(Prefs.accents) { hex ->
                            val selected = Prefs.accent.value.equals(hex, true)
                            Box(
                                Modifier.size(36.dp).clip(CircleShape).background(colorFromHex(hex))
                                    .border(if (selected) 3.dp else 0.dp, Ink, CircleShape)
                                    .clickable { Prefs.accent.value = hex },
                            )
                        }
                    }
                }
            }

            item { Group(stringResource(R.string.player_appearance)) }
            item { Toggle(stringResource(R.string.player_animations), "", Prefs.playerAnimations.value) { Prefs.playerAnimations.value = it } }

            item { Group(stringResource(R.string.downloads)) }
            item {
                Choice(stringResource(R.string.default_type), listOf("video" to R.string.video, "audio" to R.string.audio), Prefs.defaultMedia.value) {
                    Prefs.defaultMedia.value = it
                    DownloadModel.media = it
                }
            }
            item {
                val qualities = listOf(BEST, "4320p", "2160p", "1440p", "1080p", "720p", "480p", "360p")
                ChoiceText(stringResource(R.string.default_quality), qualities.map { it to (if (it == BEST) stringResource(R.string.best) else it) }, Prefs.defaultQuality.value) {
                    Prefs.defaultQuality.value = it
                    DownloadModel.quality = it
                }
            }
            item {
                val max = engine.optInt("max_parallel", 2)
                ChoiceText(stringResource(R.string.parallel), (1..8).map { "$it" to "$it" }, "$max") { Engine.setSetting("max_parallel", it.toInt()) }
            }
            item { Toggle(stringResource(R.string.one_tap_share), stringResource(R.string.one_tap_share_hint), Prefs.oneTapShare.value) { Prefs.oneTapShare.value = it } }
            item { Toggle(stringResource(R.string.clean_titles), "", engine.optBoolean("clean_titles", true)) { Engine.setSetting("clean_titles", it) } }
            item {
                // Langue du son quand le site en propose plusieurs (traductions Meta AI de Facebook…).
                ChoiceText(
                    stringResource(R.string.audio_language),
                    listOf("original" to stringResource(R.string.audio_language_original)) +
                        listOf("fr", "en", "es", "pt", "de", "it", "ar").map { code ->
                            code to java.util.Locale(code).getDisplayLanguage(java.util.Locale.getDefault()).replaceFirstChar { it.titlecase() }
                        },
                    engine.optString("audio_language", "original"),
                ) { Engine.setSetting("audio_language", it) }
            }
            item { Toggle(stringResource(R.string.skip_duplicates), "", engine.optBoolean("skip_duplicates", true)) { Engine.setSetting("skip_duplicates", it) } }
            item { Toggle(stringResource(R.string.auto_retry), "", engine.optBoolean("auto_retry", true)) { Engine.setSetting("auto_retry", it) } }
            item { Toggle(stringResource(R.string.allow_av1), stringResource(R.string.allow_av1_hint), engine.optBoolean("allow_av1", false)) { Engine.setSetting("allow_av1", it) } }

            item { Group(stringResource(R.string.tab_browser)) }
            item { Toggle(stringResource(R.string.ask_download), stringResource(R.string.ask_download_hint), Prefs.askDownload.value) { Prefs.askDownload.value = it } }
            item { Toggle(stringResource(R.string.sch_wifi), "", Prefs.downloadWifiOnly.value) { Prefs.downloadWifiOnly.value = it } }
            item { Toggle(stringResource(R.string.sch_charge), "", Prefs.downloadChargeOnly.value) { Prefs.downloadChargeOnly.value = it } }
            item { Toggle(stringResource(R.string.sch_night), "", Prefs.downloadNightOnly.value) { Prefs.downloadNightOnly.value = it } }
            item { Toggle(stringResource(R.string.browser_cookies), stringResource(R.string.browser_cookies_hint), engine.optBoolean("use_browser_cookies", false)) { Engine.setSetting("use_browser_cookies", it) } }
            item { ConnectedAccountsRow() }
            item {
                ChoiceText(
                    stringResource(R.string.search_engine),
                    listOf("google" to "Google", "duckduckgo" to "DuckDuckGo", "bing" to "Bing", "youtube" to "YouTube"),
                    Prefs.searchEngine.value,
                ) { Prefs.searchEngine.value = it }
            }

            item { Group(stringResource(R.string.player)) }
            item {
                Toggle(stringResource(R.string.floating_bubble), stringResource(R.string.floating_bubble_hint), Prefs.floatingBubble.value) { on ->
                    Prefs.floatingBubble.value = on
                    if (on && !com.faxel.app.playback.FloatingBubble.allowed(context)) {
                        com.faxel.app.playback.FloatingBubble.askPermission(context)
                    }
                }
            }
            item {
                // Sonnerie du jour : un favori différent chaque jour.
                var daily by remember { mutableStateOf(DailyRingtone.enabled(context)) }
                Toggle(stringResource(R.string.rt_daily), stringResource(R.string.rt_daily_hint), daily) { on ->
                    daily = on
                    DailyRingtone.setEnabled(context, on)
                    if (on && !RingtoneMaker.canSet(context)) RingtoneMaker.askPermission(context)
                }
            }
            item {
                ChoiceText(
                    stringResource(R.string.player_background),
                    listOf(
                        "artwork" to stringResource(R.string.player_background_artwork),
                        "photo" to stringResource(R.string.player_background_photo),
                        "gradient" to stringResource(R.string.player_background_gradient),
                        "black" to stringResource(R.string.player_background_black),
                    ), Prefs.playerBackground.value,
                ) { value ->
                    if (value == "photo") {
                        if (Prefs.playerBackgroundPhoto.value.isNotBlank()) askingPhoto = true
                        else backgroundPicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                    } else Prefs.playerBackground.value = value
                }
            }
            item { Toggle(stringResource(R.string.hide_cover), stringResource(R.string.hide_cover_hint), Prefs.hideCover.value) { Prefs.hideCover.value = it } }
            item {
                ChoiceText(
                    stringResource(R.string.player_cover),
                    listOf("cassette" to stringResource(R.string.cover_cassette), "vinyl" to stringResource(R.string.cover_vinyl), "square" to stringResource(R.string.cover_square)) +
                        extraCoverLabels.map { (id, label) -> id to stringResource(label) },
                    Prefs.playerCover.value,
                ) { Prefs.playerCover.value = it }
            }
            item {
                ChoiceText(
                    stringResource(R.string.visualizer),
                    listOf("bars" to stringResource(R.string.visualizer_bars), "wave" to stringResource(R.string.visualizer_wave)) +
                        extraVisualizerLabels.map { (id, label) -> id to stringResource(label) } +
                        listOf("none" to stringResource(R.string.visualizer_none)),
                    Prefs.visualizerStyle.value,
                ) { Prefs.visualizerStyle.value = it }
            }
            // Changement automatique (manuel, à chaque morceau, toutes les 10 s, 30 s, 1 min, 5 min).
            item {
                val intervals = autoIntervalLabels.map { (value, label) -> value to stringResource(label) }
                Column {
                    Text(stringResource(R.string.st_auto_title), color = Muted, fontSize = 13.sp, modifier = Modifier.padding(start = 16.dp, top = 8.dp))
                    ChoiceText(stringResource(R.string.st_auto_cover), intervals, Prefs.autoCover.value) { Prefs.autoCover.value = it }
                    ChoiceText(stringResource(R.string.st_auto_visualizer), intervals, Prefs.autoVisualizer.value) { Prefs.autoVisualizer.value = it }
                    ChoiceText(stringResource(R.string.st_auto_background), intervals, Prefs.autoBackground.value) { Prefs.autoBackground.value = it }
                }
            }
            item { Toggle(stringResource(R.string.dim_player_background), "", Prefs.dimPlayerBackground.value) { Prefs.dimPlayerBackground.value = it } }
            item { Toggle(stringResource(R.string.auto_subtitles), stringResource(R.string.auto_subtitles_hint), Prefs.autoSubtitles.value) { Prefs.autoSubtitles.value = it } }
            item {
                // Style des sous-titres : styles tout faits, police, fond, contour, position.
                var open by remember { mutableStateOf(false) }
                Row(Modifier.fillMaxWidth().clickable { open = true }.padding(horizontal = 20.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(stringResource(R.string.ss_title), color = Ink, fontSize = 15.sp)
                        Text(stringResource(R.string.ss_hint), color = Muted, fontSize = 13.sp)
                    }
                    Text("›", color = Muted, fontSize = 20.sp)
                }
                if (open) SubtitleStyleDialog { open = false }
            }
            item { Toggle(stringResource(R.string.subtitle_polish), stringResource(R.string.subtitle_polish_hint), Prefs.subtitlePolish.value) { Prefs.subtitlePolish.value = it } }
            item { Toggle(stringResource(R.string.auto_pip), "", Prefs.autoPip.value) { Prefs.autoPip.value = it } }

            item { Group(stringResource(R.string.storage)) }
            item {
                val full = Storage.hasFullAccess(context)
                Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                    Text(stringResource(R.string.storage_folder), color = Ink, fontSize = 16.sp)
                    Text(Engine.root?.absolutePath ?: "—", color = Muted, fontSize = 13.sp)
                    if (!full) {
                        Text(
                            stringResource(R.string.storage_allow), color = accent, fontWeight = FontWeight.SemiBold,
                            modifier = Modifier.padding(top = 8.dp).clickable {
                                Storage.accessIntent(context)?.let { runCatching { context.startActivity(it) } }
                            },
                        )
                    } else if (!Storage.isPublic) {
                        Text(stringResource(R.string.storage_restart), color = accent, fontSize = 13.sp, modifier = Modifier.padding(top = 4.dp))
                    }
                }
            }
            item { LinkedFoldersSection() }
            item {
                Row2(stringResource(R.string.rescan), rescanned?.let { stringResource(R.string.n_added, it) } ?: "") {
                    Engine.rescan { rescanned = it }
                }
            }

            // Même ordre que sur iPhone : partager, avis, nouveautés, icône, nom, mises à jour, à propos.
            item { Group(stringResource(R.string.about)) }
            item { Row2(stringResource(R.string.share_app), "") { shareApp(context, context.getString(R.string.share_app_text)) } }
            item { Row2(stringResource(R.string.send_feedback), "") { sendFeedback(context, "Cinevo") } }
            item {
                var rating by remember { mutableStateOf(false) }
                Row2(stringResource(R.string.rate_title), "") { rating = true }
                if (rating) RateAppDialog { rating = false }
            }
            item {
                var apps by remember { mutableStateOf(false) }
                Row2(stringResource(R.string.apps_title), "Music") { apps = true }
                if (apps) OtherAppDialog { apps = false }
            }
            item { com.faxel.app.update.ChangelogRow() }
            item { Row2(stringResource(R.string.settings_app_icon), "") { iconDialog = true } }
            item { com.faxel.app.update.AppNameRow() }
            item { com.faxel.app.update.UpdateSettingsRow() }
            item {
                Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                    Text(com.faxel.app.update.AppName.get(androidx.compose.ui.platform.LocalContext.current) + " " + com.faxel.app.update.Updater.currentVersion, color = Ink, fontSize = 16.sp)
                    Text(stringResource(R.string.by_author), color = Muted, fontSize = 13.sp)
                    Text("Python ${Engine.python} · yt-dlp ${Engine.ytdlp}", color = Muted, fontSize = 13.sp)
                    Text(
                        stringResource(R.string.js_engine) + " : " + stringResource(if (Engine.javascript) R.string.yes else R.string.no),
                        color = Muted, fontSize = 13.sp,
                    )
                }
            }
        }
    }
}

@Composable
private fun ProfileSection(onRemovePhoto: () -> Unit, onChoosePhoto: () -> Unit) {
    val photo = Prefs.profilePhoto.value
    // Calculé une fois par changement de bibliothèque (et non à chaque affichage des Réglages).
    val (count, duration, size) = remember(Engine.entries) {
        val audio = Engine.entries.filter { it.isAudio && it.exists }
        Triple(audio.size, audio.sumOf { it.duration ?: 0.0 }, audio.sumOf { it.filesize ?: 0.0 })
    }
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)
            .clip(RoundedCornerShape(18.dp)).background(Surface1),
    ) {
        Row(
            Modifier.fillMaxWidth().clickable(onClick = onChoosePhoto).padding(16.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.size(74.dp).clip(CircleShape).background(Surface2), contentAlignment = Alignment.Center) {
                if (photo.isNotBlank()) AsyncImage(photo, null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
                else Icon(Icons.Rounded.Person, null, tint = Muted, modifier = Modifier.size(42.dp))
                Icon(Icons.Rounded.AddAPhoto, null, tint = Ink, modifier = Modifier.align(Alignment.BottomEnd)
                    .clip(CircleShape).background(accent).padding(5.dp).size(20.dp))
            }
            Spacer(Modifier.size(14.dp))
            Column(Modifier.weight(1f)) {
                Text(Prefs.profileName.value, color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                Text(stringResource(R.string.profile_stats, count, formatTime(duration), formatSize(size)), color = Muted, fontSize = 12.sp)
            }
        }
        OutlinedTextField(
            value = Prefs.profileName.value,
            onValueChange = { Prefs.profileName.value = it.take(32) },
            singleLine = true,
            label = { Text(stringResource(R.string.profile_name)) },
            modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 4.dp),
        )
        // Taille du titre de l'accueil, comme sur iPhone.
        Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.home_title_size), color = Ink, fontSize = 15.sp, modifier = Modifier.weight(1f))
                Text("${Prefs.homeTitleSize.value.toInt()}", color = Muted, fontSize = 15.sp)
            }
            Slider(
                value = Prefs.homeTitleSize.value,
                onValueChange = { Prefs.homeTitleSize.value = it },
                valueRange = 10f..40f,
                steps = 29,
            )
            if (Prefs.homeTitleSize.value != 22f) {
                Text(
                    stringResource(R.string.home_title_size_reset), color = accent, fontSize = 14.sp,
                    modifier = Modifier.clickable { Prefs.homeTitleSize.value = 22f }.padding(vertical = 8.dp),
                )
            }
        }
        if (photo.isNotBlank()) {
            Text(
                stringResource(R.string.profile_remove_photo), color = Color(0xFFFF596C), fontSize = 14.sp,
                modifier = Modifier.fillMaxWidth().clickable(onClick = onRemovePhoto)
                    .padding(horizontal = 18.dp, vertical = 14.dp),
            )
        }
    }
}

@Composable
private fun Group(title: String) {
    Text(title.uppercase(), color = accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = 16.dp, top = 22.dp, bottom = 4.dp))
}

@Composable
private fun Row2(title: String, value: String, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = Ink, fontSize = 16.sp, modifier = Modifier.weight(1f))
        Text(value, color = Muted, fontSize = 15.sp)
        Spacer(Modifier.width(6.dp))
        Text("›", color = Muted, fontSize = 20.sp)
    }
}

@Composable
private fun Toggle(title: String, hint: String, value: Boolean, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().clickable { onChange(!value) }.padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = Ink, fontSize = 16.sp, modifier = Modifier.weight(1f))
        Spacer(Modifier.width(8.dp))
        Switch(value, onChange)
    }
}

@Composable
private fun Choice(title: String, options: List<Pair<String, Int>>, selected: String, onSelect: (String) -> Unit) {
    ChoiceText(title, options.map { it.first to stringResource(it.second) }, selected, onSelect)
}

@Composable
private fun ChoiceText(title: String, options: List<Pair<String, String>>, selected: String, onSelect: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val label = options.firstOrNull { it.first == selected }?.second ?: options.first().second
    Box {
        Row2(title, label) { open = true }
        DropdownMenu(open, onDismissRequest = { open = false }) {
            options.forEach { (key, text) ->
                DropdownMenuItem(text = { Text((if (key == selected) "✓ " else "") + text) }, onClick = { onSelect(key); open = false })
            }
        }
    }
}


/** Curseur de taille : titre, valeur affichée et remise à zéro. */
@Composable
fun SizeSlider(
    title: String,
    value: Float,
    range: ClosedFloatingPointRange<Float>,
    default: Float,
    label: (Float) -> String,
    onChange: (Float) -> Unit,
) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(title, color = Ink, fontSize = 15.sp, modifier = Modifier.weight(1f))
            Text(label(value), color = Ink.copy(alpha = 0.6f), fontSize = 15.sp)
        }
        Slider(value = value.coerceIn(range.start, range.endInclusive), onValueChange = onChange, valueRange = range)
        if (kotlin.math.abs(value - default) > 0.01f) {
            Text(
                stringResource(R.string.size_reset), color = MaterialTheme.colorScheme.primary, fontSize = 14.sp,
                modifier = Modifier.clickable { onChange(default) }.padding(vertical = 6.dp),
            )
        }
    }
}

/** Sources : dossiers du téléphone reliés à la bibliothèque (sans copie). */
@Composable
private fun LinkedFoldersSection() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val linkedText = stringResource(R.string.src_linked)
    val failedText = stringResource(R.string.src_failed)
    val needAccess = stringResource(R.string.src_need_access)
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { tree ->
        if (tree == null) return@rememberLauncherForActivityResult
        val path = com.faxel.app.data.LinkedFolders.pathFromTree(tree)
        if (path == null) {
            android.widget.Toast.makeText(context, failedText, android.widget.Toast.LENGTH_LONG).show()
            return@rememberLauncherForActivityResult
        }
        scope.launch {
            val count = com.faxel.app.data.LinkedFolders.link(path)
            Engine.refreshLibrary(force = true)
            val text = if (count < 0) failedText else linkedText.format(java.io.File(path).name, count)
            android.widget.Toast.makeText(context, text, android.widget.Toast.LENGTH_LONG).show()
        }
    }
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
        Text(stringResource(R.string.src_title), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        Text(stringResource(R.string.src_hint), color = Muted, fontSize = 13.sp)
        Row(Modifier.fillMaxWidth().padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(stringResource(R.string.src_phone_music), color = Ink, fontSize = 15.sp)
                if (com.faxel.app.data.LinkedFolders.phoneMusic) {
                    Text(stringResource(R.string.src_count, com.faxel.app.data.LinkedFolders.phoneCount), color = Muted, fontSize = 12.sp)
                }
            }
            androidx.compose.material3.Switch(
                checked = com.faxel.app.data.LinkedFolders.phoneMusic,
                onCheckedChange = { on ->
                    if (on && !Storage.hasFullAccess(context)) {
                        android.widget.Toast.makeText(context, needAccess, android.widget.Toast.LENGTH_LONG).show()
                        Storage.accessIntent(context)?.let { runCatching { context.startActivity(it) } }
                    } else {
                        scope.launch {
                            com.faxel.app.data.LinkedFolders.setPhoneMusic(on)
                            Engine.refreshLibrary(force = true)
                        }
                    }
                },
            )
        }
        com.faxel.app.data.LinkedFolders.folders.forEach { path ->
            Row(Modifier.fillMaxWidth().padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(java.io.File(path).name, color = Ink, fontSize = 15.sp, maxLines = 1)
                    Text(
                        stringResource(R.string.src_count, com.faxel.app.data.LinkedFolders.count(path)) + " · " + path,
                        color = Muted, fontSize = 12.sp, maxLines = 1,
                        overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                    )
                }
                TextButton(onClick = {
                    scope.launch {
                        com.faxel.app.data.LinkedFolders.unlink(path)
                        Engine.refreshLibrary(force = true)
                    }
                }) { Text(stringResource(R.string.src_unlink), color = Color(0xFFFF596C)) }
            }
        }
        Text(
            stringResource(R.string.src_link), color = accent, fontWeight = FontWeight.SemiBold,
            modifier = Modifier.padding(top = 10.dp).clickable {
                if (!Storage.hasFullAccess(context)) {
                    android.widget.Toast.makeText(context, needAccess, android.widget.Toast.LENGTH_LONG).show()
                    Storage.accessIntent(context)?.let { runCatching { context.startActivity(it) } }
                } else {
                    picker.launch(null)
                }
            },
        )
    }
}

/** Choix du thème bien visible, tout en haut des Réglages : Sombre, Clair ou Comme le téléphone. */
@Composable
fun ThemeQuickPicker(current: String, onChange: (String) -> Unit) {
    val options = listOf(
        "dark" to stringResource(R.string.theme_dark),
        "light" to stringResource(R.string.theme_light),
        "system" to stringResource(R.string.theme_system),
    )
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
        Text(stringResource(R.string.theme_title), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.height(8.dp))
        Row(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Surface2).padding(4.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            options.forEach { (key, label) ->
                val selected = current == key
                Box(
                    Modifier.weight(1f).clip(RoundedCornerShape(11.dp))
                        .background(if (selected) MaterialTheme.colorScheme.primary else Color.Transparent)
                        .clickable { onChange(key) }
                        .padding(vertical = 10.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(label, color = if (selected) Color.White else Ink, fontSize = 14.sp,
                        fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium, maxLines = 1)
                }
            }
        }
    }
}

private fun shareApp(context: android.content.Context, text: String) {
    val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
        type = "text/plain"
        putExtra(android.content.Intent.EXTRA_TEXT, text)
    }
    runCatching { context.startActivity(android.content.Intent.createChooser(send, null)) }
}

private fun sendFeedback(context: android.content.Context, app: String) {
    val mail = android.content.Intent(android.content.Intent.ACTION_SENDTO, android.net.Uri.parse("mailto:kwadioh@gmail.com?subject=" + android.net.Uri.encode(app)))
    runCatching { context.startActivity(mail) }
}
