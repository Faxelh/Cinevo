package com.faxel.app.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Help
import androidx.compose.material.icons.rounded.Autorenew
import androidx.compose.material.icons.rounded.Brush
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.CreateNewFolder
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.FormatSize
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.Language
import androidx.compose.material.icons.rounded.Palette
import androidx.compose.material.icons.rounded.PlayCircle
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Subtitles
import androidx.compose.material.icons.rounded.SystemUpdate
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.VerifiedUser
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.graphics.vector.ImageVector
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
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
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
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.ui.layout.ContentScale
import coil.compose.AsyncImage
import androidx.core.os.LocaleListCompat
import com.faxel.app.R
import com.faxel.app.data.Prefs
import com.faxel.app.engine.Engine
import com.faxel.app.engine.Storage
import org.json.JSONObject

private val languages = listOf(
    "" to R.string.lang_system, "fr" to R.string.lang_fr, "en" to R.string.lang_en,
    "es" to R.string.lang_es, "de" to R.string.lang_de, "ru" to R.string.lang_ru,
)

/** Pages des Réglages, de la plus utile à la plus rare (même rangement que sur iPhone). */
enum class SettingsPage(
    val title: Int,
    val icon: ImageVector,
    val color: Color,
    val parent: SettingsPage? = null,
    val detail: Int? = null,
) {
    Space(R.string.ms_title, Icons.Rounded.Person, Color(0xFF14B8A6), detail = R.string.ms_hint),
    AccountPro(R.string.pro_name, Icons.Rounded.Person, Color(0xFF14B8A6), Space),
    Profile(R.string.ms_edit, Icons.Rounded.Person, Color(0xFF14B8A6), Space),
    PlayHistory(R.string.ms_history, Icons.Rounded.Schedule, Color(0xFF14B8A6), Space),
    Reviews(R.string.ms_reviews, Icons.Rounded.Brush, Color(0xFF14B8A6), Space),
    Stats(R.string.ms_stats, Icons.Rounded.Tune, Color(0xFF14B8A6), Space),
    Discover(R.string.di_title, Icons.Rounded.Tune, Color(0xFF14B8A6), Space),
    MyTv(R.string.tv_title, Icons.Rounded.PlayCircle, Color(0xFFEF4444), Space),
    Club(R.string.club_title, Icons.Rounded.Star, Color(0xFFF59E0B), Space),
    Ideas(R.string.idea_title, Icons.Rounded.Tune, Color(0xFF14B8A6), Space),
    ShareCard(R.string.ms_card, Icons.Rounded.Person, Color(0xFF14B8A6), Space),
    Downloads(R.string.downloads, Icons.Rounded.Download, Color(0xFF14B8A6), detail = R.string.set_downloads_hint),
    DownloadsWhen(R.string.set_when, Icons.Rounded.Schedule, Color(0xFF6366F1), Downloads),
    Budget(R.string.bud_title, Icons.Rounded.Tune, Color(0xFFF97316), Downloads),
    DownloadsMore(R.string.set_more, Icons.Rounded.Tune, Color(0xFF8E8E93), Downloads),
    Playback(R.string.set_playback, Icons.Rounded.PlayCircle, Color(0xFFF97316), detail = R.string.set_playback_hint),
    PlayerLook(R.string.set_player_look, Icons.Rounded.Palette, Color(0xFFA855F7), Playback),
    PlayerAuto(R.string.st_auto_title, Icons.Rounded.Autorenew, Color(0xFF14B8A6), PlayerLook),
    Subtitles(R.string.set_subtitles, Icons.Rounded.Subtitles, Color(0xFF6366F1), detail = R.string.set_subtitles_hint),
    BrowserPage(R.string.tab_browser, Icons.Rounded.Language, Color(0xFF3B82F6), detail = R.string.set_browser_hint),
    Accounts(R.string.set_accounts, Icons.Rounded.VerifiedUser, Color(0xFF22C55E), BrowserPage),
    Look(R.string.set_look, Icons.Rounded.Brush, Color(0xFFA855F7), detail = R.string.set_look_hint),
    TextLook(R.string.set_text, Icons.Rounded.FormatSize, Color(0xFFEC4899), Look),
    HomeLook(R.string.tab_home, Icons.Rounded.Home, Color(0xFF3B82F6), Look),
    Files(R.string.set_files, Icons.Rounded.Folder, Color(0xFF0D9488), detail = R.string.set_files_hint),
    Devices(R.string.dev_title, Icons.Rounded.Autorenew, Color(0xFF3B82F6), detail = R.string.dev_detail),
    Suitcase(R.string.bag_title, Icons.Rounded.Folder, Color(0xFFF97316), detail = R.string.bag_detail),
    Near(R.string.near_title, Icons.Rounded.Language, Color(0xFF3B82F6), detail = R.string.near_detail),
    Trash(R.string.tr_title, Icons.Rounded.Delete, Color(0xFFEF4444), detail = R.string.tr_detail),
    Kids(R.string.kids_title, Icons.Rounded.Person, Color(0xFFEC4899), detail = R.string.kids_detail),
    BodyMassPage(R.string.imc_title, Icons.Rounded.Person, Color(0xFF22C55E), detail = R.string.imc_detail),
    Sources(R.string.src_title, Icons.Rounded.CreateNewFolder, Color(0xFFF97316), Files),
    Updates(R.string.upd_section, Icons.Rounded.SystemUpdate, Color(0xFF22C55E)),
    Help(R.string.set_help, Icons.AutoMirrored.Rounded.Help, Color(0xFFF97316), detail = R.string.set_help_hint),
    Faq(R.string.ms_faq, Icons.AutoMirrored.Rounded.Help, Color(0xFFF97316), Help),
    Checkup(R.string.chk_title, Icons.Rounded.VerifiedUser, Color(0xFF22C55E), Help, detail = R.string.chk_detail),
    Feedback(R.string.ms_feedback, Icons.AutoMirrored.Rounded.Help, Color(0xFFF97316), Help),
    About(R.string.ms_about, Icons.AutoMirrored.Rounded.Help, Color(0xFF8E8E93), Help),
    Legal(R.string.ab_legal, Icons.AutoMirrored.Rounded.Help, Color(0xFF8E8E93), About);

    /** « Navigateur › Comptes et connexions ». */
    @Composable
    fun trail(): String {
        val names = mutableListOf(stringResource(title))
        var page = parent
        while (page != null) {
            names.add(0, stringResource(page.title))
            page = page.parent
        }
        return names.joinToString(" › ")
    }

    companion object {
        /** Page principale : quatre groupes, du plus utilisé au plus rare. */
        val menu = listOf(
            R.string.set_group_daily to listOf(Downloads, Playback, Subtitles, BrowserPage),
            R.string.set_group_personal to listOf(Look),
            R.string.set_group_files to listOf(Files, Trash, Near, Suitcase, Devices, Kids),
            R.string.set_group_extras to listOf(BodyMassPage),
            R.string.set_group_app to listOf(Updates, Help),
        )

        /** Chaque réglage et la page où il se trouve (recherche). */
        val searchable = listOf(
            Profile to listOf(R.string.profile_name, R.string.ms_pseudo, R.string.ms_bio),
            Space to listOf(R.string.ms_keep),
            Downloads to listOf(R.string.default_type, R.string.default_quality, R.string.parallel, R.string.one_tap_share),
            DownloadsWhen to listOf(R.string.sch_wifi, R.string.sch_charge, R.string.sch_night),
            Budget to listOf(R.string.bud_cap, R.string.bud_used, R.string.bud_reset),
            DownloadsMore to listOf(R.string.audio_language, R.string.allow_av1, R.string.skip_duplicates, R.string.clean_titles, R.string.auto_retry),
            Playback to listOf(R.string.set_auto_next, R.string.recall_title, R.string.party_title, R.string.cv_title, R.string.fl_title, R.string.hf_title, R.string.auto_pip, R.string.floating_bubble, R.string.rt_daily),
            PlayerLook to listOf(
                R.string.player_background, R.string.dim_player_background, R.string.player_cover, R.string.hide_cover,
                R.string.visualizer, R.string.player_animations,
            ),
            Subtitles to listOf(R.string.auto_subtitles, R.string.subtitle_polish, R.string.v_word_follow, R.string.v_pause_after_cue, R.string.ss_title),
            BrowserPage to listOf(R.string.set_home_page, R.string.ask_download, R.string.search_engine),
            Accounts to listOf(R.string.browser_cookies, R.string.accounts_title),
            Look to listOf(R.string.theme_title, R.string.accent_color, R.string.language, R.string.settings_app_icon, R.string.appname_title),
            TextLook to listOf(R.string.font_title, R.string.text_size),
            HomeLook to listOf(R.string.home_title_size),
            Files to listOf(R.string.storage_folder, R.string.rescan, R.string.bk_save, R.string.bk_restore),
            Near to listOf(R.string.near_choose, R.string.near_receive),
            Trash to listOf(R.string.tr_keep, R.string.tr_empty_now),
            Kids to listOf(R.string.kids_videos, R.string.kids_make_code),
            Devices to listOf(R.string.dev_resume, R.string.dev_pair, R.string.dev_sync),
            Updates to listOf(R.string.upd_check),
            Checkup to listOf(R.string.chk_copies),
            Help to listOf(R.string.changelog_title, R.string.share_app, R.string.apps_title),
        )
    }
}

