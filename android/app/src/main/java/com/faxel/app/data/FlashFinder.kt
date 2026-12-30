package com.faxel.app.data

import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/**
 * Alerte flashs : repère les passages où l'image clignote vite (trois éclairs par seconde ou plus, sur un quart de l'image).
 * Seuils inspirés de la règle d'accessibilité WCAG 2.3.1 ; ce n'est pas une garantie médicale.
 * Même calcul que flashes.py et FlashFinder.swift (essais communs : tests/fixtures/flashes.txt).
 */
class FlashFinder(cells: Int) {
    data class Span(val start: Double, val end: Double)

    private val low = DoubleArray(cells) { 1.0 }
    private val high = DoubleArray(cells)
    private val way = IntArray(cells)
    private var started = false
    private var turns: List<Double> = emptyList()
    private var last = 0
    val spans = ArrayList<Span>()

    /** Luminances de 0 à 255 d'une petite grille, image après image. */
    fun feed(time: Double, luma: IntArray) {
        var up = 0
        var down = 0
        for (i in luma.indices) {
            val value = curve[luma[i]]
            if (!started) {
                low[i] = value
                high[i] = value
                continue
            }
            if (way[i] >= 0) {
                high[i] = max(high[i], value)
                if (high[i] - value >= CHANGE && value < DARK) {
                    way[i] = -1
                    low[i] = value
                    down++
                    continue
                }
            }
            if (way[i] <= 0) {
                low[i] = min(low[i], value)
                if (value - low[i] >= CHANGE && low[i] < DARK) {
                    way[i] = 1
                    high[i] = value
                    up++
                }
            }
        }
        started = true
        val need = luma.size * AREA
        val turn = if (up >= need && up >= down) 1 else if (down >= need) -1 else 0
        if (turn == 0 || turn == last) return
        last = turn
        turns = turns.filter { time - it <= 1.0 } + time
        if (turns.size < TURNS) return
        val start = max(0.0, turns[0] - MARGIN)
        val end = time + MARGIN
        val known = spans.lastOrNull()
        if (known != null && start <= known.end + JOIN) spans[spans.size - 1] = Span(min(start, known.start), max(end, known.end))
        else spans += Span(start, end)
    }

    companion object {
        private const val CHANGE = 0.10
        private const val DARK = 0.80
        private const val AREA = 0.25
        private const val TURNS = 7
        private const val MARGIN = 0.5
        private const val JOIN = 1.0
        private val curve = DoubleArray(256) { (it / 255.0).pow(2.2) }

        /** Passages triés, réunis s'ils se touchent presque. */
        fun merge(list: List<Span>): List<Span> {
            val out = ArrayList<Span>()
            for (span in list.sortedWith(compareBy({ it.start }, { it.end }))) {
                val known = out.lastOrNull()
                if (known != null && span.start <= known.end + JOIN) out[out.size - 1] = Span(known.start, max(known.end, span.end)) else out += span
            }
            return out
        }
    }
}
