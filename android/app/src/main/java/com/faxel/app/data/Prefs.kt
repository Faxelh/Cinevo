package com.faxel.app.data

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.mutableStateOf
import org.json.JSONArray
import org.json.JSONObject

/** Chaque réglage s'inscrit ici tout seul et est relu au démarrage : aucun ne peut plus être oublié. */
interface StoredPref { fun load(p: SharedPreferences) }
val storedPrefs = mutableListOf<StoredPref>()

class StringPref(private val key: String, default: String) : StoredPref {
    init { storedPrefs += this }

    private val state = mutableStateOf(default)
    var value: String
        get() = state.value
        set(v) {
            state.value = v
            Prefs.prefs.edit().putString(key, v).apply()
        }

    override fun load(p: SharedPreferences) {
        state.value = p.getString(key, state.value) ?: state.value
    }
}

class FloatPref(private val key: String, default: Float) : StoredPref {
    init { storedPrefs += this }

    private val state = mutableStateOf(default)
    var value: Float
        get() = state.value
        set(v) {
            state.value = v
            Prefs.prefs.edit().putFloat(key, v).apply()
        }

    override fun load(p: SharedPreferences) {
        state.value = p.getFloat(key, state.value)
    }
}

class BoolPref(private val key: String, default: Boolean) : StoredPref {
    init { storedPrefs += this }

    private val state = mutableStateOf(default)
    var value: Boolean
        get() = state.value
        set(v) {
            state.value = v
            Prefs.prefs.edit().putBoolean(key, v).apply()
        }

    override fun load(p: SharedPreferences) {
        state.value = p.getBoolean(key, state.value)
    }
}

data class WebLink(val url: String, val title: String)

/** Réglages de l'interface (ceux du moteur restent en Python : op_settings). */
object Prefs {
    lateinit var prefs: SharedPreferences

    /** Contexte de l'app : sert à lire les textes traduits hors des écrans Compose. */
    lateinit var appContext: Context