/** Page ouverte dans les Réglages : gardée quand le thème ou la langue change (l'écran est alors reconstruit). */
object SettingsNav {
    var pages by mutableStateOf(listOf<SettingsPage>())
    fun open(page: SettingsPage) { pages = pages + page }
    fun back() {
        pages = pages.dropLast(1)
        if (pages.isEmpty() && TabReturn.settings != null) {
            TabReturn.request = TabReturn.settings
            TabReturn.settings = null
        }
    }
    fun home() { pages = emptyList(); TabReturn.settings = null }
}

/** `active` : faux quand un autre écran (lecteur, recherche) est ouvert par-dessus. */
@Composable
fun SettingsScreen(active: Boolean = true) {
    BackHandler(enabled = active && SettingsNav.pages.isNotEmpty()) { SettingsNav.back() }
    val holder = rememberSaveableStateHolder()
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        AnimatedContent(
            SettingsNav.pages,
            transitionSpec = {
                val forward = targetState.size >= initialState.size
                (slideInHorizontally(tween(220)) { if (forward) it / 4 else -it / 4 } + fadeIn(tween(180))) togetherWith
                    (slideOutHorizontally(tween(220)) { if (forward) -it / 6 else it / 6 } + fadeOut(tween(140)))
            },
            label = "reglages",
        ) { pages ->
            val page = pages.lastOrNull()
            // Chaque page garde sa position de défilement quand on y revient.
            holder.SaveableStateProvider(pages.joinToString("/") { it.name }.ifEmpty { "accueil" }) {
                LazyColumn(Modifier.fillMaxSize().widthIn(max = 720.dp), contentPadding = PaddingValues(bottom = 110.dp)) {
                    if (page == null) settingsHome() else {
                        item(key = "titre") { PageTitle(stringResource(page.title)) }
                        item(key = "contenu") { PageContent(page) }
                    }
                }
            }
        }
    }
}

/** Page principale : recherche, profil, puis les catégories. */
private fun LazyListScope.settingsHome() {
    item(key = "titre") { ScreenTitle(stringResource(R.string.tab_settings)) }
    item(key = "tout") {
        var search by rememberSaveable { mutableStateOf("") }
        val query = search.trim()
        Column {
            OutlinedTextField(
                search, { search = it }, singleLine = true, shape = CircleShape,
                placeholder = { Text(stringResource(R.string.set_search)) },
                leadingIcon = { Icon(Icons.Rounded.Search, null) },
                trailingIcon = {
                    if (search.isNotEmpty()) {
                        Icon(Icons.Rounded.Close, stringResource(R.string.close), Modifier.clip(CircleShape).clickable { search = "" }.padding(8.dp))
                    }
                },
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
            )
            if (query.isEmpty()) {
                SettingsCard { ProfileCard() }
                SettingsPage.menu.forEach { (title, pages) ->
                    Group(stringResource(title))
                    SettingsCard { pages.forEach { PageRow(it) } }
                }
            } else {
                SearchResults(query)
            }
        }
    }
}

