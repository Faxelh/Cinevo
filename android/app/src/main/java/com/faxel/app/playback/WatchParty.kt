package com.faxel.app.playback

import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.faxel.app.engine.Engine
import org.json.JSONObject

/**
 * Séance à deux : la même vidéo au même instant sur deux appareils du même Wi-Fi.
 * Le moteur (party.py) décide ; ici, on lui dit deux fois par seconde ce que fait le lecteur, et on lui obéit.
 */
object WatchParty {
    var code by mutableStateOf("")
        private set
    var together by mutableStateOf(false)
        private set
    var same by mutableStateOf(false)
        private set
    var waiting by mutableStateOf(false)
        private set
    var busy by mutableStateOf(false)
        private set
    /** « code », « introuvable », « wifi » : ce qui n'a pas marché. */
    var failed by mutableStateOf("")
        private set

    private val handler = Handler(Looper.getMainLooper())
    private var asking = false
    private var running = false

    private val beat = object : Runnable {
        override fun run() {
            if (!running) return
            tick()
            handler.postDelayed(this, 500)
        }
    }

    fun open() {
        failed = ""
        send(JSONObject().put("do", "open")) {
            if (!it.optBoolean("ok")) failed = "wifi"
            start()
        }
    }

    fun join(text: String) {
        busy = true
        failed = ""
        send(JSONObject().put("do", "join").put("code", text)) {
            busy = false
            if (it.has("failed")) failed = if (it.optString("failed") == "code") "code" else "introuvable" else start()
        }
    }

    fun leave() {
        running = false
        if (together || code.isNotEmpty()) send(JSONObject().put("do", "leave"))
    }

    private fun start() {
        running = true
        handler.removeCallbacks(beat)
        handler.post(beat)
    }

    private fun tick() {
        if (asking) return
        val exo = VideoState.player
        val path = VideoState.current?.absolutePath
        if (exo == null || path == null) return leave()
        asking = true
        val values = JSONObject().put("do", "tick").put("path", path).put("duration", exo.duration.coerceAtLeast(0L) / 1000.0)
            .put("playing", exo.playWhenReady).put("position", exo.currentPosition / 1000.0)
        send(values) { result ->
            asking = false
            val order = result.optJSONObject("order")
            val now = VideoState.player
            if (order != null && now != null && VideoState.current?.absolutePath == path) {
                val target = (order.optDouble("position") * 1000).toLong()
                if (kotlin.math.abs(now.currentPosition - target) > 300) VideoState.seekTo(target)
                if (order.optBoolean("playing")) now.play() else now.pause()
            }
            if (running && !together && code.isEmpty()) {
                running = false
                if (result.optBoolean("ended")) VideoState.notice = "party:end"
            }
        }
    }

    private fun send(values: JSONObject, done: (JSONObject) -> Unit = {}) {
        Engine.fire("party", values) { result ->
            if (result.has("together")) {
                val before = together
                code = result.optString("code")
                together = result.optBoolean("together")
                same = result.optBoolean("same")
                waiting = result.optBoolean("waiting")
                if (!before && together) VideoState.notice = "party:on"
            }
            done(result)
        }
    }
}
