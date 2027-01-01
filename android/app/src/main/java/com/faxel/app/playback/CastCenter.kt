package com.faxel.app.playback

import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.C
import com.faxel.app.data.Prefs
import com.faxel.app.engine.Engine
import org.json.JSONArray
import org.json.JSONObject

/**
 * Regarder sur la TV (Google Cast). Le moteur (cast.py) parle à la TV et lui prête les fichiers par le Wi-Fi ;
 * ici, on montre ce qu'elle fait et on transmet les ordres.
 */
object CastCenter {
    data class Device(val host: String, val name: String)
    data class Choice(val id: Int, val name: String, val on: Boolean)
    data class State(
        val phase: String = "idle", val failure: String = "", val name: String = "", val playing: Boolean = false,
        val position: Double = 0.0, val duration: Double = 0.0, val volume: Double = 0.0, val muted: Boolean = false,
        val index: Int = 0, val repeat: String = "off", val titles: List<String> = emptyList(), val paths: List<String> = emptyList(),
        val subtitles: List<Choice> = emptyList(), val audio: List<Choice> = emptyList(),
    )

    var state by mutableStateOf(State())
        private set
    var devices by mutableStateOf<List<Device>>(emptyList())
        private set
    var searching by mutableStateOf(false)
        private set

    val casting: Boolean get() = state.phase == "casting"
    val active: Boolean get() = casting || state.phase == "connecting"

    private val handler = Handler(Looper.getMainLooper())
    private var asking = false
    private val beat = object : Runnable {
        override fun run() {
            if (!active) return
            if (!asking) {
                asking = true
                send(JSONObject().put("do", "status")) { asking = false }
            }
            handler.postDelayed(this, 1000)
        }
    }

    fun search() {
        if (searching) return
        searching = true
        Engine.fire("cast", JSONObject().put("do", "find")) { result ->
            searching = false
            devices = result.optJSONArray("devices").list().map { Device(it.optString("host"), it.optString("name")) }
        }
    }

    fun start(device: Device) {
        val files = VideoState.files
        if (files.isEmpty()) return
        VideoState.pause()
        val shown = VideoState.choices(C.TRACK_TYPE_TEXT).any { it.selected }
        val items = JSONArray()
        files.forEach { items.put(JSONObject().put("path", it.absolutePath).put("title", it.nameWithoutExtension)) }
        val values = JSONObject().put("do", "start").put("host", device.host).put("name", device.name).put("items", items)
            .put("index", VideoState.index).put("position", (VideoState.player?.currentPosition ?: 0L) / 1000.0)
            .put("auto", Prefs.autoSubtitles.value).put("subtitle", if (shown) VideoState.selectedSubtitleFile()?.absolutePath ?: "" else "")
            .put("delay", VideoState.delayFor(VideoState.current) / 1000.0)
        VideoState.secondSubtitle?.let { values.put("second", it.absolutePath) }
        state = State(phase = "connecting", name = device.name)
        send(values) {
            handler.removeCallbacks(beat)
            handler.postDelayed(beat, 1000)
        }
    }

    fun order(what: String, value: Any? = null) = send(JSONObject().put("do", what).put("value", value ?: JSONObject.NULL))

    /** Retour sur l'appareil, à l'endroit où en était la TV. */
    fun stop(back: Boolean = true) {
        if (state.phase == "idle") return
        val last = state
        handler.removeCallbacks(beat)
        state = State()
        Engine.fire("cast", JSONObject().put("do", "stop"))
        if (back && last.phase == "casting") resume(last)
    }

    private fun resume(last: State) {
        val place = VideoState.files.indexOfFirst { it.absolutePath == last.paths.getOrNull(last.index) }
        if (place < 0) return
        if (place != VideoState.index) VideoState.playEpisode(place)
        if (last.position > 1) VideoState.seekTo((last.position * 1000).toLong())
    }

    private fun send(values: JSONObject, done: () -> Unit = {}) {
        Engine.fire("cast", values) { result ->
            done()
            val phase = result.optString("phase")
            if (phase.isEmpty() || !active) return@fire
            val before = state
            val queue = result.optJSONArray("queue").list()
            state = State(
                phase = phase, failure = result.optString("failure"), name = result.optString("name").ifEmpty { before.name },
                playing = result.optString("state") == "PLAYING", position = result.optDouble("position", 0.0), duration = result.optDouble("duration", 0.0),
                volume = result.optDouble("volume", 0.0), muted = result.optBoolean("muted"), index = result.optInt("index"),
                repeat = result.optString("repeat", "off"), titles = queue.map { it.optString("title") }, paths = queue.map { it.optString("path") },
                subtitles = choices(result, "subtitles"), audio = choices(result, "audio"),
            )
            if (phase == "failed") {
                handler.removeCallbacks(beat)
                if (before.phase == "casting") resume(before)
            }
        }
    }

    private fun choices(result: JSONObject, key: String) =
        result.optJSONArray(key).list().map { Choice(it.optInt("id"), it.optString("name"), it.optBoolean("on")) }

    private fun JSONArray?.list(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }
}
