package com.faxel.app.data

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Trouve les filigranes tout seul, sans dépendance à Android (même calcul que WatermarkFinder.swift et watermark.py).
 *
 * Un vrai logo garde le même relief, au même endroit, pendant que ce qui l'entoure change ; ou bien il apparaît et
 * disparaît d'un coup alors que le reste ne bouge pas. On travaille sur des images grises réduites, cinq par seconde.
 */
class WatermarkFinder(private val frames: List<ByteArray>, private val w: Int, private val h: Int, private val fps: Float) {
    /** `box` : gauche, haut, droite, bas (proportions). `on` : présence dans chaque image. */
    class Zone(val px: IntArray, val on: BooleanArray, var score: Float) {
        var box = FloatArray(4)
        var sure = false
        val share get() = on.count { it }.toFloat() / on.size
    }

    private val count = frames.size
    private val unit = min(w, h) / 40f

    private fun gx(t: Int, x: Int, y: Int): Int {
        if (x <= 0 || x >= w - 1) return 0
        val f = frames[t]
        val i = y * w + x
        return (f[i + 1].toInt() and 255) - (f[i - 1].toInt() and 255)
    }

    private fun gy(t: Int, x: Int, y: Int): Int {
        if (y <= 0 || y >= h - 1) return 0
        val f = frames[t]
        val i = y * w + x
        return (f[i + w].toInt() and 255) - (f[i - w].toInt() and 255)
    }

    fun detect(): List<Zone> {
        if (count < 5) return emptyList()
        val length = min(count, max(6, (3 * fps).toInt()))
        val starts = (0 until max(1, count - length + 1) step max(1, length / 2)).toList()
        val spans = starts.map { it to it + length } + (if (count > length) listOf(0 to count) else emptyList())
        val candidates = ArrayList<Pair<IntArray, Int>>()
        for ((a, b) in spans) {          // le même relief, dans le même sens, pendant toute la tranche
            val sx = FloatArray(w * h)
            val sy = FloatArray(w * h)
            val total = FloatArray(w * h)
            for (t in a until b) for (y in 0 until h) for (x in 0 until w) {
                val i = y * w + x
                val dx = gx(t, x, y).toFloat()
                val dy = gy(t, x, y).toFloat()
                sx[i] += dx; sy[i] += dy
                if (dx != 0f || dy != 0f) total[i] += sqrt(dx * dx + dy * dy)
            }
            val n = (b - a).toFloat()
            val size = FloatArray(w * h) { sqrt(sx[it] * sx[it] + sy[it] * sy[it]) / n }
            for (limit in floatArrayOf(9f, 18f)) {
                val mask = BooleanArray(w * h) { size[it] > limit && size[it] / (total[it] / n + 2) > 0.8f }
                for (box in boxes(mask, size)) candidates.add(box to a)
            }
        }
        val stats = starts.map { overTime(it, it + length) }
        for (k in 0 until starts.size - 2) {   // une petite zone apparaît ou disparaît d'un coup
            val (m1, d1) = stats[k]
            val (m2, d2) = stats[k + 2]
            val jump = FloatArray(w * h) { abs(m2[it] - m1[it]) }
            val mask = BooleanArray(w * h) { jump[it] > 12 && max(d1[it], d2[it]) < 0.6f * jump[it] }
            if (mask.count { it } < 0.06f * w * h) for (box in boxes(mask, jump)) { candidates.add(box to starts[k]); candidates.add(box to starts[k + 2]) }
        }
        val seen = ArrayList<Pair<IntArray, Int>>()
        var zones = ArrayList<Zone>()
        val pad = (unit * 0.6f).roundToInt()
        for ((box, start) in candidates) {
            if (seen.any { it.second == start && overlap(box, it.first).first > 0.6f }) continue
            seen.add(box to start)
            val px = intArrayOf(max(0, box[0] - pad), max(0, box[1] - pad), min(w, box[2] + pad), min(h, box[3] + pad))
            measure(px, start, min(count, start + length))?.let { zones.add(it) }
        }
        zones.sortByDescending { it.score }
        val alone = ArrayList<Zone>()
        for (zone in zones) if (alone.all { val (union, small) = overlap(zone.px, it.px); union < 0.12f && small < 0.6f }) alone.add(zone)
        zones = join(ArrayList(alone.take(14)))
        if (zones.isEmpty()) return emptyList()
        // Un logo présent du début à la fin l'emporte sur un détail du décor.
        zones.sortByDescending { it.score * (if (it.share >= 0.85f) 1.5f else 1f) }
        val best = zones[0]
        best.sure = (best.share >= 0.85f && best.score >= 2 * LEAST) || best.score >= 60
        if (!best.sure && best.score < 2.5f * LEAST) return emptyList()
        val kept = arrayListOf(best)
        for (zone in zones.drop(1)) {
            val agree = zone.on.indices.count { zone.on[it] == best.on[it] }.toFloat() / count
            val both = zone.on.indices.count { zone.on[it] && best.on[it] }.toFloat() / count
            if (best.sure && zone.score >= 0.55f * best.score && (zone.share >= 0.85f || agree > 0.92f || both < 0.06f) && kept.size < 6) {
                zone.sure = true
                kept.add(zone)
            }
        }
        // Un peu de marge : les bords des lettres se perdent dans l'image réduite.
        for (zone in kept) zone.box = floatArrayOf(
            max(0f, zone.px[0] - unit * 1.2f) / w, max(0f, zone.px[1] - unit * 0.6f) / h,
            min(w.toFloat(), zone.px[2] + unit * 1.2f) / w, min(h.toFloat(), zone.px[3] + unit * 0.6f) / h,
        )
        return kept
    }

