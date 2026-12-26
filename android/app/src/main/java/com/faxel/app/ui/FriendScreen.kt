package com.faxel.app.ui

import android.text.format.DateFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.faxel.app.R
import com.faxel.app.data.Account
import com.faxel.app.data.FriendTaste
import com.faxel.app.data.MySpace
import com.faxel.app.data.TopTitle
import com.faxel.app.update.ChangeNavigator
import java.util.Date

/** Accord pour montrer ses tops, et accès à « ce que mes amis voient ». */
@Composable
internal fun TopsConsent(report: (String?) -> Unit) {
    var busy by remember { mutableStateOf(false) }
    var preview by remember { mutableStateOf(false) }
    ProCard {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.pro_tops_show), color = Ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
            Switch(Account.shareTop, enabled = !busy, onCheckedChange = { on ->
                busy = true
                Account.setShareTop(on) { message -> busy = false; report(message) }
            })
        }
        Hint(stringResource(R.string.pro_tops_text))
        if (Account.shareTop) TextButton(onClick = { preview = true }) { Text(stringResource(R.string.pro_preview)) }
    }
    val me = Account.profile
    if (preview && me != null) FriendDialog(me.id, me.name) { preview = false }
}

/** Un titre classé ; la loupe le cherche en ligne pour l'ajouter chez soi. */
@Composable
internal fun TopRow(rank: Int, item: TopTitle, detail: String, onLeave: () -> Unit = {}) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text("$rank", color = if (rank == 1) accent else Muted, fontSize = 20.sp, fontWeight = FontWeight.Black, modifier = Modifier.width(30.dp))
        Column(Modifier.weight(1f)) {
            Text(item.title, color = Ink, fontSize = 15.sp, lineHeight = 19.sp, fontWeight = FontWeight.SemiBold, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Hint(detail)
        }
        IconButton(onClick = {
            SearchModel.query = item.title
            SearchModel.run()
            onLeave()
            ChangeNavigator.request = "rechercher"
        }) { Icon(Icons.Rounded.Search, stringResource(R.string.pro_find), tint = accent) }
    }
}

/** La page d'un ami : goûts en commun, activité de la semaine, titres préférés. */
@Composable
internal fun FriendDialog(id: String, name: String, onClose: () -> Unit) {
    var taste by remember(id) { mutableStateOf<FriendTaste?>(null) }
    var error by remember(id) { mutableStateOf<String?>(null) }
    LaunchedEffect(id) { Account.taste(id) { found, message -> taste = found; error = message } }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxSize().background(Bg).statusBarsPadding().navigationBarsPadding()) {
            Row(Modifier.fillMaxWidth().padding(start = 18.dp, end = 8.dp, top = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(name, color = Ink, fontSize = 22.sp, lineHeight = 27.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                IconButton(onClick = onClose) { Icon(Icons.Rounded.Close, stringResource(R.string.close), tint = Ink) }
            }
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
                val shown = taste
                if (shown != null) Taste(shown, onClose)
                else Box(Modifier.fillMaxWidth().padding(40.dp), contentAlignment = Alignment.Center) {
                    val problem = error
                    if (problem == null) CircularProgressIndicator() else Text(problem, color = Ink, textAlign = TextAlign.Center)
                }
                Spacer(Modifier.height(24.dp))
            }
        }
    }
}

@Composable
private fun Taste(taste: FriendTaste, onClose: () -> Unit) {
    val context = LocalContext.current
    Column(Modifier.fillMaxWidth().padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Box(Modifier.size(112.dp), contentAlignment = Alignment.Center) {
            taste.match?.let { CircularProgressIndicator(progress = { it / 100f }, modifier = Modifier.fillMaxSize(), color = accent, strokeWidth = 6.dp) }
            Photo(taste.member, 92.dp)
        }
        Hint("@" + taste.member.handle)
        if (taste.member.bio.isNotEmpty()) Text(taste.member.bio, color = Ink, fontSize = 15.sp, textAlign = TextAlign.Center)
        taste.match?.let { Text(stringResource(R.string.pro_match, it), color = accent, fontSize = 16.sp, fontWeight = FontWeight.Bold) }
        if (taste.since > 0) Hint(stringResource(R.string.pro_since, DateFormat.getLongDateFormat(context).format(Date(taste.since))))
    }
    if (!taste.share) return ProCard { Hint(stringResource(R.string.pro_no_tops, taste.member.name)) }
    if (taste.songs.isEmpty() && taste.videos.isEmpty()) return ProCard { Hint(stringResource(R.string.pro_no_plays)) }
    ProCard {
        Text(stringResource(R.string.pro_month), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
        if (taste.audio > 0) Text("♫  " + MySpace.spent(taste.audio), color = Ink, fontSize = 15.sp)
        if (taste.video > 0) Text("▶  " + MySpace.spent(taste.video), color = Ink, fontSize = 15.sp)
        // Les sept derniers jours, aujourd'hui à droite.
        val most = maxOf(1.0, taste.days.maxOrNull() ?: 1.0)
        Row(Modifier.fillMaxWidth().height(58.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Bottom) {
            taste.days.forEachIndexed { index, seconds ->
                Box(Modifier.weight(1f).height(maxOf(4.0, 54 * seconds / most).dp).clip(RoundedCornerShape(4.dp))
                    .background(if (index == taste.days.size - 1) accent else accent.copy(alpha = 0.4f)))
            }
        }
        Hint(stringResource(R.string.pro_seven))
    }
    if (taste.common.isNotEmpty()) ProCard {
        Text(stringResource(R.string.pro_common), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
        taste.common.forEach { Text("♥  $it", color = accent, fontSize = 15.sp) }
    }
    Titles(R.string.pro_songs, taste.songs, onClose)
    Titles(R.string.pro_videos, taste.videos, onClose)
}

@Composable
private fun Titles(name: Int, items: List<TopTitle>, onClose: () -> Unit) {
    if (items.isEmpty()) return
    ProCard {
        Text(stringResource(name), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
        items.forEachIndexed { index, item -> TopRow(index + 1, item, MySpace.spent(item.seconds) + " · " + stringResource(R.string.pro_times, item.plays), onClose) }
    }
}