    /** « cinevo », « system » (lecteur du téléphone) ou « vlc ». */
    val videoPlayer = StringPref("videoPlayer", "cinevo")
    val defaultMedia = StringPref("defaultMedia", "video")
    /** IMC : la taille (cm) est retenue, le poids jamais. Unités : « », « metric » ou « imperial ». */
    val bodyHeight = FloatPref("bodyHeight", 0f)
    val bodyUnits = StringPref("bodyUnits", "")
    val defaultQuality = StringPref("defaultQuality", "Meilleure")
    val accent = StringPref("accent", "0EA5E9")
    val appFont = StringPref("appFont", "default")
    /** Couleur du texte des sous-titres (white, yellow, cyan, green, pink, orange). */
    val subtitleColor = StringPref("subtitleColor", "white")
    val theme = StringPref("theme", "dark")
    val askDownload = BoolPref("askDownload", true)
    /** « Vidéo ou audio ? » avant chaque téléchargement du navigateur et de la recherche. */
    val askFormat = BoolPref("askFormat", true)
    /** Bulle flottante des sons par-dessus les autres apps (comme dans Music). */
    val floatingBubble = BoolPref("floatingBubble", false)
    /** Téléchargement programmé : la file attend le Wi-Fi, la charge ou la nuit (22 h – 7 h). */
    val downloadWifiOnly = BoolPref("downloadWifiOnly", false)
    val downloadChargeOnly = BoolPref("downloadChargeOnly", false)
    val downloadNightOnly = BoolPref("downloadNightOnly", false)
    val oneTapShare = BoolPref("oneTapShare", false)
    val autoSubtitles = BoolPref("autoSubtitles", true)
    /** Sous-titres IA : décrire les sons de la scène ([Acclamations], [Rires]…). */
    val subtitleSounds = BoolPref("subtitleSounds", true)
    val autoPip = BoolPref("autoPip", true)
    val askedStorage = BoolPref("askedStorage", false)
    /** Site ouvert avec le navigateur et chaque nouvel onglet (vide : la page des sites). */
    val homePage = StringPref("homePage", "")
    /** À la fin d'une vidéo, la suivante de la liste démarre (compte à rebours). */
    val autoNextVideo = BoolPref("autoNextVideo", true)
    /** « Où en étais-je ? » : rappel proposé après trois jours. */
    val recallOffer = BoolPref("recallOffer", true)
    /** « Mains libres » : ordres à la voix dans le lecteur, micro ouvert seulement pendant une vidéo affichée. */
    val handsFree = BoolPref("handsFree", false)
    /** « Alerte flashs » : passages qui clignotent signalés et assombris. */
    val flashAlert = BoolPref("flashAlert", false)
    /** « Voix claire » : dialogues renforcés, sons forts adoucis pendant la lecture. */
    val clearVoice = BoolPref("clearVoice", false)
    /** « Séance à deux » proposée dans le menu du lecteur. */
    val watchParty = BoolPref("watchParty", true)
    /** « De téléphone à téléphone » : rien n'écoute tant qu'un envoi n'est pas ouvert. */
    val nearSend = BoolPref("nearSend", true)
    /** « Reprise partout » allumée (le reste est gardé par le moteur). */
    val deviceLink = BoolPref("deviceLink", false)
    val searchEngine = StringPref("searchEngine", "google")
    val playerCover = StringPref("playerCover", "cassette")
    val playerBackground = StringPref("playerBackground", "artwork")
    val playerBackgroundPhoto = StringPref("playerBackgroundPhoto", "")
    val visualizerStyle = StringPref("visualizerStyle", "bars")
    /** Changement automatique : "0" manuel, "-1" à chaque morceau, sinon des secondes. */
    val autoCover = StringPref("autoCover", "0")
    val autoVisualizer = StringPref("autoVisualizer", "0")
    val autoBackground = StringPref("autoBackground", "0")
    val profilePhoto = StringPref("profilePhoto", "")
    val profileName = StringPref("profileName", "")
    val profilePseudo = StringPref("profilePseudo", "")
    val profileBio = StringPref("profileBio", "")
    /** « Mon espace » : garder l'historique de lecture. */
    val keepHistory = BoolPref("keepHistory", true)
    val playerAnimations = BoolPref("playerAnimations", true)
    val dimPlayerBackground = BoolPref("dimPlayerBackground", true)
    /** Pochette cachée dans le lecteur : le fond (ta photo) se voit en entier. */
    val hideCover = BoolPref("hideCover", false)
    /** Mise en forme soignée des sous-titres (deux lignes, typographie, minutage). */
    val subtitlePolish = BoolPref("subtitlePolish", true)
    /** Sous-titres transcrits par Whisper (en ligne, clé OpenAI du doublage). */
    val subtitleWhisper = BoolPref("subtitleWhisper", false)
    /** Relecture IA des sous-titres générés (clé OpenAI du doublage). */
    val subtitleReview = BoolPref("subtitleReview", false)
    val visualizerPermissionAsked = BoolPref("visualizerPermissionAsked", false)
    /** Taille du titre de l'accueil, réglable comme sur iPhone. */
    /** Tuiles de l'accueil, dans l'ordre choisi (ui/HomeTools.kt). */
    val homeTools = StringPref("homeTools", "Download,Library,Browser,Settings,Compress,Convert,Cleanup")
    val homeTitleSize = FloatPref("homeTitleSize", 22f)
    val textScale = FloatPref("textScale", 1f)
    val subtitleTextSize = FloatPref("subtitleTextSize", 18f)
    /** Style des sous-titres (styles tout faits, police, fond, contour, position). */
    val subtitlePreset = StringPref("subtitlePreset", "netflix")
    val subtitleFontName = StringPref("subtitleFontName", "system")
    val subtitleBold = BoolPref("subtitleBold", true)
    val subtitleBgOpacity = FloatPref("subtitleBgOpacity", 0f)
    val subtitleOutline = FloatPref("subtitleOutline", 1.4f)
    val subtitlePosition = StringPref("subtitlePosition", "bottom")
    val subtitleMargin = FloatPref("subtitleMargin", 0f)
    /** Lisibilité automatique : fond discret quand l'image est claire derrière les sous-titres. */
    val subtitleAutoContrast = BoolPref("subtitleAutoContrast", true)
    /** Mode apprentissage : pause automatique à la fin de chaque réplique. */
    val pauseAfterCue = BoolPref("pauseAfterCue", false)
    /** Le mot en cours de la réplique s'illumine. */
    val subtitleWordFollow = BoolPref("subtitleWordFollow", false)

