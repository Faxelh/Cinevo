package com.faxel.app.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.net.Uri
import android.util.Base64
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import com.faxel.app.R
import com.faxel.app.engine.Engine
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream

/** Une personne de Cinevo Pro. `link` : « friend », « asked » (demande envoyée), « asks » (reçue), ou vide. */
class Member(value: JSONObject) {
    val id: String = value.optString("id")
    val handle: String = value.optString("handle")
    val name: String = value.optString("name")
    val bio: String = value.optString("bio")
    val link: String = if (value.isNull("link")) "" else value.optString("link")
    val avatar: ImageBitmap? = value.optString("avatar").takeIf { it.isNotEmpty() }?.let { text ->
        runCatching { Base64.decode(text, Base64.DEFAULT).let { BitmapFactory.decodeByteArray(it, 0, it.size)?.asImageBitmap() } }.getOrNull()
    }
}

class FriendPost(value: JSONObject) {
    val id: String = value.optString("id")
    val activity: Boolean = value.optString("kind") == "activity"
    val title: String = value.optString("title")
    val video: Boolean = value.optBoolean("video")
    val stars: Int = value.optInt("stars").coerceIn(0, 5)
    val text: String = value.optString("text")
    val date: Long = value.optLong("date") * 1000
    val mine: Boolean = value.optBoolean("mine")
    val author: Member = Member(value.getJSONObject("author"))
}

/** Un titre souvent lu, par une personne ou par le cercle d'amis. */
class TopTitle(value: JSONObject, video: Boolean? = null) {
    val title: String = value.optString("title")
    val video: Boolean = video ?: value.optBoolean("video")
    val seconds: Double = value.optDouble("seconds", 0.0)
    val plays: Int = value.optInt("plays")
    val names: List<String> = value.optJSONArray("names").let { list -> List(list?.length() ?: 0) { list!!.optString(it) } }
}

/** Ce qu'un ami (ou soi-même) montre : ses titres des 30 derniers jours. */
class FriendTaste(value: JSONObject) {
    val member = Member(value)
    val share: Boolean = value.optBoolean("share")
    val since: Long = value.optLong("since") * 1000
    val audio: Double = value.optDouble("audio", 0.0)
    val video: Double = value.optDouble("video_seconds", 0.0)
    val days: List<Double> = value.optJSONArray("days").let { list -> List(list?.length() ?: 0) { list!!.optDouble(it, 0.0) } }
    val songs = tops(value.optJSONArray("songs"), false)
    val videos = tops(value.optJSONArray("videos"), true)
    val match: Int? = if (value.isNull("match")) null else value.optInt("match")
    val common: List<String> = value.optJSONArray("common").let { list -> List(list?.length() ?: 0) { list!!.optString(it) } }
}

private fun tops(list: JSONArray?, video: Boolean?): List<TopTitle> = List(list?.length() ?: 0) { TopTitle(list!!.getJSONObject(it), video) }

/**
 * Le compte Cinevo Pro, facultatif : sans compte, rien ne part sur le réseau. La session est gardée avec les clés
 * privées de l'app (jamais sauvegardées dans le cloud) ; le mot de passe n'est jamais enregistré.
 */
object Account {
    private const val SESSION = "cinevoProSession"

    var signed by mutableStateOf(false)
        private set
    var profile by mutableStateOf<Member?>(null)
        private set
    var shareActivity by mutableStateOf(false)
        private set
    var email by mutableStateOf("")
        private set
    var requests by mutableIntStateOf(0)
        private set
    var loaded by mutableStateOf(false)
        private set
    var friends by mutableStateOf<List<Member>>(emptyList())
        private set
    var incoming by mutableStateOf<List<Member>>(emptyList())
        private set
    var outgoing by mutableStateOf<List<Member>>(emptyList())
        private set
    var blocked by mutableStateOf<List<Member>>(emptyList())
        private set
    var posts by mutableStateOf<List<FriendPost>>(emptyList())
        private set
    /** Tops de la semaine : du cercle, et de chaque ami (par identifiant). */
    var shareTop by mutableStateOf(false)
        private set
    var weekTop by mutableStateOf<List<TopTitle>>(emptyList())
        private set
    var weekOf by mutableStateOf<Map<String, TopTitle>>(emptyMap())
        private set
    /** Réactions, humeurs, conseils et classement ; null tant que le serveur ne les propose pas. */
    var social by mutableStateOf<JSONObject?>(null)
        private set
    private var restored = false