    /** Dans quelles images le contenu fixe d'une zone tracée à la main est là. Toutes, si rien de net. */
    fun presence(box: FloatArray): BooleanArray {
        val all = BooleanArray(count) { true }
        val x0 = max(1, (box[0] * w).toInt())
        val y0 = max(1, (box[1] * h).toInt())
        val x1 = min(w - 1, ceil(box[2] * w).toInt())
        val y1 = min(h - 1, ceil(box[3] * h).toInt())
        if (x1 - x0 < 2 || y1 - y0 < 2 || count < 4) return all
        val length = min(count, max(4, (2 * fps).toInt()))
        var best = 0f
        var on = all
        for (start in 0 until max(1, count - length + 1) step max(1, length / 2)) {
            val (a, b) = mark(x0, y0, x1, y1, start until start + length)
            val power = energy(a, b)
            val found = steady(BooleanArray(count) { dot(it, x0, y0, x1, y1, a, b) / (power + 1e-3f) > 0.55f })
            val seen = found.count { it }
            val force = sqrt(power / a.size) * sqrt(seen.toFloat() / count)
            if (force > best && seen >= 4) { best = force; on = found }
        }
        return if (best > 2) on else all
    }

    /** Relief moyen de la zone sur ces images. */
    private fun mark(x0: Int, y0: Int, x1: Int, y1: Int, times: Iterable<Int>): Pair<FloatArray, FloatArray> {
        val bw = x1 - x0
        val a = FloatArray(bw * (y1 - y0))
        val b = FloatArray(a.size)
        var n = 0
        for (t in times) { n++; for (y in y0 until y1) for (x in x0 until x1) { val i = (y - y0) * bw + x - x0; a[i] += gx(t, x, y); b[i] += gy(t, x, y) } }
        for (i in a.indices) { a[i] /= max(1, n); b[i] /= max(1, n) }
        return a to b
    }

    private fun energy(a: FloatArray, b: FloatArray): Float { var s = 0.0; for (i in a.indices) s += a[i] * a[i] + b[i] * b[i]; return s.toFloat() }

    private fun dot(t: Int, x0: Int, y0: Int, x1: Int, y1: Int, a: FloatArray, b: FloatArray): Float {
        var s = 0.0
        val bw = x1 - x0
        for (y in y0 until y1) for (x in x0 until x1) { val i = (y - y0) * bw + x - x0; s += gx(t, x, y) * a[i] + gy(t, x, y) * b[i] }
        return s.toFloat()
    }