    /** Mode nuit du lecteur vidéo : 0 = normal, jusqu'à 0,85 = très sombre. */
    fun videoNight(): Float = prefs.getFloat("videoNight", 0f)

    fun setVideoNight(value: Float) {
        prefs.edit().putFloat("videoNight", value).apply()
    }

    val bookmarks = mutableStateOf<List<WebLink>>(emptyList())
    val history = mutableStateOf<List<WebLink>>(emptyList())

    val accents = listOf("0EA5E9", "2563EB", "FF2D60", "FF9500", "FFCC00", "34C759", "00C7BE", "A855F7")

    fun init(context: Context) {
        appContext = context.applicationContext
        prefs = context.getSharedPreferences("faxel", Context.MODE_PRIVATE)
        // Bleu ciel par défaut : les anciennes couleurs par défaut (violets, bleu foncé) sont remplacées.
        if (prefs.getString("accent", null)?.uppercase()?.let { it in setOf("7C5CFF", "BF5AF2", "5E5CE6", "1D4ED8") } == true) {
            prefs.edit().putString("accent", "0EA5E9").apply()
        }
        // « Faxel » était le nom de départ pour tout le monde : chacun retrouve le sien, ou aucun.
        if (!prefs.getBoolean("ownNameOnly", false)) {
            val edit = prefs.edit().putBoolean("ownNameOnly", true)
            if (prefs.getString("profileName", "") == "Faxel") edit.remove("profileName")
            edit.apply()
        }
        storedPrefs.forEach { it.load(prefs) }
        LinkedFolders.load()
        bookmarks.value = readLinks("bookmarks")
        history.value = readLinks("history")
    }

    private fun readLinks(key: String): List<WebLink> = runCatching {
        JSONArray(prefs.getString(key, "[]")).objects().map { WebLink(it.str("url"), it.str("title")) }
    }.getOrDefault(emptyList())

    private fun writeLinks(key: String, links: List<WebLink>) {
        val array = JSONArray()
        links.forEach { array.put(JSONObject().put("url", it.url).put("title", it.title)) }
        prefs.edit().putString(key, array.toString()).apply()
    }

    fun isBookmarked(url: String) = bookmarks.value.any { it.url == url }

    fun toggleBookmark(url: String, title: String) {
        bookmarks.value = if (isBookmarked(url)) bookmarks.value.filter { it.url != url }
        else listOf(WebLink(url, title.ifBlank { url })) + bookmarks.value
        writeLinks("bookmarks", bookmarks.value)
    }

    fun removeBookmark(url: String) {
        bookmarks.value = bookmarks.value.filter { it.url != url }
        writeLinks("bookmarks", bookmarks.value)
    }

    fun visit(url: String, title: String) {
        if (url.startsWith("about:") || url.isBlank()) return
        history.value = (listOf(WebLink(url, title.ifBlank { url })) + history.value.filter { it.url != url }).take(300)
        writeLinks("history", history.value)
    }

    fun clearHistory() {
        history.value = emptyList()
        writeLinks("history", emptyList())
    }
}

/** Texte traduit, utilisable partout (écrans Compose comme code de fond). */
fun str(id: Int, vararg args: Any): String =
    if (args.isEmpty()) Prefs.appContext.getString(id) else Prefs.appContext.getString(id, *args)
