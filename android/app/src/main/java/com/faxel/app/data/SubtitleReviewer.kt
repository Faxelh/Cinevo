package com.faxel.app.data

import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * « Relecture IA » des sous-titres générés : un modèle de langue relit le texte comme un
 * sous-titreur (mots mal entendus, orthographe, ponctuation, noms propres) sans toucher au
 * minutage ni au nombre de sous-titres. Utilise la clé OpenAI du doublage ; seul le texte est
 * envoyé. En cas de doute ou d'erreur, le texte d'origine est gardé.
 */
object SubtitleReviewer {
    val enabled: Boolean
        get() = Prefs.subtitleReview.value && com.faxel.app.playback.CloudVoice.apiKey != null

    /** Relit les répliques (hors du fil principal). */
    fun review(cues: List<SubtitleFormat.Cue>, language: String, title: String): List<SubtitleFormat.Cue> {
        val key = com.faxel.app.playback.CloudVoice.apiKey ?: return cues
        val out = cues.map { it.copy() }
        var previous = emptyList<String>()
        var index = 0
        while (index < out.size) {
            val end = minOf(out.size, index + 60)
            val texts = out.subList(index, end).map { it.text.replace('\n', ' ') }
            val fixed = runCatching { correct(texts, previous, language, title, key) }.getOrNull()
            if (fixed != null && fixed.size == texts.size) {
                fixed.forEachIndexed { offset, text ->
                    val original = texts[offset]
                    // Garde-fou : une réécriture trop différente est refusée.
                    if (text.isNotBlank() && text.length < original.length * 1.6 + 12) out[index + offset].text = text
                }
                previous = fixed.takeLast(6)
            } else {
                previous = texts.takeLast(6)
            }
            index = end
        }
        return out
    }

    private fun correct(lines: List<String>, context: List<String>, language: String, title: String, key: String): List<String>? {
        val instructions = "You are a professional subtitle editor. The lines below come from automatic speech recognition " +
            "of a video (language: $language, title: \"$title\"). Fix misheard words, spelling, grammar, agreement, " +
            "punctuation and capitalisation, and proper names, so each line reads like professional subtitles. Keep the " +
            "same language, meaning and register; never translate, summarise, merge or split lines, never add content. " +
            "Keep sound tags in brackets and leading dashes as they are. Return JSON: {\"lines\": [...]} with exactly " +
            "${lines.size} strings, in the same order."
        val payload = JSONObject().put("lines", JSONArray(lines))
        if (context.isNotEmpty()) payload.put("previous_lines_for_context_only", JSONArray(context))
        val body = JSONObject()
            .put("model", "gpt-4o-mini")
            .put("temperature", 0)
            .put("response_format", JSONObject().put("type", "json_object"))
            .put("messages", JSONArray()
                .put(JSONObject().put("role", "system").put("content", instructions))
                .put(JSONObject().put("role", "user").put("content", payload.toString())))
        val connection = URL("https://api.openai.com/v1/chat/completions").openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "POST"
            connection.doOutput = true
            connection.connectTimeout = 30_000
            connection.readTimeout = 120_000
            connection.setRequestProperty("Authorization", "Bearer $key")
            connection.setRequestProperty("Content-Type", "application/json")
            connection.outputStream.use { it.write(body.toString().toByteArray()) }
            if (connection.responseCode != 200) return null
            val json = JSONObject(connection.inputStream.bufferedReader().readText())
            val content = json.getJSONArray("choices").getJSONObject(0).getJSONObject("message").getString("content")
            val array = JSONObject(content).getJSONArray("lines")
            return (0 until array.length()).map { array.getString(it).trim() }
        } finally {
            connection.disconnect()
        }
    }
}