    /** Dans quelles images le candidat est là, et s'il se comporte comme un logo. */
    private fun measure(px: IntArray, start: Int, end: Int): Zone? {
        val (x0, y0, x1, y1) = px
        var (ta, tb) = mark(x0, y0, x1, y1, start until end)
        val own = FloatArray(count) { t ->
            var s = 0.0
            for (y in y0 until y1) for (x in x0 until x1) { val a = gx(t, x, y); val b = gy(t, x, y); s += a * a + b * b }
            s.toFloat()
        }
        var gain = FloatArray(count)
        var on = BooleanArray(count)
        repeat(2) {
            val power = energy(ta, tb)
            val dots = FloatArray(count) { dot(it, x0, y0, x1, y1, ta, tb) }
            gain = FloatArray(count) { dots[it] / (power + 1e-3f) }
            on = steady(BooleanArray(count) { gain[it] > 0.55f && dots[it] / (sqrt(own[it] * power) + 1e-3f) > 0.3f })
            if (on.count { it } < 4) return null
            val next = mark(x0, y0, x1, y1, on.indices.filter { on[it] })
            ta = next.first; tb = next.second
        }
        val seen = on.count { it }
        if (seen < max(5f, 0.08f * count)) return null
        // Ce qui entoure le logo change-t-il pendant qu'il tient ?
        val ring = (unit * 2).roundToInt()
        val times = on.indices.filter { on[it] }
        val moves = ArrayList<Float>()
        for (y in max(0, y0 - ring) until min(h, y1 + ring)) for (x in max(0, x0 - ring) until min(w, x1 + ring)) {
            if (x in x0 until x1 && y in y0 until y1) continue
            var s = 0.0
            var q = 0.0
            for (t in times) { val v = (frames[t][y * w + x].toInt() and 255).toDouble(); s += v; q += v * v }
            val m = s / seen
            moves.add(sqrt(max(0.0, q / seen - m * m)).toFloat())
        }
        if (moves.isEmpty()) return null
        val change = WatermarkRepair.median(moves.toFloatArray())
        val size = FloatArray(ta.size) { sqrt(ta[it] * ta[it] + tb[it] * tb[it]) }
        val level = WatermarkRepair.quantile(size, 0.85f)
        val bw = x1 - x0
        var same = 0.0
        var force = 0.0
        var strong = 0
        for (i in size.indices) {
            if (size[i] <= level) continue
            var total = 0.0
            for (t in times) { val a = gx(t, x0 + i % bw, y0 + i / bw).toFloat(); val b = gy(t, x0 + i % bw, y0 + i / bw).toFloat(); total += sqrt(a * a + b * b) }
            same += size[i] / (total / seen + 1)
            force += size[i]
            strong++
        }
        if (strong == 0) return null
        same /= strong
        force /= strong
        if (same < 0.72) return null
        var proof = ((change - 5) / 12).coerceIn(0f, 1f)
        val edges = (0 until count - 1).filter { on[it] != on[it + 1] }
        if (count - seen >= 5 && edges.isNotEmpty()) {
            // Il apparaît ou disparaît alors que le reste de l'image ne change pas.
            val jump = edges.map { i ->
                val a = frames[min(count - 1, i + 2)]
                val b = frames[max(0, i - 1)]
                var s = 0L
                for (k in a.indices) s += abs((a[k].toInt() and 255) - (b[k].toInt() and 255))
                s.toDouble() / a.size
            }.average()
            val present = FloatArray(seen) { gain[times[it]] }
            val absent = on.indices.filter { !on[it] }.map { gain[it] }.toFloatArray()
            if (jump < 14 && WatermarkRepair.quantile(present, 0.3f) > 0.75f)
                proof = max(proof, 0.9f * (1 - WatermarkRepair.median(absent) / 0.4f).coerceIn(0f, 1f))
        }
        val share = seen.toFloat() / count
        val score = (force * same * same * proof * sqrt(min(1f, seen / (2 * fps))) * (0.6f + 0.4f * share)).toFloat()
        return if (score >= LEAST) Zone(px, on, score) else null
    }

