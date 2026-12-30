package com.faxel.app.data

import java.text.Normalizer

/**
 * Mains libres : quelques ordres, précédés d'un mot d'appel (« cinéma, pause ») pour ne pas obéir aux dialogues du film.
 * Même calcul que orders.py et VoiceOrders.swift (essais communs : tests/fixtures/orders.txt).
 */
object VoiceOrders {
    val wake = mapOf("fr" to "cinéma", "en" to "cinema", "es" to "cine", "de" to "kino", "ru" to "кино")
    val words: Map<String, List<Pair<String, List<String>>>> = mapOf(
        "fr" to listOf("pause" to listOf("pause", "stop"), "play" to listOf("lecture", "continue", "reprends"), "forward" to listOf("avance"), "back" to listOf("recule", "arrière"), "next" to listOf("suivant", "suivante"), "louder" to listOf("plus fort"), "quieter" to listOf("moins fort")),
        "en" to listOf("pause" to listOf("pause", "stop"), "play" to listOf("play", "continue", "resume"), "forward" to listOf("forward"), "back" to listOf("back", "rewind"), "next" to listOf("next"), "louder" to listOf("louder"), "quieter" to listOf("quieter")),
        "es" to listOf("pause" to listOf("pausa", "para"), "play" to listOf("sigue", "continúa"), "forward" to listOf("avanza", "adelante"), "back" to listOf("atrás", "retrocede"), "next" to listOf("siguiente"), "louder" to listOf("más alto"), "quieter" to listOf("más bajo")),
        "de" to listOf("pause" to listOf("pause", "stopp"), "play" to listOf("weiter", "abspielen"), "forward" to listOf("vor", "vorwärts"), "back" to listOf("zurück"), "next" to listOf("nächstes", "nächste"), "louder" to listOf("lauter"), "quieter" to listOf("leiser")),
        "ru" to listOf("pause" to listOf("пауза", "стоп"), "play" to listOf("продолжить", "играй"), "forward" to listOf("вперёд"), "back" to listOf("назад"), "next" to listOf("следующее", "дальше"), "louder" to listOf("громче"), "quieter" to listOf("тише")),
    )

    fun plain(text: String): String = Normalizer.normalize(text.lowercase(), Normalizer.Form.NFD).replace(Regex("\\p{M}+"), "")

    /** Le dernier ordre dit, et le rang de son mot d'appel : il évite d'obéir deux fois à la même phrase. */
    fun parse(text: String, language: String): Pair<String, Int>? {
        val list = words[language] ?: return null
        val call = plain(wake.getValue(language))
        val tokens = Regex("[\\p{L}\\p{N}_]+").findAll(plain(text)).map { it.value }.toList()
        var rank = 0
        var found: Pair<String, Int>? = null
        tokens.forEachIndexed { i, token ->
            if (token == call) {
                rank++
                val after = tokens.drop(i + 1).take(2).joinToString(" ")
                for ((order, phrases) in list) if (phrases.map(::plain).any { after == it || after.startsWith("$it ") }) found = order to rank
            }
        }
        return found
    }

    /** Toutes les phrases à reconnaître. */
    fun phrases(language: String): List<String> = words[language].orEmpty().flatMap { it.second }.map { wake.getValue(language) + " " + it }
}
