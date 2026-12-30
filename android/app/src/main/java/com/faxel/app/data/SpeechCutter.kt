package com.faxel.app.data

/**
 * Découpe un son 16 kHz mono en passages parlés, au fil de la lecture : rien ne s'accumule, même sur un film de trois heures.
 * [found] reçoit chaque passage et son début (ms). Sans dépendance à Android, pour être testé seul.
 */
class SpeechCutter(private val found: (start: Long, samples: ShortArray) -> Unit) {
    private val slot = ShortArray(SLOT)
    private var filled = 0
    private var slots = 0L

    /** Les 200 ms juste avant la voix : sans elles, la première consonne était coupée. */
    private val before = ArrayDeque<ShortArray>()
    private val current = ArrayList<ShortArray>()
    private val energies = ArrayList<Double>()
    private var first = 0L
    private var silent = 0
    private val levels = ArrayDeque<Double>()
    private var threshold = 300.0
    private var seen = 0

    /** Place atteinte dans le son (ms). */
    val position: Long get() = (slots * SLOT + filled) * 1000 / RATE

    fun add(value: Short) {
        slot[filled++] = value
        if (filled == SLOT) close()
    }

    /** Trou dans la piste son : la suite garde sa vraie place dans la vidéo. */
    fun skip(milliseconds: Long) = repeat((milliseconds * RATE / 1000).toInt()) { add(0) }

    fun finish() {
        emit(current.size)
        current.clear()
        energies.clear()
    }

    private fun close() {
        filled = 0
        val samples = slot.copyOf()
        val energy = samples.sumOf { kotlin.math.abs(it.toInt()).toDouble() } / SLOT
        levels.addLast(energy)
        if (levels.size > 4_000) levels.removeFirst()
        if (++seen % 40 == 0) threshold = limit()
        val loud = energy > threshold
        if (current.isEmpty() && loud) {
            first = slots - before.size
            for (old in before) { current.add(old); energies.add(0.0) }
            before.clear()
        }
        if (current.isNotEmpty()) {
            current.add(samples)
            energies.add(if (loud) energy else 0.0)
            silent = if (loud) 0 else silent + 1
            if (silent >= PAUSE) {
                // Les 200 ms qui suivent la voix sont gardées, le reste du silence sert au passage suivant.
                emit(current.size - silent + EDGE)
                before.addAll(current.takeLast(EDGE))
                current.clear()
                energies.clear()
                silent = 0
            } else if (current.size >= LONGEST) {
                // Voix sans pause : on coupe à l'instant le plus calme des 5 dernières secondes, pas au milieu d'un mot.
                val cut = (current.size - 100 until current.size - 6).minByOrNull { energies[it - 1] + energies[it] + energies[it + 1] }!!
                emit(cut)
                current.subList(0, cut).clear()
                energies.subList(0, cut).clear()
                first += cut
            }
        } else {
            before.addLast(samples)
            if (before.size > EDGE) before.removeFirst()
        }
        slots++
    }

    private fun emit(count: Int) {
        if (energies.take(count).count { it > 0 } < 3) return       // un claquement, pas une voix
        val samples = ShortArray(count * SLOT)
        for (i in 0 until count) current[i].copyInto(samples, i * SLOT)
        found(first * SLOT * 1000 / RATE, samples)
    }

    /** Seuil de parole : au-dessus du fond sonore du moment. */
    private fun limit(): Double {
        val sorted = levels.sorted()
        return maxOf(150.0, minOf(sorted[sorted.size / 4] * 2.2 + 60, sorted[sorted.size * 9 / 10] * 0.45))
    }

    companion object {
        const val RATE = 16_000
        private const val SLOT = 800            // 50 ms
        private const val EDGE = 4              // 200 ms
        private const val PAUSE = 9             // 450 ms de silence séparent deux passages
        private const val LONGEST = 280         // 14 s
    }
}

/** Ramène un son mono à 16 kHz au fil de la lecture : chaque valeur est la moyenne du son qu'elle remplace (pas d'aigus repliés). */
class To16k(private val out: (Short) -> Unit) {
    private var stride = 1.0
    private var left = 1.0
    private var sum = 0.0

    /** Le format annoncé par le décodeur peut changer en cours de route (le vrai débit du HE-AAC n'est connu qu'alors). */
    fun setRate(rate: Int) {
        val next = rate / 16_000.0
        if (next == stride) return
        stride = next
        left = next
        sum = 0.0
    }

    fun add(value: Double) {
        var rest = 1.0
        while (rest >= left) {
            sum += value * left
            out((sum / stride).coerceIn(-32_768.0, 32_767.0).toInt().toShort())
            rest -= left
            left = stride
            sum = 0.0
        }
        sum += value * rest
        left -= rest
    }
}
