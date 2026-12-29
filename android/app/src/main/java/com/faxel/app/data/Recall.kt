package com.faxel.app.data

import kotlin.math.max

/**
 * « Où en étais-je ? » : un rappel de 30 secondes au plus, fait de courts passages déjà vus.
 * Les passages viennent des sous-titres et des chapitres qui existent déjà, et finissent toujours avant l'endroit
 * de l'arrêt : rien de la suite n'est montré. Même calcul que recall.py et Recall.swift (essais : tests/fixtures/recall.txt).
 */
object Recall {
    data class Clip(val start: Double, val end: Double)

    /** Une réplique (secondes) et le nombre de lettres dites. */
    class Line(val start: Double, val end: Double, val letters: Int)

    /** Proposé après trois jours d'arrêt. */
    const val AFTER = 3 * 86_400.0
    const val CLIP = 6.0
    private val windows = doubleArrayOf(0.0, 0.35, 0.60, 0.80, 0.93, 1.0)

    /** Secondes depuis 1970 ; date inconnue (0) : rien n'est proposé. */
    fun due(lastSeen: Double, now: Double): Boolean = lastSeen > 0 && now - lastSeen >= AFTER

    /** Lettres dites : ni les sons ([rires], (musique)), ni les chansons. */
    fun spoken(text: String): Int {
        if ('♪' in text || '♫' in text) return 0
        var count = 0
        var depth = 0
        for (char in text) {
            when {
                char == '[' || char == '(' -> depth++
                char == ']' || char == ')' -> depth = max(0, depth - 1)
                depth == 0 && char.isLetter() -> count++
            }
        }
        return count
    }

    /** `lines` et `chapters` (débuts) sont triés. */
    fun plan(stop: Double, lines: List<Line>, chapters: List<Double>): List<Clip> {
        if (stop < 120) return emptyList()
        val clips = ArrayList<Clip>()
        for (k in 0 until windows.size - 1) {
            val low = stop * windows[k]
            val high = stop * windows[k + 1]
            var best: Double? = null
            var bestScore = 0
            for (i in lines.indices) {
                if (lines[i].start < low) continue
                val start = max(low, lines[i].start - 0.3)
                if (start + CLIP > high) break
                var score = 0
                var j = i
                while (j < lines.size && lines[j].end <= start + CLIP) score += lines[j++].letters
                if (score > 0 && chapters.any { start - it + 0.5 in 0.0..25.0 }) score += 20   // le début d'une scène situe mieux
                if (score > bestScore) {
                    best = start
                    bestScore = score
                }
            }
            // Personne ne parle : le début d'une scène.
            if (best == null) best = chapters.firstOrNull { it > 0 && it >= low && it + 1 + CLIP <= high }?.plus(1)
            best?.let { clips += Clip(it, it + CLIP) }
        }
        return if (clips.size >= 2) clips else emptyList()
    }
}
