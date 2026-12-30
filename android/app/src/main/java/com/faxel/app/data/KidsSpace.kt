package com.faxel.app.data

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.util.UUID

/**
 * Espace enfant : seulement les vidéos choisies, pendant la durée choisie ; un code pour en sortir.
 * Gardé quand l'app est fermée : la rouvrir ramène dans l'Espace enfant.
 */
object KidsSpace {
    data class Item(val path: String, val title: String, val thumbnail: String?)

    var active by mutableStateOf(false)
        private set
    /** Secondes ; null : pas de limite. */
    var remaining by mutableStateOf<Double?>(null)
        private set
    var items by mutableStateOf<List<Item>>(emptyList())
        private set
    /** Minutes ; 0 : pas de limite. */
    var limit by mutableStateOf(30)
        private set
    var hasCode by mutableStateOf(false)
        private set

    private var watched = 0.0
    private var salt = ""
    private var digest = ""
    private var fails = 0
    private var blocked = 0L
    private var savedAt = 0L
    private var loaded = false
    private lateinit var context: Context

    fun load(from: Context) {
        if (loaded) return
        loaded = true
        context = from.applicationContext
        val text = context.getSharedPreferences("kids", Context.MODE_PRIVATE).getString("space", null)
        val root = runCatching { JSONObject(text ?: "{}") }.getOrDefault(JSONObject())
        val list = root.optJSONArray("items") ?: JSONArray()
        items = (0 until list.length()).mapNotNull { list.optJSONObject(it) }.map { Item(it.optString("path"), it.optString("title"), it.optString("thumbnail").ifBlank { null }) }
        limit = root.optInt("limit", 30)
        watched = root.optDouble("watched", 0.0)
        salt = root.optString("salt")
        digest = root.optString("digest")
        fails = root.optInt("fails")
        blocked = root.optLong("blocked")
        hasCode = digest.isNotEmpty()
        active = root.optBoolean("active")
        remaining = KidsRules.remaining(limit, watched)
    }

    private fun save() {
        savedAt = System.currentTimeMillis()
        val list = JSONArray()
        items.forEach { list.put(JSONObject().put("path", it.path).put("title", it.title).put("thumbnail", it.thumbnail ?: "")) }
        val root = JSONObject().put("items", list).put("limit", limit).put("watched", watched).put("salt", salt).put("digest", digest)
            .put("fails", fails).put("blocked", blocked).put("active", active)
        context.getSharedPreferences("kids", Context.MODE_PRIVATE).edit().putString("space", root.toString()).apply()
    }

    fun toggle(entry: Entry) {
        items = if (items.any { it.path == entry.path }) items.filter { it.path != entry.path } else items + Item(entry.path, entry.title, entry.thumbnail)
        save()
    }

    @JvmName("changeLimit")
    fun setLimit(minutes: Int) {
        limit = minutes
        save()
    }

    private fun print(code: String): String {
        val sha = MessageDigest.getInstance("SHA-256")
        var value = (salt + code).toByteArray()
        repeat(60_000) { value = sha.digest(value) }
        return value.joinToString("") { "%02x".format(it) }
    }

    /** Le code n'est jamais gardé, seulement son empreinte salée. */
    fun setCode(code: String) {
        salt = UUID.randomUUID().toString()
        digest = print(code)
        fails = 0
        blocked = 0L
        hasCode = true
        save()
    }

    fun start() {
        if (!hasCode || items.isEmpty()) return
        watched = 0.0
        active = true
        remaining = KidsRules.remaining(limit, 0.0)
        save()
    }

    /** Secondes d'attente après trop d'erreurs. */
    fun blockedFor(): Int = ((blocked - System.currentTimeMillis() + 999) / 1000).toInt().coerceAtLeast(0)

    /** Vrai si le code est bon : on sort. */
    fun leave(code: String): Boolean {
        if (blockedFor() > 0) return false
        if (print(code) != digest) {
            fails++
            blocked = System.currentTimeMillis() + (KidsRules.wait(fails) * 1000).toLong()
            save()
            return false
        }
        finish()
        return true
    }

    /** Aussi appelé quand le code du téléphone a été vérifié (code oublié). */
    fun finish() {
        active = false
        fails = 0
        blocked = 0L
        save()
    }

    /** Temps vraiment regardé. Vrai quand il n'en reste plus. */
    fun watched(gap: Double): Boolean {
        watched += KidsRules.counted(gap)
        val left = KidsRules.remaining(limit, watched)
        remaining = left
        if (System.currentTimeMillis() - savedAt > 5_000 || left == 0.0) save()
        return left == 0.0
    }
}
