package com.faxel.app.data

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/** Petite image RVB (0…255) en nombres à virgule, lignes de haut en bas. */
class Patch(val width: Int, val height: Int, val data: FloatArray = FloatArray(width * height * 3)) {
    val area get() = width * height
}

/**
 * Retrait de filigrane, sans dépendance à Android (même calcul que WatermarkRepair.swift et watermark.py).
 *
 * Au lieu de deviner le logo image par image, on l'apprend une fois sur toute la vidéo :
 * 1. sa forme : les pixels qui s'écartent toujours, dans le même sens, de ce que leurs voisins annoncent ;
 * 2. sa transparence et sa couleur : on retrouve alors les vrais pixels en le soustrayant ;
 * 3. là où il est opaque, on relie les deux bords les plus ressemblants à travers le trait, avec la texture d'à côté.
 * Dans chaque image, on vérifie d'abord que le logo est bien là : un logo qui change de coin est suivi à l'image près.
 */
class WatermarkRepair private constructor(private val scale: Int) {
    /** Un logo a été trouvé dans la zone. */
    var found = false
        private set
    lateinit var mask: BooleanArray
        private set
    private lateinit var filler: Filler
    private lateinit var use: FloatArray
    private lateinit var clear: FloatArray
    private lateinit var offset: FloatArray
    private lateinit var inside: IntArray
    private lateinit var gain: FloatArray
    private lateinit var shift: FloatArray
    private lateinit var told: FloatArray
    private lateinit var work: FloatArray
    private lateinit var spare: FloatArray

    constructor(images: List<Patch>, beside: List<Patch>, box: IntArray, scale: Int = 1) : this(scale) { learn(images, beside, box) }

    /** Rien de fixe dans la zone tracée à la main : on la remplit entièrement, dans toutes les images. */
    constructor(solid: IntArray, width: Int, height: Int, scale: Int = 1) : this(scale) {
        found = true
        mask = BooleanArray(width * height) { val x = it % width; val y = it / width; x >= solid[0] && x < solid[2] && y >= solid[1] && y < solid[3] }
        filler = Filler(mask, width, height, scale)
        val m = filler.count
        use = FloatArray(m)
        clear = FloatArray(m) { 1f }
        offset = FloatArray(m * 3)
        inside = IntArray(0)
        gain = FloatArray(0)
        shift = FloatArray(0)
        told = FloatArray(m * 3)
        work = FloatArray(width * height * 3)
        spare = FloatArray(width * height * 3)
    }

