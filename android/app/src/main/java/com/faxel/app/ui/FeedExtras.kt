package com.faxel.app.ui

import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.data.Account
import com.faxel.app.data.FriendPost
import com.faxel.app.data.Member
import org.json.JSONArray
import org.json.JSONObject

// Le fil d'amis : tout ce que l'on peut faire d'un avis (mêmes écrans que sur iPhone et Windows).

private val warn = Color(0xFFF59E0B)

private fun JSONArray?.objects(): List<JSONObject> = List(this?.length() ?: 0) { this!!.getJSONObject(it) }

/** Cherche un titre en ligne, pour l'ajouter chez soi. */
internal fun searchTitle(title: String) {
    SearchModel.query = title
    SearchModel.run()
    com.faxel.app.update.ChangeNavigator.request = "rechercher"
}

@Composable
private fun Tag(text: String, on: Boolean = false, onClick: () -> Unit) = Text(
    text, color = if (on) Color.White else Ink, fontSize = 13.sp, fontWeight = FontWeight.Medium, maxLines = 1,
    modifier = Modifier.clip(CircleShape).background(if (on) accent else Surface2).clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = 7.dp),
)

/** Tout, avis, activité, moi. */
@Composable
internal fun FeedFilter(chosen: String, choose: (String) -> Unit) {
    Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 14.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        listOf("all" to R.string.fe_all, "review" to R.string.fe_reviews, "activity" to R.string.fe_activity, "mine" to R.string.fe_me)
            .forEach { (key, label) -> Tag(stringResource(label), chosen == key) { choose(key) } }
    }
}

