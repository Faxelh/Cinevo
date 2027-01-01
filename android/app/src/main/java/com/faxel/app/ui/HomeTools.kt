package com.faxel.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AddCircle
import androidx.compose.material.icons.rounded.AutoFixHigh
import androidx.compose.material.icons.rounded.Casino
import androidx.compose.material.icons.rounded.ContentCut
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.Devices
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.EmojiEvents
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FitnessCenter
import androidx.compose.material.icons.rounded.Face
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.Language
import androidx.compose.material.icons.rounded.Lightbulb
import androidx.compose.material.icons.rounded.LiveTv
import androidx.compose.material.icons.rounded.Luggage
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.RemoveCircle
import androidx.compose.material.icons.rounded.Compress
import androidx.compose.material.icons.rounded.Insights
import androidx.compose.material.icons.rounded.NewReleases
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Storage
import androidx.compose.material.icons.rounded.Subtitles
import androidx.compose.material.icons.rounded.VideoLibrary
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.faxel.app.R
import com.faxel.app.data.Prefs

/** Les tuiles de l'accueil : chacun choisit lesquelles afficher, et dans quel ordre. `page` : s'ouvre dans les Réglages. */
enum class HomeTool(val title: Int, val icon: ImageVector, private val from: Long, private val to: Long, val page: SettingsPage? = null) {
    Download(R.string.tab_download, Icons.Rounded.Download, 0xFFFF2D60, 0xFFFF6B8B),
    Library(R.string.tab_library, Icons.Rounded.VideoLibrary, 0xFF6C4BFF, 0xFF9B7BFF),
    Browser(R.string.tab_browser, Icons.Rounded.Language, 0xFF0EA5E9, 0xFF58CCF5),
    Settings(R.string.tab_settings, Icons.Rounded.Settings, 0xFF14B8A6, 0xFF5BD6C8),
    Compress(R.string.home_compress, Icons.Rounded.Compress, 0xFFF59E0B, 0xFFFFC75A),
    Convert(R.string.hm_convert, Icons.Rounded.MusicNote, 0xFF64748B, 0xFF94A3B8),
    Cleanup(R.string.cl_title, Icons.Rounded.Storage, 0xFF334155, 0xFF475569),
    Watermark(R.string.wm_title, Icons.Rounded.AutoFixHigh, 0xFF8B5CF6, 0xFFB794F6),
    Clip(R.string.home_clip, Icons.Rounded.ContentCut, 0xFFEA580C, 0xFFFB923C),
    Phrase(R.string.ps_title, Icons.Rounded.Subtitles, 0xFF4F46E5, 0xFF818CF8),
    Recognize(R.string.rec_title, Icons.Rounded.Mic, 0xFF0284C7, 0xFF38BDF8),
    Surprise(R.string.home_surprise, Icons.Rounded.Casino, 0xFFDB2777, 0xFFF472B6),
    Newest(R.string.home_newest, Icons.Rounded.NewReleases, 0xFF059669, 0xFF34D399),
    Near(R.string.near_title, Icons.Rounded.Share, 0xFF2563EB, 0xFF60A5FA, SettingsPage.Near),
    Suitcase(R.string.bag_title, Icons.Rounded.Luggage, 0xFFF97316, 0xFFFDBA74, SettingsPage.Suitcase),
    Devices(R.string.dev_title, Icons.Rounded.Devices, 0xFF3B82F6, 0xFF93C5FD, SettingsPage.Devices),
    MyTv(R.string.tv_title, Icons.Rounded.LiveTv, 0xFFDC2626, 0xFFF87171, SettingsPage.MyTv),
    Club(R.string.club_title, Icons.Rounded.EmojiEvents, 0xFFD97706, 0xFFFBBF24, SettingsPage.Club),
    Ideas(R.string.idea_title, Icons.Rounded.Lightbulb, 0xFF0D9488, 0xFF2DD4BF, SettingsPage.Ideas),
    Discover(R.string.di_title, Icons.Rounded.Insights, 0xFF7C3AED, 0xFFA78BFA, SettingsPage.Discover),
    Kids(R.string.kids_title, Icons.Rounded.Face, 0xFFEC4899, 0xFFF9A8D4, SettingsPage.Kids),
    BodyMass(R.string.imc_title, Icons.Rounded.FitnessCenter, 0xFF16A34A, 0xFF4ADE80, SettingsPage.BodyMassPage),
    Trash(R.string.tr_title, Icons.Rounded.Delete, 0xFFB91C1C, 0xFFEF4444, SettingsPage.Trash),
    Checkup(R.string.chk_title, Icons.Rounded.Favorite, 0xFF15803D, 0xFF22C55E, SettingsPage.Checkup);

