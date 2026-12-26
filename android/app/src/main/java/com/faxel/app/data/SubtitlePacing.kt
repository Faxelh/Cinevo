package com.faxel.app.data

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * Minutage confortable des sous-titres d'un fichier. Même calcul que pacing.py et SubtitlePacing.swift.
 * Une réplique n'apparaît jamais avant ni après sa voix : seuls sa fin, son texte et ses lignes changent.
 */
object SubtitlePacing {
    /** Début et fin en secondes. */
    data class Line(val start: Double, val end: Double, val text: String)

    private const val LINE = 42
    private const val SPEED = 17.0
    private const val GAP = 0.04
    private val attached = setOf(
        "le", "la", "les", "un", "une", "des", "de", "du", "à", "au", "aux", "et", "ou", "mon", "ma", "mes", "ton", "ta",
        "tes", "son", "sa", "ses", "ce", "cet", "cette", "the", "a", "an", "of", "to", "and", "el", "los", "las", "y", "der", "die", "das", "und",
    )
    private val dash = Regex("^\\s*[-–—‐]\\s*\\S")
    private val beforeStop = Regex(" +([,.])")
    private val spaces = Regex(" +")
    private val doubles = Regex("\\s*([;:?!]+)")
    private val clock = Regex("(\\d)\u202f:(\\d)")

    /** Deux personnes ou plus parlent dans cette réplique (« - Tu viens ? » / « - Oui. »). */
    fun isDialogue(lines: List<String>) = lines.count { dash.containsMatchIn(it) } >= 2

    private fun typography(text: String, french: Boolean): String {
        var out = beforeStop.replace(text, "$1")
        out = spaces.replace(out, " ").replace("'", "’")
        if (french) {
            out = doubles.replace(out, "\u202f$1")
            out = clock.replace(out, "$1:$2")
        }
        return out.trim()
    }

    private fun bestCut(words: List<String>, limit: Int): Int {
        var best = 0
        var score = Int.MAX_VALUE
        for (cut in 1 until words.size) {
            val left = words.subList(0, cut).joinToString(" ")
            val right = words.subList(cut, words.size).joinToString(" ")
            if (limit > 0 && (left.length > limit || right.length > limit)) continue
            var value = abs(left.length - right.length)
            if (left.last() in ".!?…") value -= 16 else if (left.last() in ",;:") value -= 12
            if (words[cut - 1].lowercase() in attached) value += 20
            if (value < score) { best = cut; score = value }
        }
        return best
    }

    private fun wrap(text: String): String {
        if (text.length <= LINE) return text
        val words = text.split(" ")
        if (words.size < 2) return text
        val cut = bestCut(words, LINE).takeIf { it > 0 } ?: bestCut(words, 0)
        return words.subList(0, cut).joinToString(" ") + "\n" + words.subList(cut, words.size).joinToString(" ")
    }

    private fun split(start: Double, end: Double, text: String): List<Line> {
        val words = text.split(" ")
        if (text.length <= LINE || end - start < 2.4 || words.size < 4 || bestCut(words, LINE) > 0) return listOf(Line(start, end, text))
        val cut = bestCut(words, 0)
        val left = words.subList(0, cut).joinToString(" ")
        val right = words.subList(cut, words.size).joinToString(" ")
        val middle = min(max(start + (end - start) * left.length / (left.length + right.length), start + 1.0), end - 1.0)
        return split(start, middle - GAP, left) + split(middle, end, right)
    }

    fun comfort(cues: List<Line>, french: Boolean): List<Line> {
        val parts = ArrayList<Line>()
        for (cue in cues.sortedBy { it.start }) {
            val lines = cue.text.split("\n").map { it.trim() }.filter { it.isNotEmpty() }
            if (lines.isEmpty()) continue
            val end = max(cue.end, cue.start + 0.2)
            val pieces = if (isDialogue(lines)) listOf(Line(cue.start, end, lines.joinToString("\n") { typography(it, french) }))
            else split(cue.start, end, typography(lines.joinToString(" "), french))
            for (piece in pieces) {
                val last = parts.lastOrNull()
                if (last != null && last.text == piece.text && piece.start - last.end in -0.05..0.5) {
                    parts[parts.size - 1] = last.copy(end = max(last.end, piece.end))
                } else parts.add(piece)
            }
        }
        parts.sortBy { it.start }
        return parts.mapIndexed { index, part ->
            var wanted = max(part.end, part.start + min(7.0, max(1.2, 0.5 + part.text.length / SPEED)))
            val following = parts.subList(index + 1, min(parts.size, index + 6)).firstOrNull { it.start > part.start + 0.05 }?.start
            if (following != null) {
                if (part.end > following + 0.25) wanted = part.end
                else if (following - wanted < 0.25) wanted = following - GAP
            }
            Line(part.start, max(wanted, part.start + 0.1), if ("\n" in part.text) part.text else wrap(part.text))
        }
    }

    private val word = Regex("[^ \n]+")

    /** Mot dit à cet instant (place dans `text`), estimé d'après la longueur des mots ; null après la voix. */
    fun spoken(text: String, start: Double, end: Double, at: Double): IntRange? {
        val words = word.findAll(text).map { it.range }.toList()
        if (words.isEmpty() || at < start) return null
        fun weight(range: IntRange) = range.last - range.first + 2 + when (text[range.last]) {
            in ".!?…" -> 7
            in ",;:" -> 4
            else -> 0
        }
        val speech = min(end - start, 0.3 + text.length / 13.0)
        var left = (at - start) / max(0.1, speech) * words.sumOf { weight(it) }
        for (range in words) {
            left -= weight(range)
            if (left < 0) return range
        }
        return null
    }
}