/** Chaque réglage trouvé mène à sa page, avec le chemin affiché. */
@Composable
private fun SearchResults(query: String) {
    val context = LocalContext.current
    val found = SettingsPage.searchable.flatMap { (page, titles) -> titles.map { it to page } }
        .filter { (title, _) -> matches(context.getString(title), query) }
    val pages = SettingsPage.entries.filter { page ->
        matches(context.getString(page.title), query) || page.detail?.let { matches(context.getString(it), query) } == true
    }
    SettingsCard {
        found.forEach { (title, page) -> PageRow(page, stringResource(title), page.trail()) }
        pages.forEach { page -> PageRow(page, stringResource(page.title), page.trail()) }
        if (found.isEmpty() && pages.isEmpty()) {
            Text(stringResource(R.string.no_results), color = Muted, modifier = Modifier.padding(16.dp))
        }
    }
}

/** Sans tenir compte des accents ni des majuscules. */
private fun matches(text: String, query: String): Boolean {
    fun plain(value: String) = java.text.Normalizer.normalize(value, java.text.Normalizer.Form.NFD).filter { it.category != CharCategory.NON_SPACING_MARK }
    return plain(text).contains(plain(query), ignoreCase = true)
}

@Composable
private fun PageTitle(text: String) {
    Row(
        Modifier.fillMaxWidth().statusBarsPadding().padding(start = 4.dp, end = 16.dp, top = 8.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            Icons.AutoMirrored.Rounded.ArrowBack, stringResource(R.string.set_back), tint = Ink,
            modifier = Modifier.clip(CircleShape).clickable { SettingsNav.back() }.padding(12.dp),
        )
        Text(text, color = Ink, fontSize = 22.sp, fontWeight = FontWeight.Bold)
    }
}

/** Groupe de lignes dans une carte arrondie. */
@Composable
fun SettingsCard(content: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 5.dp).clip(RoundedCornerShape(18.dp)).background(Surface1)) { content() }
}

/** Ligne qui mène à une page. */
@Composable
private fun PageRow(page: SettingsPage, title: String = stringResource(page.title), detail: String? = page.detail?.let { stringResource(it) }) {
    Row(
        Modifier.fillMaxWidth().clickable { SettingsNav.open(page) }.padding(horizontal = 14.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(34.dp).clip(RoundedCornerShape(9.dp)).background(page.color), contentAlignment = Alignment.Center) {
            Icon(page.icon, null, tint = Color.White, modifier = Modifier.size(20.dp))
        }
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = Ink, fontSize = 16.sp)
            if (detail != null) Text(detail, color = Muted, fontSize = 12.5.sp, lineHeight = 16.sp)
        }
        if (page == SettingsPage.Updates) {
            if (com.faxel.app.update.Updater.available != null) {
                Spacer(Modifier.size(9.dp).clip(CircleShape).background(Color(0xFFE5484D)))
                Spacer(Modifier.width(8.dp))
            }
            Text(com.faxel.app.update.Updater.currentVersion, color = Muted, fontSize = 14.sp)
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = Muted, modifier = Modifier.size(22.dp))
    }
}

/** Carte du profil, qui mène à « Mon espace ». */
@Composable
private fun ProfileCard() {
    Row(
        Modifier.fillMaxWidth().clickable { SettingsNav.open(SettingsPage.Space) }.padding(14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            SpaceHeader(60.dp)
            Text(profileStats(), color = Muted, fontSize = 12.sp, modifier = Modifier.padding(top = 9.dp))
            Text(stringResource(R.string.ms_hint), color = accent, fontSize = 13.sp, fontWeight = FontWeight.Medium)
        }
        Icon(Icons.Rounded.ChevronRight, null, tint = Muted, modifier = Modifier.size(22.dp))
    }
}

