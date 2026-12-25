package com.faxel.app.data

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Empreinte de reconnaissance (sans dépendance à Android, pour être testée seule).
 *
 * Dans chaque tranche de 64 ms, on ne regarde que le relief local du son : chaque fréquence est comparée à ses
 * voisines. La couleur d'un haut-parleur ou d'un micro ne compte donc plus. Les sommets de ce relief, reliés deux
 * par deux, forment les empreintes : (fréquence 1, fréquence 2, écart).
 *
 * Mêmes réglages que Fingerprint.swift. Mesuré sur de vrais morceaux rejoués par un haut-parleur de téléphone, avec
 * écho et bruit : le bon morceau est retrouvé en 5 secondes dans plus de neuf cas sur dix.
 */
object Fingerprint {
    const val RATE = 16_000
    const val HOP = 1024
    private const val FFT = 2048
    private const val LOW = 20
    private const val BINS = 512
    private const val AROUND = 10
    private const val SMOOTH = 16
    private const val FLOOR = 0.25f
    private const val MAX_GAP = 30
    private const val SPAN = 128
    private const val COMMON = 2_000
    private const val MINIMUM = 36
    private const val OBVIOUS = 70
    /** Avec très peu de morceaux, le bruit de fond ne se mesure pas : on demande plus. */
    private const val FEW_SONGS = 45

    /** Décalages essayés à l'écoute : l'extrait ne commence jamais pile au même endroit que les tranches du morceau. */
    val SHIFTS = intArrayOf(0, 256, 512, 768)

    val frameSeconds: Double get() = HOP.toDouble() / RATE

    private val window = DoubleArray(FFT) { 0.5 - 0.5 * cos(2 * PI * it / (FFT - 1)) }
    private val cosTable = DoubleArray(FFT / 2) { cos(-2 * PI * it / FFT) }
    private val sinTable = DoubleArray(FFT / 2) { sin(-2 * PI * it / FFT) }

    /** Morceau de la bibliothèque : peu d'empreintes, triées, avec son numéro : empreinte << 32 | numéro << 16 | tranche. */
    fun ofSong(samples: FloatArray, number: Int): LongArray {
        val prints = prints(samples, 0, 3, 3)
        for (i in prints.indices) prints[i] = ((prints[i] ushr 16) shl 32) or (number.toLong() shl 16) or (prints[i] and 0xFFFF)
        prints.sort()
        return prints
    }

    /** Empreintes d'un son mono 16 kHz : empreinte << 16 | tranche. `top` sommets par tranche, `fan` liens par sommet. */
    fun prints(samples: FloatArray, start: Int, top: Int, fan: Int): LongArray {
        val frames = if (samples.size - start < FFT) 0 else minOf(65_535, 1 + (samples.size - start - FFT) / HOP)
        if (frames == 0) return LongArray(0)
        // Sommets : `top` cases par tranche, -1 si vide.
        val peaks = IntArray(frames * top) { -1 }
        val re = DoubleArray(FFT)
        val im = DoubleArray(FFT)
        val sums = DoubleArray(BINS + 1)
        // Quatre tranches en mémoire suffisent : la précédente, celle qu'on regarde, et les deux suivantes.
        val rows = Array(4) { FloatArray(BINS) { -9f } }
        val tops = Array(4) { FloatArray(BINS) { -9f } }
        val bins = IntArray(BINS)
        for (t in 0 until frames) {
            if (t == 0) relief(samples, start, 0, frames, re, im, sums, rows, tops)
            if (t % 2 == 1) relief(samples, start, t + 1, frames, re, im, sums, rows, tops)
            val row = rows[t and 3]
            val here = tops[t and 3]
            val before = tops[(t + 3) and 3]
            val after = tops[(t + 1) and 3]
            var count = 0
            for (f in 0 until BINS) {
                val level = row[f]
                if (level > FLOOR && level >= here[f] && level >= before[f] && level >= after[f]) bins[count++] = f
            }
            // Les plus hauts seulement, rangés du grave à l'aigu.
            while (count > top) {
                var lowest = 0
                for (i in 1 until count) if (row[bins[i]] < row[bins[lowest]]) lowest = i
                for (i in lowest until count - 1) bins[i] = bins[i + 1]
                count--
            }
            for (i in 0 until count) peaks[t * top + i] = bins[i]
        }
        var out = LongArray(frames * top * 2 + 16)
        var size = 0
        for (t in 0 until frames) for (i in 0 until top) {
            val f = peaks[t * top + i]
            if (f < 0) break
            var linked = 0
            var gap = 1
            while (gap <= MAX_GAP && t + gap < frames && linked < fan) {
                for (j in 0 until top) {
                    val g = peaks[(t + gap) * top + j]
                    if (g < 0 || linked >= fan) break
                    if (g - f < SPAN && f - g < SPAN) {
                        if (size == out.size) out = out.copyOf(size * 2)
                        val hash = (f.toLong() shl 15) or (g.toLong() shl 6) or gap.toLong()
                        out[size++] = (hash shl 16) or t.toLong()
                        linked++
                    }
                }
                gap++
            }
        }
        return out.copyOf(size)
    }

