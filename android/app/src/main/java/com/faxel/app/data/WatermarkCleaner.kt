package com.faxel.app.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.opengl.GLES20
import androidx.annotation.OptIn
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Callable
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

enum class WatermarkMode { ERASE, BLUR, PIXELS }

/** Une image de la vidéo gardée pour l'aperçu. */
class WatermarkMoment(val index: Int, val seconds: Double, val image: Bitmap)

/** Ce que l'app retient d'une vidéo pour y chercher un logo : des images grises réduites, cinq par seconde, et quelques vraies images. */
class WatermarkLook private constructor(
    val file: File, val facts: VideoFacts, val width: Int, val height: Int, val finder: WatermarkFinder, val moments: List<WatermarkMoment>,
) {
    val spans get() = WatermarkFinder.spans(facts.source.duration)

    companion object {
        const val RATE = 5.0
        private const val MOMENTS = 10

        @OptIn(UnstableApi::class)
        suspend fun open(context: Context, file: File, progress: (Float) -> Unit): WatermarkLook? {
            val facts = VideoFacts.of(file) ?: return null
            val spans = WatermarkFinder.spans(facts.source.duration)
            val each = max(1, (spans[0].second * RATE).toInt())
            val expected = each * spans.size
            val keep = (0 until MOMENTS).map { ((it + 0.5) * expected / MOMENTS).toInt() }.toSet()
            val taken = LookTaken(keep)
            VideoPipe.look(context, file, facts.hdr, spans, listOf(LookEffect(taken)), progress)
            if (taken.frames.isEmpty()) return null
            val moments = taken.images.map { (index, image) ->
                val part = min(index / each, spans.size - 1)
                WatermarkMoment(index, min(facts.source.duration, spans[part].first + (index - part * each) / RATE), image)
            }
            return WatermarkLook(file, facts, taken.width, taken.height, WatermarkFinder(taken.frames, taken.small.first, taken.small.second, RATE.toFloat()), moments)
        }
    }
}

/** Zones apprises, prêtes à être nettoyées dans chaque image. Le même objet sert à l'aperçu et à la copie. */
class WatermarkCleaner private constructor(val mode: WatermarkMode, private val strength: Float, internal val zones: List<Zone>, val unsure: Int, private val shots: Map<Int, List<Pair<Patch, Patch>>>) {
    internal class Zone(
        val area: RepairArea, val repair: WatermarkRepair,
        /** Rien de fixe n'a été trouvé : toute la zone est traitée, dans toutes les images. */
        val whole: Boolean,
        private val soft: FloatArray,
    ) {
        /** Pixels à reposer sur l'image. */
        fun touched(mode: WatermarkMode) = if (mode == WatermarkMode.ERASE) repair.mask else BooleanArray(soft.size) { soft[it] > 0.004f }

        /** Faux si le logo n'est pas dans cette image : on n'y touche pas. */
        fun work(mode: WatermarkMode, strength: Float, image: Patch, beside: Patch?): Boolean {
            if (mode == WatermarkMode.ERASE) return repair.apply(image, beside)
            if (!whole && !repair.apply(Patch(image.width, image.height, image.data.copyOf()), null)) return false
            val w = image.width
            val h = image.height
            val data = image.data
            val veil: FloatArray
            if (mode == WatermarkMode.BLUR) {
                val radius = (3 + strength * 15).roundToInt() * area.scale
                veil = WatermarkRepair.blur(WatermarkRepair.blur(data, w, h, 3, radius), w, h, 3, radius)
            } else {
                val side = (5 + strength * 25).roundToInt() * area.scale
                veil = data.copyOf()
                for (y0 in 0 until h step side) for (x0 in 0 until w step side) {
                    val x1 = min(w, x0 + side)
                    val y1 = min(h, y0 + side)
                    for (c in 0 until 3) {
                        var sum = 0f
                        for (y in y0 until y1) for (x in x0 until x1) sum += data[(y * w + x) * 3 + c]
                        val mean = sum / ((x1 - x0) * (y1 - y0))
                        for (y in y0 until y1) for (x in x0 until x1) veil[(y * w + x) * 3 + c] = mean
                    }
                }
            }
            for (i in soft.indices) if (soft[i] > 0.004f) for (k in i * 3 until i * 3 + 3) data[k] += (veil[k] - data[k]) * soft[i]
            return true
        }
    }

