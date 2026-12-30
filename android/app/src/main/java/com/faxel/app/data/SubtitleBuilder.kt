package com.faxel.app.data

/** Un mot entendu, à sa place exacte dans la vidéo (secondes). */
data class SpokenWord(val start: Double, val end: Double, val text: String)

/**
 * Des mots entendus aux répliques affichées. Même calcul que SubtitleBuilder.swift (essais communs : tests/fixtures/builder.txt).
 * Une réplique commence toujours quand sa voix commence : dans un dialogue rapide, elle raccourcit, elle ne prend pas de retard.
 */
object SubtitleBuilder {
    private const val LONGEST = 84
    private const val ENDINGS = ".!?…。！？"
    private const val CLOSING = "»\"”’')]"
    private val titles = setOf("m.", "mr.", "mrs.", "ms.", "mme.", "mlle.", "dr.", "st.", "ste.", "sr.", "sra.", "prof.", "hr.", "fr.", "vs.", "no.")

    /** Hésitations de chaque langue. « um » veut dire « autour » en allemand et « un » en portugais : jamais de liste commune. */
    private val fillers = mapOf(
        "fr" to setOf("euh", "heu", "hum", "hmm"), "en" to setOf("uh", "um", "uhm", "hmm"), "es" to setOf("eh", "mmm"),
        "de" to setOf("äh", "ähm", "hmm"), "ru" to setOf("эм", "ммм"),
    )
    private val attached = setOf(
        "le", "la", "les", "un", "une", "des", "de", "du", "à", "au", "aux", "et", "ou", "mon", "ma", "mes", "ton", "ta", "tes", "son", "sa", "ses",
        "ce", "cet", "cette", "je", "tu", "il", "elle", "on", "nous", "vous", "ils", "elles", "ne", "se", "the", "a", "an", "of", "to", "and", "i", "you", "he", "she", "we",
        "they", "el", "los", "las", "y", "der", "die", "das", "und", "ein", "eine", "ich", "er", "sie", "wir",
    )

    /** Débuts de phrase qui sont à coup sûr des questions (« comment » ou « quand » ne le sont pas toujours). */
    private val questions = mapOf(
        "fr" to listOf("est-ce que", "est-ce qu'", "est ce que", "qu'est-ce", "pourquoi", "où est", "où sont", "qui est-ce"),
        "en" to listOf("why", "are you", "do you", "did you", "can you", "will you", "is it", "is he", "is she", "what's", "what is", "what are", "where is", "where are", "who is", "who are", "how are"),
        "es" to listOf("por qué", "qué", "dónde", "cuándo", "quién", "cuál", "cómo"),
        "de" to listOf("warum", "bist du", "hast du", "kannst du", "wo ist", "wer ist", "was ist"),
        "it" to listOf("dov'è", "chi è", "cos'è"), "pt" to listOf("por que", "onde está", "quem é"), "ru" to listOf("почему", "зачем"),
    )

    private fun code(language: String) = language.take(2).lowercase()

    /** Langues écrites sans espaces entre les mots. */
    private fun compact(language: String) = code(language) in setOf("zh", "ja", "th")

    private fun simple(word: String) = word.lowercase().trim { it in " .,!?…;:" }

    /** Le mot termine-t-il une phrase ? « M. Dupont », « J. » et « 3.5 » ne la terminent pas. */
    fun endsSentence(word: String): Boolean {
        val text = word.trimEnd { it in CLOSING }
        val last = text.lastOrNull() ?: return false
        if (last !in ENDINGS) return false
        if (last != '.') return true
        return text.lowercase() !in titles && !(text.length == 2 && text[0].isLetter())
    }

    /** Phrase dont on ne connaît que le début et la fin → mots minutés d'après leur longueur. */
    fun words(text: String, start: Double, end: Double, language: String): List<SpokenWord> {
        if (end <= start) return emptyList()
        val single = compact(language)
        val out = ArrayList<SpokenWord>()
        val word = StringBuilder()
        var from = 0.0
        var to = 0.0
        fun flush() {
            if (word.isEmpty()) return
            val last = out.lastOrNull()
            // Une ponctuation seule (« Quoi ? ») rejoint le mot d'avant.
            if (last != null && word.all { it in ".,;:!?…»。，！？、" }) out[out.size - 1] = last.copy(text = last.text + word)
            else out.add(SpokenWord(from, maxOf(to, from + 0.05), word.toString()))
            word.clear()
        }
        text.forEachIndexed { index, letter ->
            if (letter.isWhitespace()) {
                flush()
            } else {
                if (single) flush()
                if (word.isEmpty()) from = start + (end - start) * index / text.length
                word.append(letter)
                to = start + (end - start) * (index + 1) / text.length
            }
        }
        flush()
        return out
    }