    /** Relief des tranches `t` et `t + 1`, calculées ensemble : une seule FFT pour deux sons réels. */
    private fun relief(samples: FloatArray, start: Int, t: Int, frames: Int, re: DoubleArray, im: DoubleArray, sums: DoubleArray,
                       rows: Array<FloatArray>, tops: Array<FloatArray>) {
        val one = t < frames
        val two = t + 1 < frames
        if (!one) { tops[t and 3].fill(-9f) }
        if (!two) { tops[(t + 1) and 3].fill(-9f) }
        if (!one) return
        val at = start + t * HOP
        for (k in 0 until FFT) {
            re[k] = samples[at + k] * window[k]
            im[k] = if (two) samples[at + HOP + k] * window[k] else 0.0
        }
        fft(re, im)
        val a = rows[t and 3]
        val b = rows[(t + 1) and 3]
        for (i in 0 until BINS) {
            val k = i + LOW
            val m = FFT - k
            val ar = (re[k] + re[m]) / 2; val ai = (im[k] - im[m]) / 2
            val br = (im[k] + im[m]) / 2; val bi = (re[m] - re[k]) / 2
            a[i] = log10(sqrt(ar * ar + ai * ai) + 1e-4).toFloat()
            if (two) b[i] = log10(sqrt(br * br + bi * bi) + 1e-4).toFloat()
        }
        flatten(a, tops[t and 3], sums)
        if (two) flatten(b, tops[(t + 1) and 3], sums)
    }

    /** Enlève la moyenne des fréquences voisines, puis note le maximum autour de chaque fréquence. */
    private fun flatten(row: FloatArray, max: FloatArray, sums: DoubleArray) {
        for (i in 0 until BINS) sums[i + 1] = sums[i] + row[i]
        val first = row[0].toDouble()
        val last = row[BINS - 1].toDouble()
        for (i in 0 until BINS) {
            val low = i - SMOOTH
            val high = i + SMOOTH
            var sum = sums[minOf(BINS, high + 1)] - sums[maxOf(0, low)]
            if (low < 0) sum -= low * first
            if (high >= BINS) sum += (high - BINS + 1) * last
            max[i] = (sum / (2 * SMOOTH + 1)).toFloat()
        }
        for (i in 0 until BINS) row[i] -= max[i]
        for (i in 0 until BINS) {
            var best = -9f
            for (j in maxOf(0, i - AROUND)..minOf(BINS - 1, i + AROUND)) if (row[j] > best) best = row[j]
            max[i] = best
        }
    }

    /** Résultat d'une recherche : numéro du morceau, force, et décalage en tranches. */
    class Hit(val number: Int, val score: Int, val offset: Int)

    /**
     * Au micro, on cherche plusieurs fois de suite. Un résultat très net suffit ; sinon il en faut deux d'accord
     * (même morceau, qui avance au même rythme que l'écoute). Le hasard ne tombe pas deux fois au même endroit.
     */
    class Confirmation {
        private var number = -1
        private var start = 0.0

        /** `position` : début de l'extrait dans le morceau ; `heard` : début de l'extrait dans l'écoute. */
        fun accepts(number: Int, score: Int, position: Double, heard: Double): Boolean {
            val from = position - heard
            val agreed = this.number == number && kotlin.math.abs(start - from) < 0.3
            this.number = number
            start = from
            return score >= OBVIOUS || agreed
        }
    }