    private fun learn(images: List<Patch>, beside: List<Patch>, box: IntArray) {
        val w = images[0].width
        val h = images[0].height
        val core = findMask(images, beside, box, scale)
        found = core.count { it } >= 12
        mask = if (found) shade(images, beside, core, scale) else core
        if (!found) return
        val gaps = Gaps(images, mask, scale)
        filler = gaps.filler
        val m = filler.count
        val n = images.size
        val empty = Gaps(beside, mask, scale)
        val wrong = FloatArray(m) { p ->
            var sum = 0.0
            for (i in 0 until n) for (c in 0 until 3) { val d = empty.read[i][p * 3 + c] - empty.told[i][p * 3 + c]; sum += d * d }
            max(4.0, sum / (n * 3)).toFloat()
        }
        // Erreur attendue du remplissage, selon la distance au bord.
        val step = IntArray(m) { min((filler.near[it] / (2 * scale)).toInt(), 20) }
        val error = FloatArray(m) { 25f }
        for (k in 0..20) {
            val at = (0 until m).filter { step[it] == k }
            if (at.isEmpty()) continue
            val usual = median(FloatArray(at.size) { wrong[at[it]] }) * 1.3f
            for (p in at) error[p] = usual
        }
        val isCore = BooleanArray(m) { core[filler.places[it]] }
        inside = (0 until m).filter { isCore[it] }.toIntArray()
        val mr = gaps.mean(gaps.read)
        val mt = gaps.mean(gaps.told)
        val power = FloatArray(m)
        val slope = FloatArray(m)
        for (p in 0 until m) {
            var vv = 0.0
            var rv = 0.0
            for (i in 0 until n) for (c in 0 until 3) {
                val k = p * 3 + c
                val dt = gaps.told[i][k] - mt[k]
                vv += dt * dt
                rv += dt * (gaps.read[i][k] - mr[k])
            }
            power[p] = vv.toFloat()
            slope[p] = (rv / (vv + 1)).coerceIn(0.0, 1.1).toFloat()
        }
        val colors = ArrayList<FloatArray>()
        val good = inside.filter { slope[it] < 0.8f && power[it] / n / 3 > 60 }
        if (good.size > 30) colors.add(FloatArray(3) { c ->
            median(FloatArray(good.size) { val p = good[it]; (mr[p * 3 + c] - slope[p] * mt[p * 3 + c]) / (1 - slope[p]) }).coerceIn(0f, 255f)
        })
        colors.add(floatArrayOf(255f, 255f, 255f))
        colors.add(FloatArray(3) { c -> quantile(FloatArray(inside.size) { mr[inside[it] * 3 + c] }, 0.9f) })
        // La bonne couleur est celle qui explique le mieux chaque image.
        var best: Fit? = null
        var bestScore = 0f
        var bestColor = colors[0]
        for (color in colors) {
            val fit = Fit(gaps, color)
            val score = median(FloatArray(inside.size) { fit.left[inside[it]] })
            if (best == null || score < bestScore * 0.92f) { best = fit; bestScore = score; bestColor = color }
        }
        val fit = best!!
        // Ombre : plus sombre que le fond alors que le logo est clair. Sa couleur est le noir.
        if ((bestColor[0] + bestColor[1] + bestColor[2]) / 3 > 90) {
            val black = Fit(gaps, FloatArray(3))
            for (p in 0 until m) {
                if (isCore[p]) continue
                val gap = (mr[p * 3] - mt[p * 3] + mr[p * 3 + 1] - mt[p * 3 + 1] + mr[p * 3 + 2] - mt[p * 3 + 2]) / 3
                if (gap < -0.3f && black.a[p] > 0.5f && black.left[p] <= fit.left[p] * 1.1f + 1) {
                    fit.a[p] = black.a[p]; fit.left[p] = black.left[p]; fit.size[p] = black.size[p]
                }
            }
        }
        use = FloatArray(m)
        clear = FloatArray(m)
        offset = FloatArray(m * 3)
        for (p in 0 until m) {
            val a = fit.a[p].coerceIn(0f, 1f)
            val safe = max(a, 0.05f)
            val doubt = fit.left[p] / (fit.size[p] * n + 1) + (0.08f * (1 - a)) * (0.08f * (1 - a))
            val noise = (20 + doubt * fit.size[p] + max(0f, fit.left[p] - a * a * error[p])) / (safe * safe)
            val part = if (a > 0.3f) (1 / noise) / (1 / noise + 1 / error[p]) else 0f
            use[p] = if (part < 0.15f) 0f else part
            clear[p] = safe
            // Décalage calé sur la moyenne du remplissage : aucune trace constante ne peut rester.
            for (c in 0 until 3) offset[p * 3 + c] = mr[p * 3 + c] - safe * mt[p * 3 + c]
        }
        // Modèle « logo présent » de chaque pixel, pour savoir image par image s'il est là.
        gain = FloatArray(inside.size) { fit.a[inside[it]].coerceIn(0f, 1f) }
        shift = FloatArray(inside.size * 3) { val p = inside[it / 3]; mr[p * 3 + it % 3] - gain[it / 3] * mt[p * 3 + it % 3] }
        told = FloatArray(m * 3)
        work = FloatArray(w * h * 3)
        spare = FloatArray(w * h * 3)
    }

    /** Transparence de chaque pixel si le logo est de cette couleur. */
    private class Fit(gaps: Gaps, color: FloatArray) {
        val a = FloatArray(gaps.filler.count)
        val left = FloatArray(gaps.filler.count)
        val size = FloatArray(gaps.filler.count)