    internal fun work(zone: Zone, image: Patch, beside: Patch?) = zone.work(mode, strength, image, beside)

    /** L'image de l'aperçu, avec exactement le traitement de la copie. */
    fun preview(look: WatermarkLook, moment: WatermarkMoment): Bitmap {
        val out = moment.image.copy(Bitmap.Config.ARGB_8888, true)
        val shot = shots[moment.index] ?: return out
        val canvas = Canvas(out)
        val paint = Paint(Paint.FILTER_BITMAP_FLAG)
        val sx = out.width / look.width.toFloat()
        val sy = out.height / look.height.toFloat()
        zones.forEachIndexed { k, zone ->
            val image = Patch(shot[k].first.width, shot[k].first.height, shot[k].first.data.copyOf())
            if (!work(zone, image, shot[k].second)) return@forEachIndexed
            val colors = IntArray(image.width * image.height) { i ->
                (255 shl 24) or (image.data[i * 3].toInt().coerceIn(0, 255) shl 16) or (image.data[i * 3 + 1].toInt().coerceIn(0, 255) shl 8) or
                    image.data[i * 3 + 2].toInt().coerceIn(0, 255)
            }
            val part = Bitmap.createBitmap(colors, image.width, image.height, Bitmap.Config.ARGB_8888)
            val a = zone.area
            canvas.drawBitmap(part, null, RectF(a.left * sx, a.top * sy, (a.left + a.width) * sx, (a.top + a.height) * sy), paint)
        }
        return out
    }

    companion object {
        /** Apprend chaque zone (gauche, haut, droite, bas, en proportions). */
        @OptIn(UnstableApi::class)
        suspend fun learn(context: Context, look: WatermarkLook, list: List<FloatArray>, mode: WatermarkMode, strength: Float, progress: (Float) -> Unit): WatermarkCleaner? {
            val boxes = merge(list, look.width, look.height)
            if (boxes.isEmpty()) return null
            val areas = boxes.mapIndexed { k, box -> RepairArea(box, look.width, look.height, boxes.filterIndexed { i, _ -> i != k }) }
            // Les images du bord d'une apparition sont douteuses : on prend le milieu.
            val times = boxes.mapIndexed { k, box ->
                val on = look.finder.presence(box)
                val seen = on.indices.filter { on[it] }
                val inner = seen.filter { it > 0 && it + 1 < on.size && on[it - 1] && on[it + 1] }.ifEmpty { seen }
                // Une grande zone se contente de moins d'images : la mémoire du téléphone est comptée.
                val most = (60_000_000 / (areas[k].width * areas[k].height * 24)).coerceIn(10, 36)
                if (inner.size <= most) inner.toSet() else (0 until most).map { inner[it * (inner.size - 1) / (most - 1)] }.toSet()
            }
            val moments = look.moments.map { it.index }.toSet()
            val taken = CropTaken(areas, times.map { it + moments })
            VideoPipe.look(context, look.file, look.facts.hdr, look.spans, listOf(CropEffect(taken)), progress)
            var unsure = 0
            val zones = areas.mapIndexed { k, area ->
                val here = taken.shots[k].filterKeys { it in times[k] }.toSortedMap().values
                val learned = if (here.size >= 3) WatermarkRepair(here.map { it.first }, here.map { it.second }, area.inner, area.scale) else null
                val found = learned?.found == true
                if (!found) unsure++
                // Flou et pixels : toute la zone, avec un bord adouci.
                val flat = FloatArray(area.width * area.height)
                if (mode != WatermarkMode.ERASE) {
                    for (y in max(0, area.inner[1]) until min(area.height, area.inner[3])) for (x in max(0, area.inner[0]) until min(area.width, area.inner[2])) flat[y * area.width + x] = 1f
                }
                val soft = if (mode == WatermarkMode.ERASE) flat else WatermarkRepair.blur(flat, area.width, area.height, 1, 3 * area.scale)
                Zone(area, if (found) learned!! else WatermarkRepair(area.inner, area.width, area.height, area.scale), !found, soft)
            }
            val shots = moments.filter { m -> taken.shots.all { it.containsKey(m) } }.associateWith { m -> taken.shots.map { it.getValue(m) } }
            return WatermarkCleaner(mode, strength, zones, unsure, shots)
        }

        /** Réunit les zones qui se touchent : le logo de l'une ne doit pas servir de fond à l'autre. */
        fun merge(list: List<FloatArray>, width: Int, height: Int): List<FloatArray> {
            val boxes = list.toMutableList()
            val pad = 18f * max(1, Math.round(max(width, height) / 1280f))
            val px = 2 * pad / width
            val py = 2 * pad / height
            while (true) {
                var pair: Pair<Int, Int>? = null
                for (i in boxes.indices) for (j in i + 1 until boxes.size) {
                    val a = boxes[i]
                    val b = boxes[j]
                    if (pair == null && min(a[2], b[2]) + px > max(a[0], b[0]) && min(a[3], b[3]) + py > max(a[1], b[1])) pair = i to j
                }
                val (i, j) = pair ?: return boxes
                val a = boxes[i]
                val b = boxes[j]
                boxes[i] = floatArrayOf(min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3]))
                boxes.removeAt(j)
            }
        }
    }
}

