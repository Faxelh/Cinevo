package com.faxel.app.ui

import android.text.format.DateUtils
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.data.Account
import com.faxel.app.data.FriendPost
import com.faxel.app.data.Member
import com.faxel.app.data.Prefs
import com.faxel.app.engine.Engine
import org.json.JSONObject

// Cinevo Pro : compte facultatif, amis et leurs avis (mêmes écrans que sur iPhone).

@Composable
internal fun ProCard(content: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 6.dp).clip(RoundedCornerShape(18.dp)).background(Surface1).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) { content() }
}

@Composable
internal fun Hint(text: String, color: Color = Muted) = Text(text, color = color, fontSize = 13.sp, lineHeight = 17.sp)

private val warning = Color(0xFFF59E0B)

@Composable
fun AccountPage() {
    var tab by remember { mutableIntStateOf(0) }
    var error by remember { mutableStateOf<String?>(null) }
    var attempt by remember { mutableIntStateOf(0) }

    LaunchedEffect(attempt, Engine.ready) { if (Engine.ready) Account.restore { error = it } }
    LaunchedEffect(Account.profile?.id, attempt) {
        if (Account.profile != null) {
            Account.shareRecent()
            Account.loadFriends { if (it != null) error = it }
            Account.loadFeed { if (it != null) error = it }
            Account.loadCircle { if (it != null) error = it }
            Account.loadSocial()
        }
    }
    Column {
        when {
            !Account.signed -> SignIn()
            Account.profile != null -> {
                Row(Modifier.padding(horizontal = 14.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Chip(stringResource(R.string.pro_feed), tab == 0) { tab = 0 }
                    Chip(stringResource(R.string.pro_friends) + if (Account.requests > 0) " (${Account.requests})" else "", tab == 1) { tab = 1 }
                    Chip(stringResource(R.string.pro_account), tab == 2) { tab = 2 }
                }
                error?.let { ProCard { Hint(it, warning) } }
                when (tab) {
                    0 -> Feed { error = it }
                    1 -> Friends { error = it }
                    else -> AccountTab { error = it }
                }
            }
            Account.loaded -> ProfileForm()
            else -> Column(Modifier.fillMaxWidth().padding(40.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                val problem = error
                if (problem == null) CircularProgressIndicator() else {
                    Text(problem, color = Ink, textAlign = TextAlign.Center)
                    TextButton(onClick = { error = null; attempt++ }) { Text(stringResource(R.string.pro_again)) }
                    TextButton(onClick = { Account.call("logout") }) { Text(stringResource(R.string.pro_logout)) }
                }
            }
        }
    }
}

@Composable
private fun SignIn() {
    var creating by remember { mutableStateOf(false) }
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var agreed by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }
    val context = LocalContext.current
    val recovered = stringResource(R.string.pro_recover)
    val resent = stringResource(R.string.pro_resent)
    // « confirm » (inscription) ou « reset » (mot de passe oublié) : on attend le lien reçu par e-mail.
    var step by remember { mutableStateOf("") }
    var proof by remember { mutableStateOf("") }
    var fresh by remember { mutableStateOf("") }
    ProCard {
        Text(stringResource(R.string.pro_hello), color = Ink, fontSize = 21.sp, fontWeight = FontWeight.Bold)
        Hint(stringResource(R.string.pro_hello_text))
    }
    ProCard {
        OutlinedTextField(email, { email = it }, label = { Text(stringResource(if (creating) R.string.pro_email else R.string.pro_email_or_name)) }, singleLine = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email), modifier = Modifier.fillMaxWidth())
        OutlinedTextField(password, { password = it }, label = { Text(stringResource(R.string.pro_password)) }, singleLine = true,
            visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
            modifier = Modifier.fillMaxWidth())
        if (creating) Row(Modifier.fillMaxWidth().clickable { agreed = !agreed }, verticalAlignment = Alignment.CenterVertically) {
            Checkbox(agreed, { agreed = it })
            Hint(stringResource(R.string.pro_agree), Ink)
        }
        Button(
            enabled = !busy && email.isNotBlank() && password.isNotEmpty(), modifier = Modifier.fillMaxWidth(),
            onClick = {
                busy = true
                error = null
                notice = null
                val values = JSONObject().put("email", email).put("password", password).put("agreed", agreed)
                Account.call(if (creating) "signup" else "login", values) { result, message ->
                    busy = false
                    error = message
                    if (message == null) {
                        password = ""
                        if (result.has("confirm")) {
                            notice = context.getString(R.string.pro_confirm, result.optString("confirm"))
                            creating = false
                            step = "confirm"
                        }
                    }
                }
            },
        ) { Text(stringResource(if (creating) R.string.pro_create else R.string.pro_login), fontWeight = FontWeight.Bold) }
        error?.let { Hint(it, warning) }
        notice?.let { Hint(it, accent) }
        if (step.isNotEmpty()) {
            OutlinedTextField(proof, { proof = it }, label = { Text(stringResource(R.string.pro_proof)) }, singleLine = true, modifier = Modifier.fillMaxWidth())
            if (step == "reset") Secret(fresh, R.string.pro_new_password) { fresh = it }
            Hint(stringResource(R.string.pro_proof_help))
            Button(enabled = !busy && proof.isNotBlank(), modifier = Modifier.fillMaxWidth(), onClick = {
                busy = true
                error = null
                Account.call(step, JSONObject().put("email", email).put("proof", proof).put("password", fresh)) { _, message ->
                    busy = false
                    error = message
                    proof = ""
                    if (message == null) fresh = ""
                }
            }) { Text(stringResource(if (step == "reset") R.string.pro_change else R.string.pro_do_confirm), fontWeight = FontWeight.Bold) }
            if (step == "confirm") TextButton(onClick = {
                Account.call("resend", JSONObject().put("email", email)) { _, message ->
                    error = message
                    if (message == null) notice = resent
                }
            }) { Text(stringResource(R.string.pro_resend)) }
        }
        TextButton(onClick = { creating = !creating; error = null; notice = null }) { Text(stringResource(if (creating) R.string.pro_have else R.string.pro_create)) }
        if (!creating) TextButton(enabled = !busy && email.isNotBlank(), onClick = {
            busy = true
            Account.call("recover", JSONObject().put("email", email)) { _, message ->
                busy = false
                error = message
                if (message == null) step = "reset"
                notice = if (message == null) recovered else null
            }
        }) { Text(stringResource(R.string.pro_forgot)) }
        Hint(stringResource(R.string.pro_shared))
    }
}