        init {
            val n = gaps.read.size
            for (p in a.indices) {
                var xy = 0.0
                var xx = 0.0
                for (i in 0 until n) for (c in 0 until 3) {
                    val x = gaps.told[i][p * 3 + c] - color[c]
                    xy += x * (gaps.read[i][p * 3 + c] - color[c])
                    xx += x * x
                }
                val k = xy / (xx + 50)
                var rest = 0.0
                for (i in 0 until n) for (c in 0 until 3) {
                    val d = gaps.read[i][p * 3 + c] - color[c] - k * (gaps.told[i][p * 3 + c] - color[c])
                    rest += d * d
                }
                a[p] = k.toFloat()
                left[p] = (rest / (n * 3)).toFloat()
                size[p] = (xx / (n * 3)).toFloat()
            }
        }
    }

    /** Répare l'extrait sur place. Renvoie faux, sans rien changer, si le logo n'est pas dans cette image. */
    fun apply(image: Patch, beside: Patch?): Boolean {
        if (!found) return false
        filler.fill(image.data, work)
        val m = filler.count
        for (p in 0 until m) { val at = filler.places[p] * 3; for (c in 0 until 3) told[p * 3 + c] = work[at + c] }
        var with = 0.0
        var without = 0.0
        for (k in inside.indices) {
            val p = inside[k]
            val at = filler.places[p] * 3
            for (c in 0 until 3) {
                val read = image.data[at + c]
                val t = told[p * 3 + c]
                with += abs(read - gain[k] * t - shift[k * 3 + c])
                without += abs(read - t)
            }
        }
        if (with >= without && inside.isNotEmpty()) return false
        // Le grain d'à côté, sans ses contours : un bord net du voisin n'a rien à faire ici.
        if (beside != null && filler.hasGrain) {
            smooth(beside.data, work, spare, image.width, image.height, scale)
            for (p in 0 until m) {
                val k = filler.grain[p]
                if (k > 0) { val at = filler.places[p] * 3; for (c in 0 until 3) told[p * 3 + c] += (beside.data[at + c] - work[at + c]).coerceIn(-14f, 14f) * k }
            }
        }
        for (p in 0 until m) {
            val at = filler.places[p] * 3
            for (c in 0 until 3) {
                var value = told[p * 3 + c]
                if (use[p] > 0) value += (((image.data[at + c] - offset[p * 3 + c]) / clear[p]).coerceIn(0f, 255f) - value) * use[p]
                image.data[at + c] = floor((value + 0.5f).coerceIn(0f, 255f))
            }
        }
        return true
    }

    /** Remplit un masque fixe à partir des pixels propres, dans quatre paires de directions opposées. */
    private class Filler(mask: BooleanArray, private val w: Int, private val h: Int, private val scale: Int) {
        val places: IntArray = mask.indices.filter { mask[it] }.toIntArray()
        val count get() = places.size
        /** Trois pixels propres au bout de chaque direction. */
        private val samples = IntArray(count * 24)
        private val reach = FloatArray(count * 8)
        val near = FloatArray(count)
        val soft = FloatArray(count)
        val grain = FloatArray(count)
        val hasGrain: Boolean
        private val hasSoft: Boolean
        private val calm by lazy { FloatArray(w * h * 3) }
        private val spare by lazy { FloatArray(w * h * 3) }

        init {
            for (p in places.indices) {
                val y = places[p] / w
                val x = places[p] % w
                var least = 200f
                for (q in 0 until 8) {
                    val dy = DY[q]
                    val dx = DX[q]
                    var k = 0
                    var far = 0
                    while (true) {
                        k++
                        val yy = y + dy * k
                        val xx = x + dx * k
                        if (yy < 0 || yy >= h || xx < 0 || xx >= w) break
                        if (!mask[yy * w + xx]) { far = k; break }
                    }
                    reach[p * 8 + q] = far * STEP[q]
                    if (far > 0) least = min(least, far * STEP[q])
                    for (i in 0 until 3) {
                        samples[p * 24 + q * 3 + i] = ((y + dy * (far + i)).coerceIn(0, h - 1) * w + (x + dx * (far + i)).coerceIn(0, w - 1)) * 3
                    }
                }
                near[p] = least
                soft[p] = ((least - 2 * scale) / (5 * scale)).coerceIn(0f, 1f)
                grain[p] = ((least - 4 * scale) / (5 * scale)).coerceIn(0f, 1f)
            }
            hasSoft = soft.any { it > 0 }
            hasGrain = grain.any { it > 0 }
        }