@Composable
fun ProfilePhoto(size: androidx.compose.ui.unit.Dp) {
    val photo = Prefs.profilePhoto.value
    Box(Modifier.size(size).clip(CircleShape).background(Surface2), contentAlignment = Alignment.Center) {
        if (photo.isNotBlank()) AsyncImage(photo, null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        else Icon(Icons.Rounded.Person, null, tint = Muted, modifier = Modifier.size(size * 0.56f))
    }
}

/** Calculé une fois par changement de bibliothèque (et non à chaque affichage des Réglages). */
@Composable
private fun profileStats(): String {
    val (count, duration, size) = remember(Engine.entries) {
        val audio = Engine.entries.filter { it.isAudio && it.exists }
        Triple(audio.size, audio.sumOf { it.duration ?: 0.0 }, audio.sumOf { it.filesize ?: 0.0 })
    }
    return stringResource(R.string.profile_stats, count, formatTime(duration), formatSize(size))
}

/** Contenu d'une page. */
@Composable
private fun PageContent(page: SettingsPage) {
    Column {
        when (page) {
            SettingsPage.Space -> MySpacePage()
            SettingsPage.AccountPro -> AccountPage()
            SettingsPage.Profile -> ProfilePage()
            SettingsPage.PlayHistory -> PlayHistoryPage()
            SettingsPage.Reviews -> ReviewsPage()
            SettingsPage.Stats -> StatsPage()
            SettingsPage.Discover -> DiscoveriesPage()
            SettingsPage.Ideas -> IdeasPage()
            SettingsPage.MyTv -> IdeasPage(tv = true)
            SettingsPage.Club -> IdeasPage(club = true)
            SettingsPage.ShareCard -> ShareCardPage()
            SettingsPage.Faq -> FaqPage()
            SettingsPage.Feedback -> FeedbackPage()
            SettingsPage.About -> AboutPage()
            SettingsPage.Legal -> LegalPage()
            SettingsPage.Downloads -> DownloadsPage()
            SettingsPage.DownloadsWhen -> SettingsCard {
                Toggle(stringResource(R.string.sch_wifi), "", Prefs.downloadWifiOnly.value) { Prefs.downloadWifiOnly.value = it }
                Toggle(stringResource(R.string.sch_charge), "", Prefs.downloadChargeOnly.value) { Prefs.downloadChargeOnly.value = it }
                Toggle(stringResource(R.string.sch_night), "", Prefs.downloadNightOnly.value) { Prefs.downloadNightOnly.value = it }
            }
            SettingsPage.Budget -> BudgetPage()
            SettingsPage.BodyMassPage -> BodyMassContent()
            SettingsPage.Checkup -> CheckupContent()
            SettingsPage.DownloadsMore -> DownloadsMorePage()
            SettingsPage.Playback -> PlaybackPage()
            SettingsPage.PlayerLook -> PlayerLookPage()
            // Changement automatique (manuel, à chaque morceau, toutes les 10 s, 30 s, 1 min, 5 min).
            SettingsPage.PlayerAuto -> SettingsCard {
                val intervals = autoIntervalLabels.map { (value, label) -> value to stringResource(label) }
                ChoiceText(stringResource(R.string.st_auto_cover), intervals, Prefs.autoCover.value) { Prefs.autoCover.value = it }
                ChoiceText(stringResource(R.string.st_auto_visualizer), intervals, Prefs.autoVisualizer.value) { Prefs.autoVisualizer.value = it }
                ChoiceText(stringResource(R.string.st_auto_background), intervals, Prefs.autoBackground.value) { Prefs.autoBackground.value = it }
            }
            SettingsPage.Subtitles -> SettingsCard {
                Toggle(stringResource(R.string.auto_subtitles), stringResource(R.string.auto_subtitles_hint), Prefs.autoSubtitles.value) { Prefs.autoSubtitles.value = it }
                Toggle(stringResource(R.string.subtitle_polish), stringResource(R.string.subtitle_polish_hint), Prefs.subtitlePolish.value) { Prefs.subtitlePolish.value = it }
                Toggle(stringResource(R.string.v_word_follow), stringResource(R.string.v_word_follow_hint), Prefs.subtitleWordFollow.value) { Prefs.subtitleWordFollow.value = it }
                Toggle(stringResource(R.string.v_pause_after_cue), "", Prefs.pauseAfterCue.value) { Prefs.pauseAfterCue.value = it }
                // Styles tout faits, police, fond, contour, position.
                var styling by remember { mutableStateOf(false) }
                Row2(stringResource(R.string.ss_title), "") { styling = true }
                if (styling) SubtitleStyleDialog { styling = false }
            }
            SettingsPage.BrowserPage -> {
                SettingsCard {
                    ChoiceText(
                        stringResource(R.string.set_home_page), listOf("" to stringResource(R.string.set_home_sites)) + sites.map { it.url to it.name },
                        Prefs.homePage.value,
                    ) { Prefs.homePage.value = it }
                    Toggle(stringResource(R.string.ask_download), stringResource(R.string.ask_download_hint), Prefs.askDownload.value) { Prefs.askDownload.value = it }
                    ChoiceText(
                        stringResource(R.string.search_engine),
                        listOf("google" to "Google", "duckduckgo" to "DuckDuckGo", "bing" to "Bing", "youtube" to "YouTube"),
                        Prefs.searchEngine.value,
                    ) { Prefs.searchEngine.value = it }
                }
                SettingsCard { PageRow(SettingsPage.Accounts) }
            }
            SettingsPage.Accounts -> SettingsCard {
                Toggle(stringResource(R.string.browser_cookies), stringResource(R.string.browser_cookies_hint), Engine.settings.optBoolean("use_browser_cookies", false)) {
                    Engine.setSetting("use_browser_cookies", it)
                }
                ConnectedAccountsRow()
            }
            SettingsPage.Look -> LookPage()
            SettingsPage.TextLook -> TextPage()
            SettingsPage.HomeLook -> SettingsCard {
                var editing by remember { mutableStateOf(false) }
                if (editing) HomeToolsEditor { editing = false }
                Text(stringResource(R.string.home_edit), color = accent, fontSize = 16.sp,
                    modifier = Modifier.fillMaxWidth().clickable { editing = true }.padding(16.dp))
                // Taille du titre de l'accueil, comme sur iPhone.
                SizeSlider(stringResource(R.string.home_title_size), Prefs.homeTitleSize.value, 10f..40f, 22f, { "${it.toInt()}" }) {
                    Prefs.homeTitleSize.value = it.roundToInt().toFloat()
                }
                val context = LocalContext.current
                Toggle(stringResource(R.string.season_setting), stringResource(R.string.season_setting_hint), SeasonCenter.enabled) {
                    SeasonCenter.change(context, it)
                }
            }
            SettingsPage.Files -> FilesPage()
            SettingsPage.Devices -> DevicesPage()
            SettingsPage.Kids -> SettingsCard { KidsSetup() }
            SettingsPage.Near -> SettingsCard { NearSetup() }
            SettingsPage.Trash -> SettingsCard { TrashSetup() }
            SettingsPage.Suitcase -> SettingsCard { SuitcaseSetup() }
            SettingsPage.Sources -> SettingsCard { LinkedFoldersSection() }
            SettingsPage.Updates -> {
                SettingsCard {
                    com.faxel.app.update.UpdateSettingsRow()
                    com.faxel.app.update.ChangelogRow()
                }
                EngineUpdateCard()
            }
            SettingsPage.Help -> HelpPage()
        }
    }
}

/** Le moteur de téléchargement se met à jour tout seul, chaque jour, sans réinstaller l'app. */
@Composable
private fun EngineUpdateCard() {
    var checking by remember { mutableStateOf(false) }
    var state by remember { mutableStateOf<JSONObject?>(null) }
    LaunchedEffect(Unit) { state = Engine.call("engine_update") }
    SettingsCard {
        Text(
            stringResource(R.string.eng_title) + " · yt-dlp " + Engine.ytdlp, color = Muted, fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp),
        )
        Toggle(stringResource(R.string.eng_auto), stringResource(R.string.eng_hint, FaxelApps.ME), Engine.settings.optBoolean("engine_auto", true)) {
            Engine.setSetting("engine_auto", it)
        }
        val waiting = state?.optString("waiting").orEmpty().takeIf { it.isNotEmpty() && it != "null" }
        val line = when {
            checking -> "…"
            waiting != null -> stringResource(R.string.eng_waiting, waiting)
            state?.optString("message") == "ok" -> stringResource(R.string.eng_ok)
            state?.optString("message") == "erreur" -> stringResource(R.string.eng_error)
            else -> ""
        }
        Column(
            Modifier.fillMaxWidth().clickable(enabled = !checking) {
                checking = true
                Engine.fire("engine_update", JSONObject().put("check", true)) {
                    state = it
                    checking = false
                }
            }.padding(horizontal = 16.dp, vertical = 12.dp),
        ) {
            Text(stringResource(R.string.eng_check), color = accent, fontSize = 16.sp)
            if (line.isNotEmpty()) Text(line, color = Muted, fontSize = 13.sp)
        }
    }
}