// MARK: Lecture et écriture des pixels pendant que la vidéo défile

private const val VERTEX = """
attribute vec4 aFramePosition;
varying vec2 vPlace;
void main() {
  gl_Position = aFramePosition;
  vPlace = aFramePosition.xy * 0.5 + 0.5;
}
"""

private const val COPY = """
precision highp float;
uniform sampler2D uImage;
varying vec2 vPlace;
void main() { gl_FragColor = vec4(texture2D(uImage, vPlace).rgb, 1.0); }
"""

/** Moyenne de chaque petit bloc : l'image réduite ne scintille pas. */
private const val REDUCE = """
precision highp float;
uniform sampler2D uImage;
uniform vec2 uCell;
varying vec2 vPlace;
void main() {
  vec3 sum = vec3(0.0);
  for (int j = 0; j < 4; j++) {
    for (int i = 0; i < 4; i++) {
      sum += texture2D(uImage, vPlace + (vec2(float(i), float(j)) - 1.5) * 0.25 * uCell).rgb;
    }
  }
  gl_FragColor = vec4(sum / 16.0, 1.0);
}
"""

private const val PASTE = """
precision highp float;
uniform sampler2D uImage;
varying vec2 vPlace;
void main() {
  vec4 color = texture2D(uImage, vPlace);
  if (color.a < 0.5) discard;
  gl_FragColor = vec4(color.rgb, 1.0);
}
"""

/** Un dessin plein cadre. */
@OptIn(UnstableApi::class)
private class Painter(fragment: String) {
    private val program = GlProgram(VERTEX, fragment).apply {
        setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
    }

    fun draw(texture: Int, cell: FloatArray? = null) {
        program.use()
        program.setSamplerTexIdUniform("uImage", texture, 0)
        if (cell != null) program.setFloatsUniform("uCell", cell)
        program.bindAttributesAndUniforms()
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        GlUtil.checkGlError()
    }

    fun delete() = program.delete()
}

/** Relit une partie de l'image dessinée. Les lignes d'OpenGL vont de bas en haut. */
private class Reader {
    private var buffer: ByteBuffer = ByteBuffer.allocateDirect(4)
    var bytes = ByteArray(0)
        private set

    fun read(left: Int, bottom: Int, width: Int, height: Int): ByteArray {
        val size = width * height * 4
        if (buffer.capacity() < size) buffer = ByteBuffer.allocateDirect(size).order(ByteOrder.nativeOrder())
        if (bytes.size < size) bytes = ByteArray(size)
        buffer.clear()
        GLES20.glReadPixels(left, bottom, width, height, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, buffer)
        buffer.position(0)
        buffer.get(bytes, 0, size)
        return bytes
    }

    /** Extrait en rouge, vert, bleu, de haut en bas. `top` compte depuis le haut de l'image. */
    fun patch(left: Int, top: Int, width: Int, height: Int, tall: Int, out: FloatArray = FloatArray(width * height * 3)): Patch {
        val raw = read(left, tall - top - height, width, height)
        for (y in 0 until height) {
            var from = (height - 1 - y) * width * 4
            var to = y * width * 3
            repeat(width) {
                out[to++] = (raw[from].toInt() and 255).toFloat()
                out[to++] = (raw[from + 1].toInt() and 255).toFloat()
                out[to++] = (raw[from + 2].toInt() and 255).toFloat()
                from += 4
            }
        }
        return Patch(width, height, out)
    }
}