/** Titres repérés chez ses amis, gardés sur l'appareil. */
@Composable
internal fun LaterCard() {
    val titles = Account.later
    if (titles.isEmpty()) return
    ProCard {
        Text(stringResource(R.string.fe_later), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
        titles.take(8).forEach { title ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(title, color = Ink, fontSize = 15.sp, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                IconButton(onClick = { searchTitle(title) }) { Icon(Icons.Rounded.Search, stringResource(R.string.pro_find), tint = accent) }
                IconButton(onClick = { Account.keep(title, false) }) { Icon(Icons.Rounded.Check, stringResource(R.string.delete), tint = Muted) }
            }
        }
    }
}

/** Ce que ses amis ont fait de ses avis depuis la dernière visite. */
@Composable
internal fun NewsCard() {
    val social = Account.social ?: return
    var news by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    LaunchedEffect(social) {
        val all = social.optJSONArray("news").objects()
        val fresh = all.filter { it.optLong("date") > Account.newsSeen }
        if (fresh.isNotEmpty()) {
            news = fresh
            Account.newsSeen = all.maxOf { it.optLong("date") }
        }
    }
    if (news.isEmpty()) return
    ProCard {
        Text(stringResource(R.string.fe_news), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
        news.take(6).forEach { item ->
            Column {
                val name = item.optString("name")
                Text(
                    if (item.optString("kind") == "comment") stringResource(R.string.fe_answered, name, item.optString("text"))
                    else "${reactions.firstOrNull { it.first == item.optString("kind") }?.second.orEmpty()}  $name",
                    color = Ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
                )
                Hint(item.optString("title"))
            }
        }
    }
}

/** « On regarde quoi ce soir ? » : les sondages de la semaine. */
@Composable
internal fun Polls(report: (String?) -> Unit) {
    val social = Account.social ?: return
    var asking by remember { mutableStateOf(false) }
    if (asking) PollDialog { asking = false }
    social.optJSONArray("polls").objects().forEach { poll ->
        val counts = poll.optJSONArray("counts").let { list -> List(list?.length() ?: 0) { list!!.optInt(it) } }
        val options = poll.optJSONArray("options").let { list -> List(list?.length() ?: 0) { list!!.optString(it) } }
        val chosen = if (poll.isNull("choice")) -1 else poll.optInt("choice", -1)
        val total = counts.sum()
        val id = poll.optString("id")
        val author = remember(id) { Member(poll.getJSONObject("author")) }
        ProCard {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Photo(author, 34.dp)
                Text(poll.optString("question"), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                if (poll.optBoolean("mine")) IconButton(onClick = { Account.exchange("unpoll", JSONObject().put("item", id), report) }) {
                    Icon(Icons.Rounded.Close, stringResource(R.string.delete), tint = Muted)
                }
            }
            options.forEachIndexed { index, option ->
                val share = if (total > 0 && chosen >= 0) (counts.getOrNull(index) ?: 0) / total.toFloat() else 0f
                val wash = accent.copy(alpha = 0.28f)
                Row(
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Surface2)
                        .drawBehind { drawRect(wash, size = Size(size.width * share, size.height)) }
                        .clickable { Account.exchange("vote", JSONObject().put("item", id).put("choice", index), report) }.padding(horizontal = 14.dp, vertical = 11.dp),
                ) {
                    Text((if (index == chosen) "✓  " else "") + option, color = Ink, fontSize = 15.sp, modifier = Modifier.weight(1f))
                    if (chosen >= 0) Text("${(share * 100).toInt()} %", color = Muted, fontSize = 14.sp)
                }
            }
            Hint(stringResource(R.string.fe_votes, total))
        }
    }
    Box(Modifier.padding(horizontal = 14.dp, vertical = 4.dp)) { Tag("＋  " + stringResource(R.string.fe_ask)) { asking = true } }
}

@Composable
private fun PollDialog(onClose: () -> Unit) {
    val ask = stringResource(R.string.fe_tonight)
    var question by remember { mutableStateOf(ask) }
    var choices by remember { mutableStateOf(List(4) { Account.later.getOrNull(it)?.take(80).orEmpty() }) }
    var error by remember { mutableStateOf<String?>(null) }
    val ready = question.isNotBlank() && choices.count { it.isNotBlank() } >= 2
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.fe_poll)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(question, { question = it.take(120) }, modifier = Modifier.fillMaxWidth())
                choices.forEachIndexed { index, choice ->
                    OutlinedTextField(choice, { value -> choices = choices.toMutableList().also { it[index] = value.take(80) } }, singleLine = true,
                        label = { Text(stringResource(R.string.fe_choice, index + 1)) }, modifier = Modifier.fillMaxWidth())
                }
                error?.let { Hint(it, warn) }
                Hint(stringResource(R.string.fe_poll_text))
            }
        },
        confirmButton = {
            TextButton(enabled = ready, onClick = {
                val values = JSONObject().put("question", question).put("options", JSONArray(choices.map { it.trim() }.filter { it.isNotEmpty() }))
                Account.exchange("poll", values) { message -> error = message; if (message == null) onClose() }
            }) { Text(stringResource(R.string.fe_send)) }
        },
        dismissButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.cancel)) } },
    )
}

/** La note moyenne du cercle, quand plusieurs amis ont noté le même titre. */
@Composable
internal fun CircleRating(post: FriendPost) {
    val known = Account.social?.optJSONObject("ratings")?.optJSONObject(post.title.lowercase()) ?: return
    if (post.stars > 0) Hint(stringResource(R.string.fe_rating, known.optDouble("average").toString(), known.optInt("count")))
}

/** Chercher, garder, conseiller. */
@Composable
internal fun PostTools(post: FriendPost, report: (String?) -> Unit) {
    val context = LocalContext.current
    val kept = post.title in Account.later
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.horizontalScroll(rememberScrollState()).padding(top = 4.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Tag(stringResource(R.string.pro_go)) { searchTitle(post.title) }
        Tag((if (kept) "✓ " else "＋ ") + stringResource(R.string.fe_later), kept) { Account.keep(post.title, !kept) }
        if (Account.social != null && Account.friends.isNotEmpty()) Box {
            Tag(stringResource(R.string.fe_advise)) { menu = true }
            DropdownMenu(menu, onDismissRequest = { menu = false }) {
                Account.friends.forEach { friend ->
                    DropdownMenuItem(text = { Text(friend.name) }, onClick = {
                        menu = false
                        val values = JSONObject().put("id", friend.id).put("title", post.title).put("video", post.video).put("note", "")
                        Account.exchange("suggest", values) { message ->
                            report(message)
                            if (message == null) Toast.makeText(context, context.getString(R.string.so_advised), Toast.LENGTH_SHORT).show()
                        }
                    })
                }
            }
        }
    }
}