@Composable
private fun Secret(value: String, label: Int, onChange: (String) -> Unit) = OutlinedTextField(
    value, onChange, label = { Text(stringResource(label)) }, singleLine = true, visualTransformation = PasswordVisualTransformation(),
    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password), modifier = Modifier.fillMaxWidth(),
)

@Composable
private fun ProfileForm() {
    val context = LocalContext.current
    val known = Account.profile
    var handle by remember { mutableStateOf(known?.handle ?: Prefs.profilePseudo.value) }
    var name by remember { mutableStateOf(known?.name ?: Prefs.profileName.value) }
    var bio by remember { mutableStateOf(known?.bio ?: Prefs.profileBio.value) }
    var share by remember { mutableStateOf(Account.shareActivity) }
    var busy by remember { mutableStateOf(false) }
    var saved by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    ProCard {
        Text(stringResource(R.string.pro_public), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
        OutlinedTextField(handle, { handle = it.lowercase().take(24) }, prefix = { Text("@") }, singleLine = true,
            label = { Text(stringResource(R.string.ms_pseudo)) }, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(name, { name = it.take(40) }, singleLine = true, label = { Text(stringResource(R.string.profile_name)) }, modifier = Modifier.fillMaxWidth())
        OutlinedTextField(bio, { bio = it.take(160) }, label = { Text(stringResource(R.string.ms_bio)) }, modifier = Modifier.fillMaxWidth())
        Hint(stringResource(R.string.pro_public_text))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.pro_auto), color = Ink, fontSize = 15.sp, modifier = Modifier.weight(1f))
            Switch(share, { share = it })
        }
        Hint(stringResource(R.string.pro_auto_text))
        Button(enabled = !busy, modifier = Modifier.fillMaxWidth(), onClick = {
            busy = true
            saved = false
            if (share && !Account.shareActivity) Account.startSharing()
            val values = JSONObject().put("handle", handle).put("name", name).put("bio", bio).put("share_activity", share).put("avatar", Account.avatar(context))
            Account.call("save_profile", values) { _, message ->
                busy = false
                error = message
                saved = message == null
                if (message == null) Account.profile?.let { Prefs.profilePseudo.value = it.handle }
            }
        }) { Text(stringResource(if (known == null) R.string.pro_make else R.string.ms_save), fontWeight = FontWeight.Bold) }
        error?.let { Hint(it, warning) }
        if (saved) Hint(stringResource(R.string.pro_saved), accent)
    }
}