/** Compte les images à garder : cinq par seconde, toujours les mêmes d'un passage à l'autre. */
private class Ticker {
    private var due: Double? = null
    private var index = -1

    /** Numéro de l'image à garder, ou -1. */
    fun at(microseconds: Long): Int {
        val time = microseconds / 1e6
        val next = due ?: time
        if (time < next - 0.01) return -1
        due = max(next + 1 / WatermarkLook.RATE, time + 0.5 / WatermarkLook.RATE)
        return ++index
    }
}

private class LookTaken(val keep: Set<Int>) {
    val ticker = Ticker()
    val frames = ArrayList<ByteArray>()
    val images = LinkedHashMap<Int, Bitmap>()
    var width = 0
    var height = 0
    var small = 0 to 0
}

private class CropTaken(val areas: List<RepairArea>, val times: List<Set<Int>>) {
    val ticker = Ticker()
    val shots = areas.map { HashMap<Int, Pair<Patch, Patch>>() }
}

@OptIn(UnstableApi::class)
private class LookEffect(private val taken: LookTaken) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = LookProgram(taken, useHdr)
}

@OptIn(UnstableApi::class)
private class CropEffect(private val taken: CropTaken) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = CropProgram(taken, useHdr)
}

/** Enlève le filigrane de chaque image pendant la copie. */
@OptIn(UnstableApi::class)
class WatermarkEffect(private val cleaner: WatermarkCleaner) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = CleanProgram(cleaner, useHdr)
}

@OptIn(UnstableApi::class)
private class LookProgram(private val taken: LookTaken, useHdr: Boolean) : BaseGlShaderProgram(useHdr, 1) {
    private val copy = Painter(COPY)
    private val reduce = Painter(REDUCE)
    private val reader = Reader()
    private var width = 1
    private var height = 1

    override fun configure(inputWidth: Int, inputHeight: Int): Size {
        width = inputWidth
        height = inputHeight
        taken.width = inputWidth
        taken.height = inputHeight
        val w = if (inputWidth <= inputHeight) 240 else 384
        taken.small = w to max(2, (w * inputHeight / inputWidth.toFloat() / 2).roundToInt() * 2)
        return Size(inputWidth, inputHeight)
    }

    override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
        val index = taken.ticker.at(presentationTimeUs)
        // L'image réduite se dessine dans un coin de la sortie, qui ne sert à rien d'autre ici. Une vidéo plus petite que ça reste à sa taille.
        if (index >= 0) {
            val (w, h) = taken.small
            if (w <= width && h <= height) {
                GLES20.glViewport(0, 0, w, h)
                reduce.draw(inputTexId, floatArrayOf(1f / w, 1f / h))
                taken.frames.add(gray(reader.read(0, 0, w, h), w, h))
            } else {
                GLES20.glViewport(0, 0, width, height)
                copy.draw(inputTexId)
                taken.frames.add(stretch(gray(reader.read(0, 0, width, height), width, height), w, h))
            }
            if (index in taken.keep) {
                val scale = min(1f, 960f / max(width, height))
                val pw = max(2, (width * scale).toInt())
                val ph = max(2, (height * scale).toInt())
                GLES20.glViewport(0, 0, pw, ph)
                reduce.draw(inputTexId, floatArrayOf(1f / pw, 1f / ph))
                val raw = reader.read(0, 0, pw, ph)
                val flipped = ByteBuffer.allocate(pw * ph * 4)
                for (y in ph - 1 downTo 0) flipped.put(raw, y * pw * 4, pw * 4)
                flipped.rewind()
                taken.images[index] = Bitmap.createBitmap(pw, ph, Bitmap.Config.ARGB_8888).apply { copyPixelsFromBuffer(flipped) }
            }
            GLES20.glViewport(0, 0, width, height)
        }
        copy.draw(inputTexId)
    }

    private fun gray(raw: ByteArray, w: Int, h: Int) = ByteArray(w * h) { i ->
        val at = ((h - 1 - i / w) * w + i % w) * 4
        ((raw[at].toInt() and 255) * 0.299f + (raw[at + 1].toInt() and 255) * 0.587f + (raw[at + 2].toInt() and 255) * 0.114f + 0.5f).toInt().toByte()
    }

    private fun stretch(image: ByteArray, w: Int, h: Int) = ByteArray(w * h) { i -> image[(i / w) * height / h * width + (i % w) * width / w] }

    override fun release() {
        super.release()
        copy.delete()
        reduce.delete()
    }
}