    val colors get() = listOf(Color(from), Color(to))

    companion object {
        const val DEFAULT = "Download,Library,Browser,Settings,Compress,Convert,Cleanup"

        val shown: List<HomeTool>
            get() = Prefs.homeTools.value.split(',').mapNotNull { name -> entries.firstOrNull { it.name == name } }.distinct()

        fun keep(list: List<HomeTool>) { Prefs.homeTools.value = list.joinToString(",") { it.name } }
    }
}

/** Ajouter, retirer et remonter les tuiles de l'accueil. */
@Composable
fun HomeToolsEditor(onClose: () -> Unit) {
    val shown = HomeTool.shown
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxSize().background(Bg).systemBarsPadding()) {
            Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp, top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(stringResource(R.string.home_edit_title), color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                TextButton(onClick = onClose) { Text(stringResource(R.string.cp_finished), color = accent, fontWeight = FontWeight.SemiBold) }
            }
            LazyColumn(Modifier.fillMaxSize().padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                item { Heading(R.string.home_shown) }
                if (shown.isEmpty()) item { Text(stringResource(R.string.home_none), color = Muted) }
                items(shown, key = { it.name }) { tool ->
                    ToolRow(tool) {
                        val place = shown.indexOf(tool)
                        if (place > 0) IconButton(onClick = { HomeTool.keep(shown.toMutableList().apply { removeAt(place); add(place - 1, tool) }) }) {
                            Icon(Icons.Rounded.KeyboardArrowUp, stringResource(R.string.home_up), tint = Muted)
                        }
                        IconButton(onClick = { HomeTool.keep(shown - tool) }) {
                            Icon(Icons.Rounded.RemoveCircle, stringResource(R.string.cv_remove), tint = Color(0xFFEF4444))
                        }
                    }
                }
                item { Heading(R.string.home_hidden) }
                items(HomeTool.entries.filter { it !in shown }, key = { it.name }) { tool ->
                    ToolRow(tool, Modifier.clickable { HomeTool.keep(shown + tool) }) {
                        Icon(Icons.Rounded.AddCircle, stringResource(R.string.pro_add), tint = Color(0xFF22C55E), modifier = Modifier.padding(12.dp))
                    }
                }
                item { Box(Modifier.size(20.dp)) }
            }
        }
    }
}

@Composable
private fun Heading(text: Int) =
    Text(stringResource(text), color = Muted, fontSize = 14.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 14.dp, bottom = 2.dp))

@Composable
private fun ToolRow(tool: HomeTool, modifier: Modifier = Modifier, end: @Composable () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Surface1).then(modifier).padding(start = 12.dp, top = 6.dp, bottom = 6.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(38.dp).clip(RoundedCornerShape(11.dp)).background(Brush.linearGradient(tool.colors)), contentAlignment = Alignment.Center) {
            Icon(tool.icon, null, tint = Color.White, modifier = Modifier.size(21.dp))
        }
        Text(stringResource(tool.title), color = Ink, fontSize = 15.sp, modifier = Modifier.weight(1f).padding(horizontal = 12.dp))
        end()
    }
}