    /** `done` reçoit la réponse, et le message d'erreur à montrer s'il y en a un. */
    fun call(action: String, values: JSONObject = JSONObject(), done: (JSONObject, String?) -> Unit = { _, _ -> }) {
        Engine.fire("account", values.put("do", action)) { result ->
            if (result.has("session")) Secrets.set(SESSION, result.optString("session"))
            if (result.has("signed")) {
                signed = result.optBoolean("signed")
                email = result.optString("email")
                if (!signed) clear()
            }
            if (result.has("profile")) {
                val found = result.optJSONObject("profile")
                profile = found?.let { Member(it) }
                // Aucun nom choisi sur ce téléphone : celui du compte sert partout (accueil, vœux…).
                profile?.name?.takeIf { it.isNotBlank() && Prefs.profileName.value.isBlank() }?.let { Prefs.profileName.value = it }
                shareActivity = found?.optBoolean("share_activity") ?: false
                requests = result.optInt("requests")
                loaded = true
            }
            done(result, message(result.optString("failure").ifEmpty { if (result.has("error")) "serveur" else "" }))
        }
    }

    private fun clear() {
        profile = null
        friends = emptyList()
        incoming = emptyList()
        outgoing = emptyList()
        blocked = emptyList()
        posts = emptyList()
        weekTop = emptyList()
        weekOf = emptyMap()
        shareTop = false
        social = null
        requests = 0
        loaded = false
    }

    /** Reprend la session gardée, une fois par ouverture de l'app. */
    fun restore(done: (String?) -> Unit = {}) {
        val session = Secrets.get(SESSION) ?: return done(null)
        signed = true
        if (restored) return call("me") { _, error -> done(error) }
        call("restore", JSONObject().put("session", session)) { _, error ->
            restored = error == null
            done(error)
        }
    }

    private fun people(list: JSONArray?): List<Member> = List(list?.length() ?: 0) { Member(list!!.getJSONObject(it)) }

    fun loadFriends(done: (String?) -> Unit = {}) = call("friends") { result, error ->
        if (error == null) {
            friends = people(result.optJSONArray("friends"))
            incoming = people(result.optJSONArray("incoming"))
            outgoing = people(result.optJSONArray("outgoing"))
            blocked = people(result.optJSONArray("blocked"))
            requests = incoming.size
        }
        done(error)
    }

    fun loadFeed(done: (String?) -> Unit = {}) = call("feed") { result, error ->
        if (error == null) posts = result.optJSONArray("posts").let { list -> List(list?.length() ?: 0) { FriendPost(list!!.getJSONObject(it)) } }
        done(error)
    }

    fun loadCircle(done: (String?) -> Unit = {}) = call("circle") { result, error ->
        if (error == null) {
            wantTops(result.optBoolean("share"))
            weekTop = tops(result.optJSONArray("top"), null)
            val people = result.optJSONObject("friends")
            weekOf = people?.keys()?.asSequence()?.associateWith { TopTitle(people.getJSONObject(it)) }.orEmpty()
            syncTops()
        }
        done(error)
    }

    private var laterTitles by mutableStateOf<List<String>?>(null)

    /** Titres repérés chez ses amis, gardés sur l'appareil, le plus récent d'abord. */
    val later: List<String>
        get() = laterTitles ?: runCatching {
            JSONArray(Prefs.prefs.getString("accountLater", "[]")).let { list -> List(list.length()) { list.getString(it) } }
        }.getOrDefault(emptyList())

    fun keep(title: String, on: Boolean) {
        val titles = ((if (on) listOf(title) else emptyList()) + later.filter { it != title }).take(100)
        laterTitles = titles
        Prefs.prefs.edit().putString("accountLater", JSONArray(titles).toString()).apply()
    }

    /** Date de la dernière nouvelle lue (réactions et réponses à ses avis). */
    var newsSeen: Long
        get() = Prefs.prefs.getLong("accountNewsSeen", 0L)
        set(value) = Prefs.prefs.edit().putLong("accountNewsSeen", value).apply()

    fun loadSocial() = call("social") { result, error -> if (error == null) social = result }

    /** Réagir, donner son humeur, conseiller un titre… puis relire ce qui a changé. */
    fun exchange(action: String, values: JSONObject, done: (String?) -> Unit) = call(action, values) { _, error ->
        if (error == null) loadSocial()
        done(error)
    }

    private fun wantTops(on: Boolean) {
        shareTop = on
        Prefs.prefs.edit().putBoolean("accountTops", on).apply()
    }

    /** Ce que la personne accepte de montrer. Arrêter efface tout du serveur. */
    fun setShareTop(on: Boolean, done: (String?) -> Unit) = call("share_top", JSONObject().put("on", on)) { result, error ->
        if (error == null) {
            wantTops(result.optBoolean("share"))
            if (shareTop) syncTops(true) { loadCircle() } else loadCircle()
        }
        done(error)
    }