        /** `out` : copie de `image` avec les pixels masqués remplis ; loin des bords, les stries sont lissées. */
        fun fill(image: FloatArray, out: FloatArray) {
            image.copyInto(out)
            for (p in places.indices) {
                var r = 0f; var g = 0f; var b = 0f
                var weights = 1e-9f
                for (pair in 0 until 4) {
                    val q = pair * 2
                    val n1 = reach[p * 8 + q]
                    val n2 = reach[p * 8 + q + 1]
                    if (n1 <= 0 && n2 <= 0) continue
                    val s = p * 24 + q * 3
                    val i0 = samples[s]; val i1 = samples[s + 1]; val i2 = samples[s + 2]
                    val j0 = samples[s + 3]; val j1 = samples[s + 4]; val j2 = samples[s + 5]
                    val r1 = (image[i0] + image[i1] + image[i2]) / 3; val r2 = (image[j0] + image[j1] + image[j2]) / 3
                    val g1 = (image[i0 + 1] + image[i1 + 1] + image[i2 + 1]) / 3; val g2 = (image[j0 + 1] + image[j1 + 1] + image[j2 + 1]) / 3
                    val b1 = (image[i0 + 2] + image[i1 + 2] + image[i2 + 2]) / 3; val b2 = (image[j0 + 2] + image[j1 + 2] + image[j2 + 2]) / 3
                    if (n1 > 0 && n2 > 0) {
                        val span = max(n1 + n2, 1f)
                        val apart = (abs(r1 - r2) + abs(g1 - g2) + abs(b1 - b2)) / 30
                        val weight = 1 / (span * span) / (1 + apart * apart)
                        r += (r1 * n2 + r2 * n1) / span * weight
                        g += (g1 * n2 + g2 * n1) / span * weight
                        b += (b1 * n2 + b2 * n1) / span * weight
                        weights += weight
                    } else {
                        val one = n1 > 0
                        val length = 3 * (if (one) n1 else n2) + 1
                        val weight = 1 / (length * length)
                        r += (if (one) r1 else r2) * weight
                        g += (if (one) g1 else g2) * weight
                        b += (if (one) b1 else b2) * weight
                        weights += weight
                    }
                }
                val at = places[p] * 3
                out[at] = r / weights; out[at + 1] = g / weights; out[at + 2] = b / weights
            }
            if (!hasSoft) return
            smooth(out, calm, spare, w, h, scale)
            for (p in places.indices) {
                val k = soft[p]
                if (k > 0) { val at = places[p] * 3; for (c in at until at + 3) out[c] += (calm[c] - out[c]) * k }
            }
        }
    }

    /** Pixels masqués de chaque image : valeur lue et valeur annoncée par les voisins. */
    private class Gaps(images: List<Patch>, mask: BooleanArray, scale: Int) {
        val filler = Filler(mask, images[0].width, images[0].height, scale)
        val read = images.map { image -> pick(image.data) }
        val told: List<FloatArray>

        init {
            val work = FloatArray(images[0].data.size)
            told = images.map { image -> filler.fill(image.data, work); pick(work) }
        }

        private fun pick(data: FloatArray): FloatArray {
            val out = FloatArray(filler.count * 3)
            for (p in filler.places.indices) { val at = filler.places[p] * 3; out[p * 3] = data[at]; out[p * 3 + 1] = data[at + 1]; out[p * 3 + 2] = data[at + 2] }
            return out
        }

        fun mean(list: List<FloatArray>): FloatArray {
            val sum = DoubleArray(filler.count * 3)
            for (values in list) for (i in sum.indices) sum[i] += values[i].toDouble()
            return FloatArray(sum.size) { (sum[it] / list.size).toFloat() }
        }

        /** Écart moyen dans le temps (valeur lue moins valeur annoncée). */
        fun bias(): FloatArray {
            val r = mean(read)
            val t = mean(told)
            return FloatArray(r.size) { r[it] - t[it] }
        }