@Composable
private fun ProfilePage() {
    ProfileSection()
    PublishProfile()
}

@Composable
private fun DownloadsPage() {
    SettingsCard {
        Choice(stringResource(R.string.default_type), listOf("video" to R.string.video, "audio" to R.string.audio), Prefs.defaultMedia.value) {
            Prefs.defaultMedia.value = it
            DownloadModel.media = it
        }
        val qualities = listOf(BEST, "4320p", "2160p", "1440p", "1080p", "720p", "480p", "360p")
        ChoiceText(stringResource(R.string.default_quality), qualities.map { it to (if (it == BEST) stringResource(R.string.best) else it) }, Prefs.defaultQuality.value) {
            Prefs.defaultQuality.value = it
            DownloadModel.quality = it
        }
        Toggle(stringResource(R.string.fmt_ask), stringResource(R.string.fmt_ask_hint), Prefs.askFormat.value) { Prefs.askFormat.value = it }
        val max = Engine.settings.optInt("max_parallel", 2)
        ChoiceText(stringResource(R.string.parallel), (1..8).map { "$it" to "$it" }, "$max") { Engine.setSetting("max_parallel", it.toInt()) }
        Toggle(stringResource(R.string.one_tap_share), stringResource(R.string.one_tap_share_hint), Prefs.oneTapShare.value) { Prefs.oneTapShare.value = it }
    }
    SettingsCard {
        PageRow(SettingsPage.DownloadsWhen)
        PageRow(SettingsPage.Budget)
        PageRow(SettingsPage.DownloadsMore)
    }
}

/** Mes appareils : association par code, et « Reprise partout ». */
@Composable
private fun DevicesPage() {
    val link = com.faxel.app.data.DeviceLink
    val context = LocalContext.current
    var name by remember { mutableStateOf<String?>(null) }
    var typed by remember { mutableStateOf("") }
    var message by remember { mutableStateOf("") }
    // Le code s'efface dès que l'autre appareil l'a utilisé.
    LaunchedEffect(Unit) {
        while (true) {
            link.refresh()
            kotlinx.coroutines.delay(2_000)
        }
    }
    DisposableEffect(Unit) { onDispose { if (link.code.isNotEmpty()) link.hideCode() } }
    SettingsCard {
        Toggle(stringResource(R.string.dev_resume), stringResource(R.string.dev_resume_hint), link.isOn) { link.set(on = it) }
        if (link.isOn) {
            OutlinedTextField(
                value = name ?: link.name,
                onValueChange = {
                    name = it.take(40)
                    if (it.isNotBlank()) link.set(name = it.take(40))
                },
                singleLine = true,
                label = { Text(stringResource(R.string.dev_name)) },
                modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 6.dp),
            )
        }
    }
    if (!link.isOn) return
    SettingsCard {
        if (link.peers.isEmpty()) Text(stringResource(R.string.dev_none), color = Muted, modifier = Modifier.padding(16.dp))
        link.peers.forEach { peer -> Row2(peer.name, stringResource(R.string.dev_forget)) { link.forget(peer) } }
        if (link.peers.isNotEmpty()) {
            Row2(stringResource(R.string.dev_sync), "") {
                link.sync { message = context.getString(if (it > 0) R.string.dev_synced else R.string.dev_nobody) }
            }
        }
    }
    SettingsCard {
        if (link.code.isEmpty()) {
            Row2(stringResource(R.string.dev_show), "") { message = ""; link.showCode() }
        } else {
            Column(Modifier.fillMaxWidth().padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(link.code, color = Ink, fontSize = 22.sp, fontWeight = FontWeight.Bold, fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace, maxLines = 1)
                Text(stringResource(R.string.dev_code_hint, maxOf(1, (link.codeLeft + 59) / 60)), color = Muted, fontSize = 13.sp)
            }
        }
        OutlinedTextField(
            value = typed,
            // Les tirets s'affichent tout seuls, tous les quatre signes.
            onValueChange = { text -> typed = text.uppercase().filter { it.isLetterOrDigit() }.take(16) },
            singleLine = true,
            visualTransformation = CodeDashes,
            label = { Text(stringResource(R.string.dev_other_code)) },
            modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 6.dp),
        )
        if (typed.length == 16 && !link.busy) {
            Row2(stringResource(R.string.dev_join), "") {
                message = ""
                link.join(typed) { found, bad ->
                    message = when {
                        found != null -> context.getString(R.string.dev_joined, found)
                        bad -> context.getString(R.string.dev_bad)
                        else -> context.getString(R.string.dev_missing)
                    }
                    if (found != null) typed = ""
                }
            }
        }
        if (link.busy) Text("…", color = Muted, modifier = Modifier.padding(16.dp))
        if (message.isNotEmpty()) Text(message, color = Ink, fontSize = 14.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
        Text(stringResource(R.string.dev_safety), color = Muted, fontSize = 12.5.sp, lineHeight = 17.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp))
    }
}