    /** Le logo et le pseudo juste dessous, au même rythme, ne font qu'une zone. */
    private fun join(zones: ArrayList<Zone>): ArrayList<Zone> {
        var again = true
        while (again) {
            again = false
            search@ for (i in zones.indices) for (j in i + 1 until zones.size) {
                val a = zones[i].px
                val b = zones[j].px
                val apart = max(max(a[0], b[0]) - min(a[2], b[2]), max(a[1], b[1]) - min(a[3], b[3]))
                val box = intArrayOf(min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3]))
                val agree = zones[i].on.indices.count { zones[i].on[it] == zones[j].on[it] }.toFloat() / count
                if (apart < unit * 1.5f && agree > 0.92f && box[2] - box[0] <= 0.65f * w && box[3] - box[1] <= 0.3f * h) {
                    zones[i] = Zone(box, zones[i].on, max(zones[i].score, zones[j].score) * 1.1f)
                    zones.removeAt(j)
                    again = true
                    break@search
                }
            }
        }
        zones.sortByDescending { it.score }
        return zones
    }

    /** Rectangles des groupes de pixels (lettres reliées entre elles), les plus nets d'abord. */
    private fun boxes(mask: BooleanArray, force: FloatArray): List<IntArray> {
        val ry = max(1, (unit * 0.6f).roundToInt())
        val rx = (unit * 1.3f).roundToInt()
        val tall = BooleanArray(w * h)
        val wide = BooleanArray(w * h)
        for (x in 0 until w) { var last = -99999; for (y in 0 until h + ry) { if (y < h && mask[y * w + x]) last = y; val at = y - ry; if (at >= 0 && last >= at - ry) tall[at * w + x] = true } }
        for (y in 0 until h) { var last = -99999; for (x in 0 until w + rx) { if (x < w && tall[y * w + x]) last = x; val at = x - rx; if (at >= 0 && last >= at - rx) wide[y * w + at] = true } }
        val out = ArrayList<Pair<Float, IntArray>>()
        for (group in WatermarkRepair.groups(wide, w, h)) {
            val own = group.filter { mask[it] }
            if (own.size < unit * 2) continue
            val box = intArrayOf(own.minOf { it % w }, own.minOf { it / w }, own.maxOf { it % w } + 1, own.maxOf { it / w } + 1)
            val bw = box[2] - box[0]
            val bh = box[3] - box[1]
            if (bw > 0.65f * w || bh > 0.3f * h || bw < unit || bh < unit * 0.6f) continue
            var sum = 0.0
            for (i in own) sum += force[i]
            out.add(sum.toFloat() to box)
        }
        return out.sortedByDescending { it.first }.take(6).map { it.second }
    }

    /** Moyenne et écart-type de chaque pixel. */
    private fun overTime(a: Int, b: Int): Pair<FloatArray, FloatArray> {
        val sum = DoubleArray(w * h)
        val square = DoubleArray(w * h)
        for (t in a until b) for (i in sum.indices) { val v = (frames[t][i].toInt() and 255).toDouble(); sum[i] += v; square[i] += v * v }
        val n = b - a
        return FloatArray(w * h) { (sum[it] / n).toFloat() } to FloatArray(w * h) { val m = sum[it] / n; sqrt(max(0.0, square[it] / n - m * m)).toFloat() }
    }

    companion object {
        /** Force minimale d'un candidat. */
        private const val LEAST = 14f

        /** (surface commune / réunion, surface commune / plus petite) */
        fun overlap(a: IntArray, b: IntArray): Pair<Float, Float> {
            val x = max(0, min(a[2], b[2]) - max(a[0], b[0])) * max(0, min(a[3], b[3]) - max(a[1], b[1])).toFloat()
            val one = (a[2] - a[0]) * (a[3] - a[1])
            val two = (b[2] - b[0]) * (b[3] - b[1])
            return x / (one + two - x + 1e-6f) to x / max(1, min(one, two))
        }

        /** Médiane sur 5 images : un avis isolé ne compte pas. */
        fun steady(flags: BooleanArray) = BooleanArray(flags.size) { t -> (-2..2).count { flags[(t + it).coerceIn(0, flags.size - 1)] } >= 3 }

        /** Passages regardés, (début, durée) en secondes : tout jusqu'à 30 s, sinon trois passages de 10 s. */
        fun spans(duration: Double): List<Pair<Double, Double>> =
            if (duration <= 30) listOf(0.0 to max(duration, 0.5)) else (0 until 3).map { (duration - 10) * it / 2 to 10.0 }
    }
}