        fun largest(): FloatArray { val b = bias(); return FloatArray(filler.count) { max(abs(b[it * 3]), max(abs(b[it * 3 + 1]), abs(b[it * 3 + 2]))) } }
    }

    companion object {
        private val DY = intArrayOf(0, 0, -1, 1, -1, 1, -1, 1)
        private val DX = intArrayOf(-1, 1, 0, 0, -1, 1, 1, -1)
        private val STEP = floatArrayOf(1f, 1f, 1f, 1f, 1.4142135f, 1.4142135f, 1.4142135f, 1.4142135f)

        /** Valeur sous laquelle se trouve la part `q` des nombres (interpolée). */
        fun quantile(values: FloatArray, q: Float): Float {
            if (values.isEmpty()) return 0f
            val sorted = values.sortedArray()
            val at = q.toDouble() * (sorted.size - 1)
            val low = floor(at).toInt()
            val high = min(low + 1, sorted.size - 1)
            return (sorted[low] + (sorted[high] - sorted[low]) * (at - low)).toFloat()
        }

        fun median(values: FloatArray) = quantile(values, 0.5f)

        /** Élargit un masque d'un disque de rayon `radius`. */
        fun dilate(mask: BooleanArray, w: Int, h: Int, radius: Int): BooleanArray {
            val out = mask.copyOf()
            val disc = ArrayList<IntArray>()
            for (y in -radius..radius) for (x in -radius..radius) if (y * y + x * x <= radius * radius + 1) disc.add(intArrayOf(y, x))
            for (i in mask.indices) {
                if (!mask[i]) continue
                val y = i / w
                val x = i % w
                // Un pixel entouré de pixels du masque n'apporte rien.
                if (x > 0 && x < w - 1 && y > 0 && y < h - 1 && mask[i - 1] && mask[i + 1] && mask[i - w] && mask[i + w]) continue
                for (d in disc) {
                    val yy = y + d[0]
                    val xx = x + d[1]
                    if (yy in 0 until h && xx in 0 until w) out[yy * w + xx] = true
                }
            }
            return out
        }

        /** Ouverture 2 × 2 : enlève les points et les traits d'un pixel. */
        private fun despeckle(mask: BooleanArray, w: Int, h: Int): BooleanArray {
            val out = BooleanArray(mask.size)
            for (y in 0 until h - 1) for (x in 0 until w - 1) {
                val i = y * w + x
                if (mask[i] && mask[i + 1] && mask[i + w] && mask[i + w + 1]) { out[i] = true; out[i + 1] = true; out[i + w] = true; out[i + w + 1] = true }
            }
            return out
        }

        /** Groupes de pixels voisins (4 côtés). */
        fun groups(mask: BooleanArray, w: Int, h: Int): List<IntArray> {
            val left = mask.copyOf()
            val stack = IntArray(mask.size)
            val out = ArrayList<IntArray>()
            for (start in left.indices) {
                if (!left[start]) continue
                left[start] = false
                var top = 0
                var size = 0
                val group = IntList()
                stack[top++] = start
                while (top > 0) {
                    val i = stack[--top]
                    group.add(i)
                    size++
                    val x = i % w
                    if (x + 1 < w && left[i + 1]) { left[i + 1] = false; stack[top++] = i + 1 }
                    if (x > 0 && left[i - 1]) { left[i - 1] = false; stack[top++] = i - 1 }
                    if (i + w < w * h && left[i + w]) { left[i + w] = false; stack[top++] = i + w }
                    if (i >= w && left[i - w]) { left[i - w] = false; stack[top++] = i - w }
                }
                out.add(group.toArray())
            }
            return out
        }

        private class IntList {
            private var data = IntArray(64)
            private var size = 0
            fun add(value: Int) { if (size == data.size) data = data.copyOf(size * 2); data[size++] = value }
            fun toArray() = data.copyOf(size)
        }

        /** Moyenne glissante carrée, bords prolongés, sur `channels` couleurs entrelacées. */
        fun blur(
            input: FloatArray, w: Int, h: Int, channels: Int, radius: Int,
            half: FloatArray = FloatArray(input.size), out: FloatArray = FloatArray(input.size),
        ): FloatArray {
            val size = 2 * radius + 1
            for (y in 0 until h) for (c in 0 until channels) {
                val row = y * w * channels + c
                var sum = 0.0
                for (k in -radius..radius) sum += input[row + k.coerceIn(0, w - 1) * channels]
                for (x in 0 until w) {
                    half[row + x * channels] = (sum / size).toFloat()
                    sum += input[row + min(w - 1, x + radius + 1) * channels] - input[row + max(0, x - radius) * channels]
                }
            }
            // Ligne après ligne, pour ne pas sauter d'un bout à l'autre de la mémoire.
            val stride = w * channels
            val sums = DoubleArray(stride)
            for (k in -radius..radius) { val row = k.coerceIn(0, h - 1) * stride; for (i in 0 until stride) sums[i] += half[row + i] }
            for (y in 0 until h) {
                val row = y * stride
                val next = min(h - 1, y + radius + 1) * stride
                val last = max(0, y - radius) * stride
                for (i in 0 until stride) {
                    out[row + i] = (sums[i] / size).toFloat()
                    sums[i] += half[next + i] - half[last + i]
                }
            }
            return out
        }

        private fun smooth(input: FloatArray, out: FloatArray, spare: FloatArray, w: Int, h: Int, scale: Int) {
            blur(input, w, h, 3, 3 * scale, spare, out)
            blur(out, w, h, 3, 2 * scale, spare, out)
        }

        /** Moyenne et mouvement (écart-type moyen des trois couleurs) de chaque pixel dans le temps. */
        private fun overTime(images: List<Patch>): Pair<FloatArray, FloatArray> {
            val size = images[0].data.size
            val sum = DoubleArray(size)
            val square = DoubleArray(size)
            for (image in images) for (i in 0 until size) { val v = image.data[i].toDouble(); sum[i] += v; square[i] += v * v }
            val n = images.size
            val mean = FloatArray(size) { (sum[it] / n).toFloat() }
            val move = FloatArray(size / 3) { p ->
                var total = 0.0
                for (c in 0 until 3) { val m = sum[p * 3 + c] / n; total += sqrt(max(0.0, square[p * 3 + c] / n - m * m)) }
                (total / 3).toFloat()
            }
            return mean to move
        }

        private fun relief(mean: FloatArray, w: Int, h: Int, radius: Int): FloatArray {
            val calm = blur(mean, w, h, 3, radius)
            return FloatArray(w * h) { p -> max(abs(mean[p * 3] - calm[p * 3]), max(abs(mean[p * 3 + 1] - calm[p * 3 + 1]), abs(mean[p * 3 + 2] - calm[p * 3 + 2]))) }
        }

        /** Forme du logo dans la zone `box`. `beside` : la même surface juste à côté, sans logo, qui sert d'étalon. */
        private fun findMask(images: List<Patch>, beside: List<Patch>, box: IntArray, scale: Int): BooleanArray {
            val w = images[0].width
            val h = images[0].height
            val zone = BooleanArray(w * h) { val x = it % w; val y = it / w; x >= box[0] && x < box[2] && y >= box[1] && y < box[3] }
            val radius = max(4.0, min(30.0 * scale, (box[3] - box[1]) * 0.35)).toInt()
            val (here, move) = overTime(images)
            val (there, moveBeside) = overTime(beside)
            val relief = relief(here, w, h, radius)
            val limit = max(7f, quantile(relief(there, w, h, radius), 0.97f))
            val rest = quantile(moveBeside, 0.1f)
            var mask = despeckle(BooleanArray(w * h) { zone[it] && (relief[it] > limit || (move[it] < 0.45f * rest && rest > 6)) }, w, h)
            if (mask.count { it } < 12) return mask
            val room = dilate(zone, w, h, 6 * scale)
            for (round in 0 until 4) {
                val wide = dilate(mask, w, h, 4 * scale)
                for (i in wide.indices) wide[i] = wide[i] && room[i]
                val gaps = Gaps(images, wide, scale)
                val gap = gaps.largest()
                val level = (quantile(Gaps(beside, wide, scale).largest(), 0.97f) * 1.15f).coerceIn(5f, 45f)
                var next = BooleanArray(w * h)
                for (p in gap.indices) if (gap[p] > level) next[gaps.filler.places[p]] = true
                next = despeckle(next, w, h)
                // Les miettes loin du logo ne comptent pas.
                val least = max(10.0, 0.01 * next.count { it })
                val kept = BooleanArray(w * h)
                for (group in groups(dilate(next, w, h, 2 * scale), w, h)) {
                    val own = group.filter { next[it] }
                    if (own.size >= least) for (i in own) kept[i] = true
                }
                var changed = 0
                for (i in kept.indices) if (kept[i] != mask[i]) changed++
                val same = changed < 0.01 * max(mask.count { it }, 1)
                mask = kept
                if (same || mask.none { it }) break
            }
            return mask
        }

        /** Masque élargi à l'ombre et au halo de compression autour du logo. */
        private fun shade(images: List<Patch>, beside: List<Patch>, core: BooleanArray, scale: Int): BooleanArray {
            val w = images[0].width
            val h = images[0].height
            val base = dilate(core, w, h, 2 * scale)
            val wide = dilate(core, w, h, 9 * scale)
            val room = dilate(core, w, h, 7 * scale)
            val edge = FloatArray(w * h) { if (wide[it] && !core[it]) 1f else 0f }
            val weight = blur(edge, w, h, 1, 2 * scale)
            fun bias(set: List<Patch>): FloatArray {
                val gaps = Gaps(set, wide, scale)
                val gap = gaps.bias()
                val level = FloatArray(w * h)
                for (p in gaps.filler.places.indices) { val i = gaps.filler.places[p]; level[i] = (gap[p * 3] + gap[p * 3 + 1] + gap[p * 3 + 2]) / 3 * edge[i] }
                val calm = blur(level, w, h, 1, 2 * scale)
                return FloatArray(w * h) { abs(calm[it] / max(weight[it], 1e-3f)) * edge[it] }
            }
            val shadow = bias(images)
            val usual = bias(beside)
            val around = edge.indices.filter { edge[it] > 0 }
            val limit = if (around.isEmpty()) 1f else max(1f, quantile(FloatArray(around.size) { usual[around[it]] }, 0.9f))
            return BooleanArray(w * h) { base[it] || (room[it] && shadow[it] > limit) }
        }
    }
}