/** « ABCDEFGH » s'affiche « ABCD-EFGH » : le curseur reste au bon endroit. */
internal object CodeDashes : androidx.compose.ui.text.input.VisualTransformation {
    override fun filter(text: androidx.compose.ui.text.AnnotatedString): androidx.compose.ui.text.input.TransformedText {
        val shown = text.text.chunked(4).joinToString("-")
        return androidx.compose.ui.text.input.TransformedText(androidx.compose.ui.text.AnnotatedString(shown), object : androidx.compose.ui.text.input.OffsetMapping {
            override fun originalToTransformed(offset: Int) = (offset + if (offset > 0) (offset - 1) / 4 else 0).coerceIn(0, shown.length)
            override fun transformedToOriginal(offset: Int) = (offset - offset / 5).coerceIn(0, text.length)
        })
    }
}

/** « Mains libres » : accord du micro, puis langue téléchargée une fois (reconnaissance sans Internet ensuite). */
@Composable
private fun HandsFreeRow() {
    val context = LocalContext.current
    val hands = com.faxel.app.playback.HandsFree
    val vosk = com.faxel.app.data.VoskEngine
    var note by remember { mutableStateOf("") }
    var progress by remember { mutableStateOf<Float?>(null) }
    fun turnOn() {
        if (vosk.ready(context, hands.language)) {
            Prefs.handsFree.value = true
            return
        }
        progress = 0f
        val main = android.os.Handler(android.os.Looper.getMainLooper())
        Thread {
            val problem = vosk.download(context, hands.language) { value -> main.post { progress = value } }
            main.post {
                progress = null
                note = problem.orEmpty()
                Prefs.handsFree.value = problem == null
            }
        }.start()
    }
    val permission = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) turnOn() else note = context.getString(R.string.recx_mic_denied)
    }
    val examples = com.faxel.app.data.VoiceOrders.phrases(hands.language).take(8).joinToString(", ") { "« $it »" }
    val size = if (vosk.ready(context, hands.language)) "" else "\n" + stringResource(R.string.hf_download, vosk.sizeMb(hands.language))
    Toggle(stringResource(R.string.hf_title), stringResource(R.string.hf_hint, examples) + size, Prefs.handsFree.value) { on ->
        note = ""
        if (!on) {
            Prefs.handsFree.value = false
            hands.stop()
        } else if (hands.allowed(context)) turnOn() else permission.launch(android.Manifest.permission.RECORD_AUDIO)
    }
    progress?.let { Text("${(it * 100).toInt()} %", color = Muted, modifier = Modifier.padding(horizontal = 16.dp)) }
    if (note.isNotEmpty()) Text(note, color = Color(0xFFF97316), fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp))
}

/** Budget Internet : le total est tenu par le moteur (budget.py), le même sur les trois systèmes. */
@Composable
private fun BudgetPage() {
    var state by remember { mutableStateOf<JSONObject?>(null) }
    fun send(values: JSONObject) = Engine.fire("budget", values) { if (it.has("used")) state = it }
    // Le total avance pendant un téléchargement.
    LaunchedEffect(Unit) {
        while (true) {
            send(JSONObject())
            kotlinx.coroutines.delay(3_000)
        }
    }
    val now = state ?: return
    val used = now.optDouble("used", 0.0)
    val limit = now.optDouble("limit", 0.0)
    val on = now.optBoolean("on")
    SettingsCard {
        Row2(stringResource(R.string.bud_used), (if (used > 0) formatSize(used) else "0") + if (on && limit > 0) " / " + formatSize(limit) else "") {}
        if (on && limit > 0) {
            androidx.compose.material3.LinearProgressIndicator(
                progress = { (used / limit).toFloat().coerceIn(0f, 1f) },
                color = if (used >= limit) Color(0xFFEF4444) else if (used >= limit * 0.8) Color(0xFFF97316) else androidx.compose.material3.MaterialTheme.colorScheme.primary,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
            )
        }
        Text(
            stringResource(if (now.optBoolean("metered")) R.string.bud_metered else R.string.bud_free) + "\n" + stringResource(R.string.bud_scope),
            color = Muted, fontSize = 12.5.sp, lineHeight = 17.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp),
        )
    }
    SettingsCard {
        val mega = 1_048_576.0
        Toggle(stringResource(R.string.bud_cap), stringResource(R.string.bud_cap_hint), on) {
            send(JSONObject().put("on", it).put("limit", if (limit > 0) limit else 2048 * mega))
        }
        if (on) {
            val choices = listOf(250, 500, 1024, 2048, 3072, 5120, 10_240, 20_480, 51_200).map { it * mega }
            ChoiceText(stringResource(R.string.bud_limit), choices.map { "%.0f".format(java.util.Locale.US, it) to formatSize(it) }, "%.0f".format(java.util.Locale.US, limit)) {
                send(JSONObject().put("limit", it.toDouble()))
            }
        }
        if (now.optBoolean("reached")) {
            Text(stringResource(R.string.bud_reached), color = Color(0xFFF97316), fontSize = 13.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
            Row2(stringResource(R.string.bud_allow), "") { send(JSONObject().put("allow", true)) }
        } else if (now.optBoolean("allowed")) {
            Row2(stringResource(R.string.bud_apply), "") { send(JSONObject().put("allow", false)) }
        }
        if (used > 0) Row2(stringResource(R.string.bud_reset), "") { send(JSONObject().put("reset", true)) }
    }
}

@Composable
private fun DownloadsMorePage() {
    val engine = Engine.settings
    SettingsCard {
        // Langue du son quand le site en propose plusieurs (traductions Meta AI de Facebook…).
        ChoiceText(
            stringResource(R.string.audio_language),
            listOf("original" to stringResource(R.string.audio_language_original)) +
                listOf("fr", "en", "es", "pt", "de", "it", "ar").map { code ->
                    code to java.util.Locale(code).getDisplayLanguage(java.util.Locale.getDefault()).replaceFirstChar { it.titlecase() }
                },
            engine.optString("audio_language", "original"),
        ) { Engine.setSetting("audio_language", it) }
        Toggle(stringResource(R.string.allow_av1), stringResource(R.string.allow_av1_hint), engine.optBoolean("allow_av1", false)) { Engine.setSetting("allow_av1", it) }
    }
    SettingsCard {
        Toggle(stringResource(R.string.skip_duplicates), "", engine.optBoolean("skip_duplicates", true)) { Engine.setSetting("skip_duplicates", it) }
        Toggle(stringResource(R.string.clean_titles), "", engine.optBoolean("clean_titles", true)) { Engine.setSetting("clean_titles", it) }
        Toggle(stringResource(R.string.auto_retry), "", engine.optBoolean("auto_retry", true)) { Engine.setSetting("auto_retry", it) }
    }
}

