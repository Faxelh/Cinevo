package com.faxel.app.data

import android.os.Build
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.faxel.app.engine.Engine
import org.json.JSONObject

/**
 * Appareils associés et « Reprise partout », en Wi-Fi local. Le travail (chiffrement, réseau) est fait par le moteur
 * (link.py), le même sur les trois systèmes ; ici, on dit seulement quand se réveiller et ce qui est regardé.
 */
object DeviceLink {
    data class Peer(val id: String, val name: String, val seen: Double)
    data class Mark(val position: Double, val name: String, val audio: String, val subtitles: String)

    var isOn by mutableStateOf(Prefs.deviceLink.value)
        private set
    var name by mutableStateOf("")
        private set
    var peers by mutableStateOf<List<Peer>>(emptyList())
        private set
    var code by mutableStateOf("")
        private set
    var codeLeft by mutableStateOf(0)
        private set
    var busy by mutableStateOf(false)
        private set

    private var lastMark: Pair<String, Long>? = null
    private var nextSync = 0L
    private var asleep = true

    /** Appelé par la boucle du moteur, app à l'écran ou non. Rien si la fonction est éteinte. */
    fun tick(foreground: Boolean, openedAt: Long) {
        if (!isOn) return
        val now = System.currentTimeMillis()
        if (!foreground) {
            if (!asleep) {
                asleep = true
                send(JSONObject().put("do", "sleep"))
            }
        } else if (now > openedAt + 10_000 && (asleep || now > nextSync)) {
            asleep = false
            nextSync = now + 60_000
            sync()
        }
    }

    fun sync(done: (Int) -> Unit = {}) {
        if (isOn) send(JSONObject().put("do", "sync")) { done(it.optInt("reached")) }
    }

    fun refresh() = send(JSONObject())
    fun set(on: Boolean? = null, name: String? = null) = send(JSONObject().put("do", "set").also { v -> on?.let { v.put("on", it) }; name?.let { v.put("name", it) } })
    fun showCode() = send(JSONObject().put("do", "code"))
    fun hideCode() = send(JSONObject().put("do", "cancel"))
    fun forget(peer: Peer) = send(JSONObject().put("do", "forget").put("peer", peer.id))

    /** Nom de l'appareil trouvé, ou null (et si le code n'était pas complet). */
    fun join(text: String, done: (String?, Boolean) -> Unit) {
        busy = true
        send(JSONObject().put("do", "join").put("code", text)) {
            busy = false
            done(it.optString("joined").ifBlank { null }, it.optString("failed") == "code")
        }
    }

    /** Note où on en est (secondes). `now` : pause, fermeture ou fin ; sinon toutes les 30 secondes au plus. */
    fun mark(path: String, position: Double, duration: Double, audio: String, subtitles: String, now: Boolean) {
        if (!isOn) return
        val time = System.currentTimeMillis()
        if (!now && lastMark?.let { it.first == path && time - it.second < 30_000 } == true) return
        lastMark = path to time
        send(JSONObject().put("do", "mark").put("path", path).put("position", position).put("duration", duration).put("audio", audio).put("subtitles", subtitles)) {
            if (now) sync()
        }
    }

    /** Un autre appareil est-il allé ailleurs dans cette vidéo depuis ? */
    fun newer(path: String, duration: Double, since: Double, done: (Mark) -> Unit) {
        if (!isOn) return
        send(JSONObject().put("do", "newer").put("path", path).put("duration", duration).put("since", since)) { result ->
            result.optJSONObject("mark")?.let { done(Mark(it.optDouble("position", 0.0), it.optString("name"), it.optString("audio"), it.optString("subtitles"))) }
        }
    }

    private fun send(values: JSONObject, done: (JSONObject) -> Unit = {}) {
        Engine.fire("link", values.put("device", Build.MODEL ?: "Android")) { result ->
            apply(result)
            done(result)
        }
    }

    private fun apply(result: JSONObject) {
        val list = result.optJSONArray("peers") ?: return
        val on = result.optBoolean("on")
        if (on != isOn) {
            isOn = on
            asleep = true
        }
        if (Prefs.deviceLink.value != on) Prefs.deviceLink.value = on
        name = result.optString("name")
        peers = (0 until list.length()).map { list.getJSONObject(it) }.map { Peer(it.optString("id"), it.optString("name"), it.optDouble("seen", 0.0)) }
        code = result.optString("code")
        codeLeft = result.optInt("code_left")
    }
}