@OptIn(UnstableApi::class)
private class CropProgram(private val taken: CropTaken, useHdr: Boolean) : BaseGlShaderProgram(useHdr, 1) {
    private val copy = Painter(COPY)
    private val reader = Reader()
    private var height = 1

    override fun configure(inputWidth: Int, inputHeight: Int): Size {
        height = inputHeight
        return Size(inputWidth, inputHeight)
    }

    override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
        copy.draw(inputTexId)
        val index = taken.ticker.at(presentationTimeUs)
        if (index < 0) return
        taken.areas.forEachIndexed { k, area ->
            if (index in taken.times[k]) taken.shots[k][index] =
                reader.patch(area.left, area.top, area.width, area.height, height) to reader.patch(area.left, area.besideTop, area.width, area.height, height)
        }
        GlUtil.checkGlError()
    }

    override fun release() {
        super.release()
        copy.delete()
    }
}

@OptIn(UnstableApi::class)
private class CleanProgram(private val cleaner: WatermarkCleaner, useHdr: Boolean) : BaseGlShaderProgram(useHdr, 1) {
    /** Mémoire d'une zone, réutilisée d'une image à l'autre. */
    private class Slot(val zone: WatermarkCleaner.Zone, mode: WatermarkMode) {
        val area = zone.area
        val here = FloatArray(area.width * area.height * 3)
        val beside = FloatArray(here.size)
        val touched = zone.touched(mode)
        val bytes: ByteBuffer = ByteBuffer.allocateDirect(area.width * area.height * 4)
        val texture = GlUtil.createTexture(area.width, area.height, false)
        var changed = false

        fun pack() {
            val w = area.width
            val h = area.height
            for (y in 0 until h) for (x in 0 until w) {
                val i = (h - 1 - y) * w + x
                val at = (y * w + x) * 4
                if (!touched[i]) { bytes.put(at + 3, 0); continue }
                bytes.put(at, here[i * 3].toInt().toByte())
                bytes.put(at + 1, here[i * 3 + 1].toInt().toByte())
                bytes.put(at + 2, here[i * 3 + 2].toInt().toByte())
                bytes.put(at + 3, -1)
            }
        }
    }

    private val copy = Painter(COPY)
    private val paste = Painter(PASTE)
    private val reader = Reader()
    private val slots = cleaner.zones.map { Slot(it, cleaner.mode) }
    private val team: ExecutorService? = if (slots.size > 1) Executors.newFixedThreadPool(min(slots.size, 4)) else null
    private var width = 1
    private var height = 1

    override fun configure(inputWidth: Int, inputHeight: Int): Size {
        width = inputWidth
        height = inputHeight
        return Size(inputWidth, inputHeight)
    }

    override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
        copy.draw(inputTexId)
        val jobs = slots.map { slot ->
            val a = slot.area
            val here = reader.patch(a.left, a.top, a.width, a.height, height, slot.here)
            val beside = if (cleaner.mode == WatermarkMode.ERASE) reader.patch(a.left, a.besideTop, a.width, a.height, height, slot.beside) else null
            Callable {
                slot.changed = cleaner.work(slot.zone, here, beside)
                if (slot.changed) slot.pack()
            }
        }
        // Chaque zone a sa propre mémoire : elles peuvent être traitées en même temps.
        if (team != null) team.invokeAll(jobs).forEach { it.get() } else jobs.forEach { it.call() }
        for (slot in slots) {
            if (!slot.changed) continue
            val a = slot.area
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, slot.texture)
            slot.bytes.position(0)
            GLES20.glTexSubImage2D(GLES20.GL_TEXTURE_2D, 0, 0, 0, a.width, a.height, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, slot.bytes)
            GLES20.glViewport(a.left, height - a.top - a.height, a.width, a.height)
            paste.draw(slot.texture)
        }
        GLES20.glViewport(0, 0, width, height)
        GlUtil.checkGlError()
    }

    override fun release() {
        super.release()
        team?.shutdownNow()
        slots.forEach { GlUtil.deleteTexture(it.texture) }
        copy.delete()
        paste.delete()
    }
}