    /** Envoie les titres et le temps passé (30 jours), dix minutes au moins après le dernier envoi. */
    fun syncTops(force: Boolean = false, done: (String?) -> Unit = {}) {
        val now = System.currentTimeMillis()
        if (profile == null || !shareTop || (!force && now - Prefs.prefs.getLong("accountTopsSent", 0L) < 600_000)) return done(null)
        Prefs.prefs.edit().putLong("accountTopsSent", now).apply()
        val events = JSONArray()
        MySpace.journal.events.forEach { events.put(JSONObject().put("title", it.title).put("video", it.video).put("start", it.start).put("seconds", it.seconds)) }
        call("plays", JSONObject().put("events", events)) { _, error -> done(error) }
    }

    /** À l'ouverture de l'app, seulement si la personne montre ses tops : ses amis voient des titres récents. */
    fun keepTopsFresh() {
        if (Prefs.prefs.getBoolean("accountTops", false)) restore { if (it == null && signed) loadCircle() }
    }

    fun taste(id: String, done: (FriendTaste?, String?) -> Unit) =
        call("friend", JSONObject().put("id", id)) { result, error -> done(if (error == null) FriendTaste(result) else null, error) }

    fun search(text: String, done: (List<Member>, String?) -> Unit) =
        call("search", JSONObject().put("q", text)) { result, error -> done(people(result.optJSONArray("people")), error) }

    fun share(title: String, video: Boolean, stars: Int, text: String, done: (String?) -> Unit) =
        call("post", JSONObject().put("kind", "review").put("title", title).put("video", video).put("stars", stars).put("text", text)) { _, error -> done(error) }

    fun startSharing() = Prefs.prefs.edit().putLong("accountActivityUntil", System.currentTimeMillis()).apply()

    /** Ce qui a été regardé depuis la dernière fois (une minute au moins), si la personne l'a demandé. Les titres seulement. */
    fun shareRecent() {
        if (profile == null || !shareActivity) return
        val since = Prefs.prefs.getLong("accountActivityUntil", 0L)
        startSharing()
        if (since <= 0) return
        MySpace.journal.events.filter { it.start * 1000 > since && it.seconds >= 60 }.take(5).forEach {
            call("post", JSONObject().put("kind", "activity").put("title", it.title).put("video", it.video))
        }
    }

    /** La photo de profil, réduite à une vignette. */
    fun avatar(context: Context): String = runCatching {
        val address = Prefs.profilePhoto.value.takeIf { it.isNotBlank() } ?: return ""
        val uri = Uri.parse(address)
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        val options = BitmapFactory.Options().apply { inSampleSize = maxOf(1, minOf(bounds.outWidth, bounds.outHeight) / 256) }
        val photo = context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) } ?: return ""
        val side = 128f
        val ratio = maxOf(side / photo.width, side / photo.height)
        val small = Bitmap.createBitmap(side.toInt(), side.toInt(), Bitmap.Config.ARGB_8888)
        val left = (side - photo.width * ratio) / 2
        val top = (side - photo.height * ratio) / 2
        Canvas(small).drawBitmap(photo, null, RectF(left, top, left + photo.width * ratio, top + photo.height * ratio), Paint(Paint.FILTER_BITMAP_FLAG))
        val out = ByteArrayOutputStream()
        small.compress(Bitmap.CompressFormat.JPEG, 60, out)
        Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP).takeIf { it.length <= 24_000 } ?: ""
    }.getOrDefault("")

    private fun message(code: String): String? = when (code) {
        "" -> null
        "reseau" -> str(R.string.pro_f_reseau)
        "identifiants" -> str(R.string.pro_f_identifiants)
        "a_confirmer" -> str(R.string.pro_f_a_confirmer)
        "deja_inscrit" -> str(R.string.pro_f_deja_inscrit)
        "mot_de_passe" -> str(R.string.pro_f_mot_de_passe)
        "email" -> str(R.string.pro_f_email)
        "patience", "trop" -> str(R.string.pro_f_patience)
        "conditions" -> str(R.string.pro_f_conditions)
        "pseudo_pris" -> str(R.string.pro_f_pseudo_pris)
        "pseudo_invalide" -> str(R.string.pro_f_pseudo_invalide)
        "introuvable" -> str(R.string.pro_f_introuvable)
        "lien" -> str(R.string.pro_f_lien)
        "lien_expire" -> str(R.string.pro_f_lien_expire)
        "meme_mot_de_passe" -> str(R.string.pro_f_meme_mot_de_passe)
        "suspendu" -> str(R.string.pro_f_suspendu)
        "connexion" -> str(R.string.pro_f_connexion)
        else -> str(R.string.pro_f_serveur)
    }
}