@Composable
internal fun Photo(member: Member, size: Dp = 44.dp) {
    Box(Modifier.size(size).clip(CircleShape).background(accent), contentAlignment = Alignment.Center) {
        val avatar = member.avatar
        if (avatar != null) Image(avatar, null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        else Text(member.name.take(1).uppercase(), color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable
private fun More(vararg actions: Pair<Int, () -> Unit>) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) { Icon(Icons.Rounded.MoreVert, null, tint = Muted) }
        DropdownMenu(open, onDismissRequest = { open = false }) {
            actions.forEach { (label, action) -> DropdownMenuItem(text = { Text(stringResource(label)) }, onClick = { open = false; action() }) }
        }
    }
}

private fun act(action: String, values: JSONObject, report: (String?) -> Unit, after: () -> Unit = {}) = Account.call(action, values) { _, message ->
    report(message)
    if (message == null) {
        Account.loadFriends()
        Account.loadFeed()
        after()
    }
}

@Composable
private fun Feed(report: (String?) -> Unit) {
    var filter by remember { mutableStateOf("all") }
    LaterCard()
    NewsCard()
    Polls(report)
    SocialSections(report)
    if (Account.weekTop.isNotEmpty()) ProCard {
        Text(stringResource(R.string.pro_top_week), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
        Account.weekTop.take(5).forEachIndexed { index, item -> TopRow(index + 1, item, item.names.joinToString(", ")) }
    }
    if (!Account.shareTop) TopsConsent(report)
    if (Account.posts.isEmpty()) EmptyState(stringResource(R.string.ms_nothing), stringResource(R.string.pro_feed_empty), Icons.Rounded.Person)
    else FeedFilter(filter) { filter = it }
    Account.posts.filter { filter == "all" || (filter == "mine" && it.mine) || filter == (if (it.activity) "activity" else "review") }
        .forEach { post -> androidx.compose.runtime.key(post.id) { ProCard { PostRow(post, report) } } }
}

@Composable
private fun PostRow(post: FriendPost, report: (String?) -> Unit) {
    var editing by remember { mutableStateOf(false) }
    if (editing) ReviewDialog(post) { editing = false }
    Row {
        Photo(post.author)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(post.author.name, color = Ink, fontSize = 15.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Hint(stringResource(if (!post.activity) R.string.pro_did_review else if (post.video) R.string.pro_did_watch else R.string.pro_did_listen))
            Text(post.title, color = Ink, fontSize = 15.sp, fontWeight = FontWeight.Medium, maxLines = 3, overflow = TextOverflow.Ellipsis)
            if (post.stars > 0) Text("★".repeat(post.stars) + "☆".repeat(5 - post.stars), color = accent)
            CircleRating(post)
            if (post.text.isNotEmpty()) Text(post.text, color = Muted, fontSize = 14.sp)
            Hint(DateUtils.getRelativeTimeSpanString(post.date).toString())
            ReactionBar(post.id, report)
            PostTools(post, report)
            Replies(post, report)
        }
        if (post.mine) {
            val erase = R.string.delete to { act("unpost", JSONObject().put("post", post.id), report) }
            if (post.activity) More(erase) else More(R.string.fe_edit to { editing = true }, erase)
        }
        else More(
            R.string.pro_report to { act("report", JSONObject().put("id", post.author.id).put("post", post.id), report) },
            R.string.pro_block to { act("block", JSONObject().put("id", post.author.id), report) },
        )
    }
}

@Composable
private fun PersonRow(person: Member, onOpen: (() -> Unit)? = null, buttons: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth().then(if (onOpen != null) Modifier.clickable(onClick = onOpen) else Modifier), verticalAlignment = Alignment.CenterVertically) {
        Photo(person)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(person.name, color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Account.social?.optJSONObject("moods")?.optJSONObject(person.id)?.let { Hint((it.optString("emoji") + " " + it.optString("text")).trim(), Ink) }
            val best = Account.weekOf[person.id]
            if (best == null) Hint("@" + person.handle)
            else Text((if (best.video) "▶ " else "♫ ") + best.title, color = accent, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        buttons()
    }
}

@Composable
private fun Friends(report: (String?) -> Unit) {
    var query by remember { mutableStateOf("") }
    var found by remember { mutableStateOf<List<Member>?>(null) }
    fun search() = Account.search(query) { people, message ->
        report(message)
        found = people.takeIf { message == null }
    }
    var opened by remember { mutableStateOf<Member?>(null) }
    opened?.let { FriendDialog(it.id, it.name) { opened = null } }
    var advising by remember { mutableStateOf<Member?>(null) }
    advising?.let { AdviseDialog(it) { advising = null } }
    fun on(action: String, person: Member): () -> Unit = { act(action, JSONObject().put("id", person.id), report) { if (found != null) search() } }

    ProCard {
        OutlinedTextField(query, { query = it.lowercase() }, singleLine = true, label = { Text(stringResource(R.string.pro_search)) }, modifier = Modifier.fillMaxWidth())
        Button(enabled = query.length >= 3, onClick = { search() }) { Text(stringResource(R.string.pro_go)) }
        found?.forEach { person ->
            PersonRow(person) {
                when (person.link) {
                    "friend" -> Hint(stringResource(R.string.pro_friends))
                    "asked" -> Hint(stringResource(R.string.pro_asked))
                    else -> Button(onClick = on("ask", person)) { Text(stringResource(if (person.link == "asks") R.string.pro_accept else R.string.pro_add)) }
                }
            }
        }
        if (found?.isEmpty() == true) Hint(stringResource(R.string.pro_nobody))
    }
    if (Account.incoming.isNotEmpty()) ProCard {
        Hint(stringResource(R.string.pro_incoming))
        Account.incoming.forEach { person ->
            PersonRow(person) {
                TextButton(onClick = on("remove", person)) { Text(stringResource(R.string.pro_refuse)) }
                Button(onClick = on("accept", person)) { Text(stringResource(R.string.pro_accept)) }
            }
        }
    }
    ProCard {
        Hint(stringResource(R.string.pro_mine))
        if (Account.friends.isEmpty()) Hint(stringResource(R.string.pro_none))
        Account.friends.forEach { person ->
            PersonRow(person, onOpen = { opened = person }) {
                if (Account.social != null) IconButton(onClick = { advising = person }) { Icon(Icons.Rounded.Favorite, stringResource(R.string.so_advise), tint = accent) }
                More(R.string.pro_remove to on("remove", person), R.string.pro_report to on("report", person), R.string.pro_block to on("block", person)) }
        }
    }
    if (Account.outgoing.isNotEmpty()) ProCard {
        Hint(stringResource(R.string.pro_outgoing))
        Account.outgoing.forEach { person -> PersonRow(person) { TextButton(onClick = on("remove", person)) { Text(stringResource(R.string.cancel)) } } }
    }
    if (Account.blocked.isNotEmpty()) ProCard {
        Hint(stringResource(R.string.pro_blocked))
        Account.blocked.forEach { person -> PersonRow(person) { TextButton(onClick = on("unblock", person)) { Text(stringResource(R.string.pro_unblock)) } } }
    }
}

@Composable
private fun AccountTab(report: (String?) -> Unit) {
    var confirm by remember { mutableStateOf(false) }
    var current by remember { mutableStateOf("") }
    var fresh by remember { mutableStateOf("") }
    var address by remember { mutableStateOf("") }
    var notice by remember { mutableStateOf<String?>(null) }
    val changed = stringResource(R.string.pro_changed)
    val sent = stringResource(R.string.pro_email_sent)
    fun change(action: String, values: JSONObject, success: String) {
        notice = null
        Account.call(action, values.put("current", current)) { _, message ->
            report(message)
            if (message == null) {
                notice = success
                current = ""
                fresh = ""
                address = ""
            }
        }
    }
    ProfileForm()
    TopsConsent(report)
    ProCard {
        Text(stringResource(R.string.pro_security), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold)
        Hint(Account.email)
        Secret(current, R.string.pro_current) { current = it }
        Secret(fresh, R.string.pro_new_password) { fresh = it }
        Button(enabled = current.isNotEmpty() && fresh.isNotEmpty(), onClick = { change("password", JSONObject().put("password", fresh), changed) }) { Text(stringResource(R.string.pro_change)) }
        OutlinedTextField(address, { address = it }, label = { Text(stringResource(R.string.pro_new_email)) }, singleLine = true,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email), modifier = Modifier.fillMaxWidth())
        Button(enabled = current.isNotEmpty() && address.isNotBlank(), onClick = { change("change_email", JSONObject().put("email", address), sent) }) { Text(stringResource(R.string.pro_change_email)) }
        notice?.let { Hint(it, accent) }
    }
    ProCard {
        TextButton(onClick = { Account.call("logout", JSONObject().put("everywhere", true)) }) { Text(stringResource(R.string.pro_everywhere)) }
        TextButton(onClick = { Account.call("logout") }) { Text(stringResource(R.string.pro_logout)) }
        TextButton(onClick = { confirm = true }) { Text(stringResource(R.string.pro_delete), color = Color(0xFFE5484D)) }
        Hint(stringResource(R.string.pro_delete_text))
    }
    if (confirm) AlertDialog(
        onDismissRequest = { confirm = false },
        text = { Text(stringResource(R.string.pro_delete_ask)) },
        confirmButton = { TextButton(onClick = { confirm = false; Account.call("delete") { _, message -> report(message) } }) { Text(stringResource(R.string.pro_delete)) } },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text(stringResource(R.string.cancel)) } },
    )
}