    fun build(heard: List<SpokenWord>, language: String): List<SubtitlePacing.Line> {
        val key = code(language)
        val glue = if (compact(language)) "" else " "
        val limit = if (compact(language)) 26 else LONGEST
        val words = punctuated(cleaned(heard, key), key, compact(language))
        fun length(list: List<SpokenWord>) = list.sumOf { it.text.length } + maxOf(0, list.size - 1) * glue.length
        val groups = ArrayList<List<SpokenWord>>()
        var current = ArrayList<SpokenWord>()
        for (word in words) {
            if (current.isNotEmpty()) {
                val last = current.last()
                val size = length(current)
                if (endsSentence(last.text) || word.start - last.end > 0.7 || (last.text.last() in ",;:" && size > 50)) {
                    groups.add(current)
                    current = ArrayList()
                } else if (size + glue.length + word.text.length > limit || word.end - current.first().start > 6) {
                    // Trop long : on coupe au meilleur endroit déjà passé, pas forcément ici.
                    val cut = bestCut(current + word)
                    groups.add(current.subList(0, cut).toList())
                    current = ArrayList(current.subList(cut, current.size))
                }
            }
            current.add(word)
        }
        if (current.isNotEmpty()) groups.add(current)

        // Un mot seul qui clignote est illisible : il rejoint la réplique d'à côté si la voix ne s'est pas arrêtée.
        val joined = ArrayList<List<SpokenWord>>()
        for (group in groups) {
            val previous = joined.lastOrNull()
            if (previous != null && minOf(length(group), length(previous)) < 16 && group.first().start - previous.last().end < 0.5 &&
                length(previous) + glue.length + length(group) <= limit && group.last().end - previous.first().start <= 6.5
            ) joined[joined.size - 1] = previous + group
            else joined.add(group)
        }
        val speed = if (compact(language)) 8.0 else 17.0
        return joined.mapIndexed { index, group ->
            val text = group.joinToString(glue) { it.text }
            val start = group.first().start
            var end = maxOf(group.last().end, start + minOf(7.0, maxOf(1.2, 0.5 + text.length / speed)))
            if (index + 1 < joined.size) end = minOf(end, joined[index + 1].first().start - 0.04)
            SubtitlePacing.Line(start, maxOf(end, start + 0.1), text)
        }
    }

    /** Place de la coupure (1 au moins) : une virgule ou une respiration, jamais après un petit mot qui annonce la suite. */
    private fun bestCut(words: List<SpokenWord>): Int {
        val total = words.sumOf { it.text.length + 1 }.toDouble()
        var best = words.size - 1
        var score = Double.NEGATIVE_INFINITY
        var left = 0.0
        for (cut in 1 until words.size) {
            val before = words[cut - 1]
            left += before.text.length + 1
            var value = left / total * 14 + minOf(0.6, maxOf(0.0, words[cut].start - before.end)) * 30
            if (left / total < 0.35) value -= 25
            if (before.text.last() in ",;:") value += 14
            if (simple(before.text) in attached) value -= 12
            if (value > score) { score = value; best = cut }
        }
        return best
    }

    private fun cleaned(heard: List<SpokenWord>, key: String): List<SpokenWord> {
        val hesitations = fillers[key].orEmpty()
        val out = ArrayList<SpokenWord>()
        for (word in heard.sortedBy { it.start }) {
            val text = word.text.trim()
            val plain = simple(text)
            if (text.isEmpty() || plain in hesitations) continue
            // Le même mot entendu deux fois au même instant (jointure) ; « non, non, non » reste entier.
            val last = out.lastOrNull()
            if (last != null && word.start - last.start < 0.12 && simple(last.text) == plain) continue
            out.add(SpokenWord(word.start, maxOf(word.end, word.start + 0.05), text))
        }
        return out
    }

    private fun punctuated(words: List<SpokenWord>, key: String, compact: Boolean): List<SpokenWord> {
        if (compact) return words
        val text = words.map { it.text }.toMutableList()
        // Le moteur ne ponctue pas (ou presque) : on s'appuie sur les silences.
        if (text.count { it.last() in ".!?,…" } * 25 < words.size) {
            var opening = 0
            for (index in text.indices) {
                val gap = if (index + 1 < words.size) words[index + 1].start - words[index].end else Double.POSITIVE_INFINITY
                if (text[index].last() in ".!?,…;:") {
                    if (endsSentence(text[index])) opening = index + 1
                } else if (gap > 0.7) {
                    val sentence = text.subList(opening, index + 1).joinToString(" ") { it.lowercase().replace('’', '\'') }
                    val asks = questions[key].orEmpty().any { sentence == it || sentence.startsWith("$it ") || it.endsWith("'") && sentence.startsWith(it) }
                    text[index] += if (asks) "?" else "."
                    if (asks && key == "es" && !text[opening].startsWith("¿")) text[opening] = "¿" + text[opening]
                    opening = index + 1
                } else if (gap > 0.4) {
                    text[index] += ","
                }
            }
        }
        var fresh = true
        for (index in text.indices) {
            if (key == "en" && simple(text[index]) in setOf("i", "i'm", "i'll", "i've", "i'd")) text[index] = "I" + text[index].drop(1)
            if (fresh) {
                val place = text[index].indexOfFirst { it.isLetterOrDigit() }
                if (place >= 0 && text[index][place].isLowerCase()) text[index] = text[index].replaceRange(place, place + 1, text[index][place].uppercase())
            }
            fresh = endsSentence(text[index])
        }
        return words.mapIndexed { index, word -> word.copy(text = text[index]) }
    }

    /** Génériques que la transcription en ligne « imagine » sur la musique ou le silence. */
    fun isPhantom(text: String, silence: Double): Boolean {
        val lower = text.lowercase().replace('’', '\'')
        val credits = listOf(
            "amara.org", "sous-titrage st'", "sous-titres réalisés", "sous-titrage société radio-canada", "subtitles by the", "untertitel im auftrag",
            "untertitelung des zdf", "untertitel der", "субтитры сделал", "субтитры создавал", "legendas pela comunidade", "sottotitoli creati dalla",
        )
        if (credits.any { it in lower }) return true
        return silence > 0.3 && listOf("merci d'avoir regardé", "thanks for watching", "thank you for watching", "gracias por ver", "abonnez-vous").any { it in lower }
    }
}
