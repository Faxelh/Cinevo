package com.faxel.app.data

import java.io.File
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max

/**
 * Mise en forme professionnelle des sous-titres, la même que sur iPhone :
 * typographie et deux lignes équilibrées. Le minutage est l'affaire de SubtitleBuilder et de SubtitlePacing.
 */
object SubtitleFormat {

    /** Un sous-titre : début et fin en millisecondes, et son texte. */
    data class Cue(var start: Long, var end: Long, var text: String)

    private const val LINE = 42                 // caractères par ligne, norme télévision

    // ---------- Lecture et écriture ----------

    /**
     * Texte d'un fichier de sous-titres, quel que soit son encodage : UTF-8 (avec ou sans BOM),
     * UTF-16, ou Windows-1252 / Latin-1 (très courant pour les sous-titres français : sans cela,
     * les accents s'affichaient en « Ã© » ou en « � »).
     */
    fun decode(bytes: ByteArray): String {
        if (bytes.size >= 3 && bytes[0] == 0xEF.toByte() && bytes[1] == 0xBB.toByte() && bytes[2] == 0xBF.toByte())
            return String(bytes, 3, bytes.size - 3, Charsets.UTF_8)
        if (bytes.size >= 2 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte())
            return String(bytes, 2, bytes.size - 2, Charsets.UTF_16LE)
        if (bytes.size >= 2 && bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte())
            return String(bytes, 2, bytes.size - 2, Charsets.UTF_16BE)
        if (isUtf8(bytes)) return String(bytes, Charsets.UTF_8)
        return String(bytes, charset("windows-1252"))
    }

    fun readText(file: File): String = decode(file.readBytes())

    /** Le fichier est-il déjà en UTF-8 valide (sans BOM UTF-16) ? */
    fun isUtf8(bytes: ByteArray): Boolean {
        if (bytes.size >= 2 && ((bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte()) || (bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte()))) return false
        return runCatching {
            Charsets.UTF_8.newDecoder()
                .onMalformedInput(java.nio.charset.CodingErrorAction.REPORT)
                .onUnmappableCharacter(java.nio.charset.CodingErrorAction.REPORT)
                .decode(java.nio.ByteBuffer.wrap(bytes))
            true
        }.getOrDefault(false)
    }

    fun parse(text: String): List<Cue> {
        val clean = text.removePrefix("﻿").replace("\r\n", "\n")
        val cues = mutableListOf<Cue>()
        for (block in clean.split(Regex("\n\\s*\n"))) {
            val lines = block.lines().filter { it.isNotBlank() }
            if (lines.isEmpty()) continue
            if (lines[0].trim().startsWith("WEBVTT", ignoreCase = true)) continue
            val timingIndex = lines.indexOfFirst { "-->" in it }
            if (timingIndex < 0) continue
            val timing = lines[timingIndex].split("-->")
            if (timing.size < 2) continue
            val start = parseTime(timing[0]) ?: continue
            val end = parseTime(timing[1]) ?: continue
            val said = lines.drop(timingIndex + 1)
            // Deux personnes dans la même réplique : chacune garde sa ligne.
            val body = said.joinToString(if (SubtitlePacing.isDialogue(said)) "\n" else " ").trim()
            if (body.isEmpty()) continue
            cues.add(Cue(start, end, body))
        }
        return cues
    }

    fun write(cues: List<Cue>): String =
        cues.mapIndexed { index, cue ->
            "${index + 1}\n${time(cue.start)} --> ${time(cue.end)}\n${cue.text}"
        }.joinToString("\n\n") + "\n"

    private fun parseTime(raw: String): Long? {
        val t = raw.trim().substringBefore(' ').replace(',', '.')
        val parts = t.split(':')
        return runCatching {
            when (parts.size) {
                3 -> ((parts[0].toLong() * 3600 + parts[1].toLong() * 60) * 1000) + (parts[2].toDouble() * 1000).toLong()
                2 -> (parts[0].toLong() * 60 * 1000) + (parts[1].toDouble() * 1000).toLong()
                else -> null
            }
        }.getOrNull()
    }

    private fun time(ms: Long): String {
        val v = max(0L, ms)
        return String.format(
            Locale.US, "%02d:%02d:%02d,%03d",
            v / 3_600_000, (v / 60_000) % 60, (v / 1_000) % 60, v % 1_000,
        )
    }

    // ---------- Mise en forme ----------

    /** Fichier de l'utilisateur (film, série) : minutage confortable, sans décaler ni réunir de répliques. */
    fun comfort(text: String, french: Boolean): String = write(
        SubtitlePacing.comfort(parse(text).map { SubtitlePacing.Line(it.start / 1000.0, it.end / 1000.0, it.text) }, french)
            .map { Cue((it.start * 1000).toLong(), (it.end * 1000).toLong(), it.text) },
    )

    /** Espace fine avant ; : ? !, pas d'espace avant . et ,, apostrophe courbe. */
    fun typography(text: String, french: Boolean): String {
        var out = text.replace(Regex(" +([,.])"), "$1").replace(Regex(" +"), " ")
        out = out.replace("'", "’")
        if (french) out = out.replace(Regex("\\s*([;:?!])"), " $1")
        return out.trim()
    }

    /** Deux lignes équilibrées, coupées de préférence après une ponctuation. */
    fun wrap(text: String): String {
        val clean = text.trim()
        if (clean.length <= LINE) return clean
        val words = clean.split(" ").filter { it.isNotBlank() }
        if (words.size < 2) return clean
        val attached = setOf(
            "le", "la", "les", "un", "une", "des", "de", "du", "à", "au", "aux", "et", "ou",
            "mon", "ma", "mes", "ton", "ta", "tes", "son", "sa", "ses", "ce", "cet", "cette",
        )
        var best = -1
        var bestScore = Double.MAX_VALUE
        for (cut in 1 until words.size) {
            val left = words.subList(0, cut).joinToString(" ")
            val right = words.subList(cut, words.size).joinToString(" ")
            if (left.length > LINE || right.length > LINE) continue
            var score = abs(left.length - right.length).toDouble()
            if (left.endsWith(",") || left.endsWith(";") || left.endsWith(":")) score -= 12
            if (left.endsWith(".") || left.endsWith("!") || left.endsWith("?")) score -= 16
            if (words[cut - 1].lowercase() in attached) score += 20
            if (score < bestScore) { bestScore = score; best = cut }
        }
        if (best < 0) best = max(1, words.size / 2)
        return words.subList(0, best).joinToString(" ") + "\n" + words.subList(best, words.size).joinToString(" ")
    }
}