    /**
     * Cherche un extrait dans des listes triées d'empreintes (`size` éléments, lus par `get`).
     * Le bon morceau accumule beaucoup d'empreintes au même décalage ; le hasard, non.
     */
    fun search(samples: FloatArray, lists: List<Sorted>, alive: (Int) -> Boolean): Hit? {
        // Un vote par empreinte commune : numéro << 16 | décalage. Triés ensuite, donc sans table ni objets.
        var votes = LongArray(1 shl 16)
        var size = 0
        for (shift in SHIFTS) {
            for (print in prints(samples, shift, 5, 12)) {
                val hash = print ushr 16
                val time = (print and 0xFFFF).toInt()
                for (list in lists) {
                    val from = firstAtLeast(list, hash shl 32, 0)
                    val to = firstAtLeast(list, (hash + 1) shl 32, from)
                    // Une empreinte présente partout ne dit rien : on l'ignore, sans avantager personne.
                    if (to - from > COMMON) continue
                    for (at in from until to) {
                        val value = list.get(at)
                        val offset = (((value and 0xFFFF).toInt() - time + 32_768) and 0xFFFF).toLong()
                        if (size == votes.size) votes = votes.copyOf(size * 2)
                        votes[size++] = (((value ushr 16) and 0xFFFF) shl 16) or offset
                    }
                }
            }
        }
        votes.sort(0, size)
        val best = ArrayList<Hit>()
        var i = 0
        var previous = -2L
        var previousCount = 0
        while (i < size) {
            val vote = votes[i]
            var j = i + 1
            while (j < size && votes[j] == vote) j++
            // L'extrait tombe entre deux tranches : on compte aussi le décalage voisin.
            val near = previous == vote - 1 && previous ushr 16 == vote ushr 16
            val score = (j - i) + (if (near) previousCount else 0)
            val number = (vote ushr 16).toInt()
            val last = best.lastOrNull()
            if (last == null || last.number != number) best.add(Hit(number, score, (vote and 0xFFFF).toInt() - 32_768))
            else if (score > last.score) best[best.size - 1] = Hit(number, score, (vote and 0xFFFF).toInt() - 32_768)
            previous = vote
            previousCount = j - i
            i = j
        }
        best.removeAll { !alive(it.number) }
        val winner = best.maxByOrNull { it.score } ?: return null
        val others = best.filter { it !== winner }.map { it.score }.sorted()
        val sure = if (others.size >= 8) {
            // Très au-dessus du bruit de fond, même si le titre existe en double (son et clip), ou loin devant le second.
            val noise = others[others.size / 2]
            winner.score * 2 >= noise * 7 || winner.score * 10 >= others.last() * 18
        } else winner.score >= FEW_SONGS
        return if (sure && winner.score >= MINIMUM) winner else null
    }

    /** Première place dont la valeur atteint `key`. */
    private fun firstAtLeast(list: Sorted, key: Long, from: Int): Int {
        var low = from
        var high = list.size
        while (low < high) {
            val mid = (low + high) ushr 1
            if (list.get(mid) < key) low = mid + 1 else high = mid
        }
        return low
    }

    /** Liste triée d'empreintes, en mémoire ou dans un fichier. */
    interface Sorted {
        val size: Int
        fun get(index: Int): Long
    }

    /** FFT en place (radix 2). */
    private fun fft(re: DoubleArray, im: DoubleArray) {
        val n = re.size
        var j = 0
        for (i in 1 until n) {
            var bit = n shr 1
            while (j and bit != 0) { j = j xor bit; bit = bit shr 1 }
            j = j xor bit
            if (i < j) {
                val tr = re[i]; re[i] = re[j]; re[j] = tr
                val ti = im[i]; im[i] = im[j]; im[j] = ti
            }
        }
        var size = 2
        while (size <= n) {
            val halfSize = size / 2
            val step = n / size
            var i = 0
            while (i < n) {
                var k = 0
                for (m in i until i + halfSize) {
                    val c = cosTable[k]; val s = sinTable[k]
                    val tr = re[m + halfSize] * c - im[m + halfSize] * s
                    val ti = re[m + halfSize] * s + im[m + halfSize] * c
                    re[m + halfSize] = re[m] - tr; im[m + halfSize] = im[m] - ti
                    re[m] += tr; im[m] += ti
                    k += step
                }
                i += size
            }
            size *= 2
        }
    }
}