@Composable
private fun PlaybackPage() {
    val context = LocalContext.current
    SettingsCard {
        ChoiceText(
            stringResource(R.string.player_default),
            listOf("cinevo" to "Cinevo", "system" to stringResource(R.string.player_system), "vlc" to "VLC"), Prefs.videoPlayer.value,
        ) { Prefs.videoPlayer.value = it }
        if (Prefs.videoPlayer.value != "cinevo") {
            Text(stringResource(R.string.player_note), fontSize = 12.sp, lineHeight = 16.sp, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
        }
        Toggle(stringResource(R.string.set_auto_next), stringResource(R.string.set_auto_next_hint), Prefs.autoNextVideo.value) { Prefs.autoNextVideo.value = it }
        Toggle(stringResource(R.string.recall_title), stringResource(R.string.recall_hint), Prefs.recallOffer.value) { Prefs.recallOffer.value = it }
        if (com.faxel.app.playback.VideoState.clearVoicePossible) {
            Toggle(stringResource(R.string.cv_title), stringResource(R.string.cv_hint), Prefs.clearVoice.value) {
                Prefs.clearVoice.value = it
                com.faxel.app.playback.VideoState.applyClearVoice()
            }
        }
        HandsFreeRow()
        Toggle(stringResource(R.string.fl_title), stringResource(R.string.fl_hint), Prefs.flashAlert.value) { Prefs.flashAlert.value = it }
        Toggle(stringResource(R.string.party_title), stringResource(R.string.party_setting), Prefs.watchParty.value) { Prefs.watchParty.value = it }
        Toggle(stringResource(R.string.auto_pip), "", Prefs.autoPip.value) { Prefs.autoPip.value = it }
        Toggle(stringResource(R.string.floating_bubble), stringResource(R.string.floating_bubble_hint), Prefs.floatingBubble.value) { on ->
            Prefs.floatingBubble.value = on
            if (on && !com.faxel.app.playback.FloatingBubble.allowed(context)) {
                com.faxel.app.playback.FloatingBubble.askPermission(context)
            }
        }
        // Sonnerie du jour : un favori différent chaque jour.
        var daily by remember { mutableStateOf(DailyRingtone.enabled(context)) }
        Toggle(stringResource(R.string.rt_daily), stringResource(R.string.rt_daily_hint), daily) { on ->
            daily = on
            DailyRingtone.setEnabled(context, on)
            if (on && !RingtoneMaker.canSet(context)) RingtoneMaker.askPermission(context)
        }
    }
    SettingsCard {
        PageRow(SettingsPage.PlayerLook)
        PageRow(SettingsPage.Subtitles)
    }
}

@Composable
private fun PlayerLookPage() {
    val context = LocalContext.current
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) {
            runCatching { context.contentResolver.takePersistableUriPermission(uri, android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION) }
            Prefs.playerBackgroundPhoto.value = uri.toString()
            Prefs.playerBackground.value = "photo"
        }
    }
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
                    picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                }) { Text(stringResource(R.string.photo_change)) }
            },
        )
    }
    SettingsCard {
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
                else picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
            } else Prefs.playerBackground.value = value
        }
        Toggle(stringResource(R.string.dim_player_background), "", Prefs.dimPlayerBackground.value) { Prefs.dimPlayerBackground.value = it }
    }
    SettingsCard {
        ChoiceText(
            stringResource(R.string.player_cover),
            listOf("cassette" to stringResource(R.string.cover_cassette), "vinyl" to stringResource(R.string.cover_vinyl), "square" to stringResource(R.string.cover_square)) +
                extraCoverLabels.map { (id, label) -> id to stringResource(label) },
            Prefs.playerCover.value,
        ) { Prefs.playerCover.value = it }
        Toggle(stringResource(R.string.hide_cover), stringResource(R.string.hide_cover_hint), Prefs.hideCover.value) { Prefs.hideCover.value = it }
        ChoiceText(
            stringResource(R.string.visualizer),
            listOf("bars" to stringResource(R.string.visualizer_bars), "wave" to stringResource(R.string.visualizer_wave)) +
                extraVisualizerLabels.map { (id, label) -> id to stringResource(label) } +
                listOf("none" to stringResource(R.string.visualizer_none)),
            Prefs.visualizerStyle.value,
        ) { Prefs.visualizerStyle.value = it }
        Toggle(stringResource(R.string.player_animations), "", Prefs.playerAnimations.value) { Prefs.playerAnimations.value = it }
    }
    SettingsCard { PageRow(SettingsPage.PlayerAuto) }
}

@Composable
private fun LookPage() {
    val lang = AppCompatDelegate.getApplicationLocales().toLanguageTags().substringBefore('-')
    var iconDialog by remember { mutableStateOf(false) }
    if (iconDialog) AppIconDialog { iconDialog = false }
    SettingsCard {
        ThemeQuickPicker(Prefs.theme.value) { Prefs.theme.value = it }
        Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
            Text(stringResource(R.string.accent_color), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.size(10.dp))
            LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                items(Prefs.accents) { hex ->
                    val selected = Prefs.accent.value.equals(hex, true)
                    Box(
                        Modifier.size(36.dp).clip(CircleShape).background(colorFromHex(hex))
                            .border(if (selected) 3.dp else 0.dp, if (selected) Ink else Color.Transparent, CircleShape)
                            .clickable { Prefs.accent.value = hex },
                    )
                }
            }
        }
    }
    SettingsCard {
        PageRow(SettingsPage.TextLook)
        PageRow(SettingsPage.HomeLook)
        Row2(stringResource(R.string.settings_app_icon), "") { iconDialog = true }
        com.faxel.app.update.AppNameRow()
    }
    SettingsCard {
        Choice(stringResource(R.string.language), languages, lang) { tag ->
            AppCompatDelegate.setApplicationLocales(
                if (tag.isEmpty()) LocaleListCompat.getEmptyLocaleList() else LocaleListCompat.forLanguageTags(tag),
            )
            Engine.setLanguage(tag)
        }
    }
}