/** Une zone à nettoyer et la surface voisine, de même taille, qui sert d'étalon et de grain. Coordonnées en pixels de la vidéo. */
class RepairArea(box: FloatArray, videoWidth: Int, videoHeight: Int, others: List<FloatArray>) {
    val scale = max(1, Math.round(max(videoWidth, videoHeight) / 1280f))
    val left: Int
    val top: Int
    val width: Int
    val height: Int
    /** Haut de la surface voisine. */
    val besideTop: Int
    val inner: IntArray

    init {
        val pad = 16 * scale
        val x0 = (box[0] * videoWidth).toInt()
        val y0 = (box[1] * videoHeight).toInt()
        val x1 = ceil(box[2] * videoWidth).toInt()
        val y1 = ceil(box[3] * videoHeight).toInt()
        left = max(0, x0 - pad) / 2 * 2
        width = min(videoWidth, (x1 + pad + 1) / 2 * 2) - left
        val t = max(0, y0 - pad) / 2 * 2
        height = min(min(videoHeight, (y1 + pad + 1) / 2 * 2) - t, videoHeight / 4 * 2)
        top = t
        val above = top - height >= 0
        val below = top + 2 * height <= videoHeight
        val clash = others.any { min(it[3] * videoHeight, (top + 2 * height).toFloat()) > max(it[1] * videoHeight, (top + height).toFloat()) }
        besideTop = if (below && (!above || !clash)) top + height else if (above) top - height else top
        inner = intArrayOf(x0 - left, y0 - top, min(x1, videoWidth) - left, min(y1, top + height) - top)
    }
}