/** Les réponses à un avis, et de quoi répondre. */
@Composable
internal fun Replies(post: FriendPost, report: (String?) -> Unit) {
    val social = Account.social ?: return
    val replies = social.optJSONObject("comments")?.optJSONArray(post.id).objects()
    var open by rememberSaveable(post.id) { mutableStateOf(false) }
    var text by rememberSaveable(post.id) { mutableStateOf("") }
    fun send() {
        val words = text.trim()
        if (words.isEmpty()) return
        text = ""
        open = true
        Account.exchange("comment", JSONObject().put("item", post.id).put("text", words)) { message ->
            report(message)
            if (message != null && text.isEmpty()) text = words
        }
    }
    Column(Modifier.padding(top = 4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        (if (open) replies else replies.takeLast(2)).forEach { reply ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                val name = if (reply.optBoolean("mine")) stringResource(R.string.so_you) else reply.optJSONObject("author")?.optString("name").orEmpty()
                Text("$name : ${reply.optString("text")}", color = Ink, fontSize = 14.sp, lineHeight = 18.sp, modifier = Modifier.weight(1f))
                if (reply.optBoolean("can_delete")) Icon(Icons.Rounded.Close, stringResource(R.string.delete), tint = Muted, modifier = Modifier.clip(CircleShape)
                    .clickable { Account.exchange("uncomment", JSONObject().put("item", reply.optString("id")), report) }.padding(8.dp).size(15.dp))
            }
        }
        if (!open && replies.size > 2) Tag(stringResource(R.string.fe_all_replies, replies.size)) { open = true }
        OutlinedTextField(
            text, { text = it.take(300) }, placeholder = { Text(stringResource(R.string.fe_reply), fontSize = 14.sp) }, maxLines = 4,
            shape = RoundedCornerShape(16.dp), modifier = Modifier.fillMaxWidth(),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send), keyboardActions = KeyboardActions(onSend = { send() }),
            trailingIcon = { if (text.isNotBlank()) IconButton(onClick = { send() }) { Icon(Icons.AutoMirrored.Rounded.Send, stringResource(R.string.fe_send), tint = accent) } },
        )
    }
}

/** Changer les étoiles ou le texte d'un avis déjà partagé. */
@Composable
internal fun ReviewDialog(post: FriendPost, onClose: () -> Unit) {
    var stars by remember { mutableIntStateOf(post.stars) }
    var text by remember { mutableStateOf(post.text) }
    var error by remember { mutableStateOf<String?>(null) }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.fe_edit)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(post.title, color = Ink, fontWeight = FontWeight.SemiBold)
                Row {
                    (1..5).forEach { value ->
                        Text(if (value <= stars) "★" else "☆", color = accent, fontSize = 32.sp, modifier = Modifier.clip(CircleShape).clickable { stars = value }.padding(4.dp))
                    }
                }
                OutlinedTextField(text, { text = it.take(500) }, modifier = Modifier.fillMaxWidth())
                error?.let { Hint(it, warn) }
            }
        },
        confirmButton = {
            TextButton(onClick = {
                Account.share(post.title, post.video, stars, text.trim()) { message ->
                    error = message
                    if (message == null) {
                        Account.loadFeed()
                        Account.loadSocial()
                        onClose()
                    }
                }
            }) { Text(stringResource(R.string.ms_save)) }
        },
        dismissButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.cancel)) } },
    )
}