@Composable
private fun TextPage() {
    SettingsCard {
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
        SizeSlider(stringResource(R.string.text_size), Prefs.textScale.value, 0.85f..1.25f, 1f, { "${(it * 100).toInt()} %" }) {
            Prefs.textScale.value = (it * 20).roundToInt() / 20f
        }
    }
}

@Composable
private fun FilesPage() {
    val context = LocalContext.current
    var rescanned by remember { mutableStateOf<Int?>(null) }
    SettingsCard {
        val full = Storage.hasFullAccess(context)
        Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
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
        Row2(stringResource(R.string.rescan), rescanned?.let { stringResource(R.string.n_added, it) } ?: "") {
            Engine.rescan { rescanned = it }
        }
    }
    SettingsCard { PageRow(SettingsPage.Sources) }
    BackupCard()
}

/** Sauvegarde : liste de la bibliothèque, playlists et réglages de téléchargement (comme sur iPhone). */
@Composable
private fun BackupCard() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val saved = stringResource(R.string.bk_saved)
    val failed = stringResource(R.string.bk_failed)
    val restored = stringResource(R.string.bk_restored)
    val none = stringResource(R.string.bk_none)
    var asking by remember { mutableStateOf(false) }
    fun run(op: String, good: String, bad: String) = scope.launch {
        val ok = Engine.call(op).optBoolean("ok")
        if (ok && op == "restore") {
            Engine.loadSettings()
            Engine.refreshLibrary(force = true)
        }
        android.widget.Toast.makeText(context, if (ok) good else bad, android.widget.Toast.LENGTH_LONG).show()
    }
    if (asking) {
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { asking = false },
            title = { Text(stringResource(R.string.bk_restore_ask)) },
            text = { Text(stringResource(R.string.bk_restore_text)) },
            confirmButton = { TextButton({ asking = false; run("restore", restored, none) }) { Text(stringResource(R.string.bk_restore)) } },
            dismissButton = { TextButton({ asking = false }) { Text(stringResource(R.string.cancel)) } },
        )
    }
    SettingsCard {
        Row2(stringResource(R.string.bk_save), "") { run("backup", saved, failed) }
        Row2(stringResource(R.string.bk_restore), "") { asking = true }
        Text(stringResource(R.string.bk_hint), color = Muted, fontSize = 12.5.sp, lineHeight = 16.sp, modifier = Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp))
    }
}

@Composable
private fun HelpPage() {
    val context = LocalContext.current
    var apps by remember { mutableStateOf(false) }
    if (apps) OtherAppDialog { apps = false }
    SettingsCard { HelpRows() }
    SettingsCard {
        com.faxel.app.update.ChangelogRow()
        Row2(stringResource(R.string.share_app), "") { shareApp(context, context.getString(R.string.share_app_text)) }
        Row2(stringResource(R.string.apps_title), "") { apps = true }
    }
}

@Composable
private fun PublishProfile() {
    val mine = com.faxel.app.data.Account.profile ?: return
    val context = LocalContext.current
    var sending by remember { mutableStateOf(false) }
    var notice by remember { mutableStateOf<String?>(null) }
    ProCard {
        TextButton(enabled = !sending, onClick = {
            sending = true
            // Le nom d'utilisateur public ne change que dans Cinevo Pro › Compte.
            val values = JSONObject().put("handle", mine.handle).put("name", Prefs.profileName.value.ifBlank { mine.name }).put("bio", Prefs.profileBio.value)
                .put("avatar", com.faxel.app.data.Account.avatar(context))
            com.faxel.app.data.Account.call("save_profile", values) { _, message ->
                sending = false
                notice = message ?: context.getString(R.string.pf_published)
            }
        }) { Text(stringResource(R.string.pf_publish)) }
        Hint(notice ?: stringResource(R.string.pf_publish_text))
    }
}

@Composable
private fun ProfileSection() {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)
            .clip(RoundedCornerShape(18.dp)).background(Surface1),
    ) {
        Row(
            Modifier.fillMaxWidth().padding(16.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            EditablePhoto(84.dp)
            Spacer(Modifier.size(14.dp))
            Column(Modifier.weight(1f)) {
                Text(Prefs.profileName.value.ifBlank { stringResource(R.string.your_name) }, color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
                Text(profileStats(), color = Muted, fontSize = 12.sp)
                Hint(stringResource(R.string.pf_touch))
            }
        }
        OutlinedTextField(
            value = Prefs.profileName.value,
            onValueChange = { Prefs.profileName.value = it.take(32) },
            singleLine = true,
            label = { Text(stringResource(R.string.profile_name)) },
            modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 4.dp),
        )
        OutlinedTextField(
            value = Prefs.profilePseudo.value,
            onValueChange = { value -> Prefs.profilePseudo.value = value.lowercase().filter { it.isLetterOrDigit() || it == '_' || it == '.' }.take(24) },
            singleLine = true,
            label = { Text(stringResource(R.string.ms_pseudo)) },
            prefix = { Text("@") },
            modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 4.dp),
        )
        OutlinedTextField(
            value = Prefs.profileBio.value,
            onValueChange = { Prefs.profileBio.value = it.take(150) },
            label = { Text(stringResource(R.string.ms_bio) + "  ${Prefs.profileBio.value.length}/150") },
            placeholder = { Text(stringResource(R.string.ms_bio_hint)) },
            modifier = Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, top = 4.dp, bottom = 14.dp),
        )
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
        Column(Modifier.weight(1f)) {
            Text(title, color = Ink, fontSize = 16.sp)
            if (hint.isNotBlank()) Text(hint, color = Muted, fontSize = 12.5.sp, lineHeight = 16.sp)
        }
        Spacer(Modifier.width(10.dp))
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
