package com.faxel.app.data

import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.LongBuffer
import java.nio.channels.FileChannel

/**
 * Mémoire de la reconnaissance, sur le disque (sans dépendance à Android, pour être testée seule).
 *
 * - `manifest.tsv` : une ligne par morceau, ajoutée dès qu'il est écouté. Fermer l'app ne fait donc rien perdre.
 * - `songs/<n>.bin` : empreintes des derniers morceaux, utilisables tout de suite.
 * - `index-<g>.bin` : toutes les autres, réunies et triées. Le fichier est lu sur le disque, pas chargé en mémoire.
 *
 * Toutes les fonctions peuvent être appelées depuis n'importe quel fil, sauf le fil principal.
 */
class SoundStore(private val folder: File) {
    data class Item(val number: Int, val path: String, val title: String, val size: Long, val thumbnail: String?)

    /** `position` : début de l'extrait dans le morceau, en secondes. */
    class Found(val item: Item, val score: Int, val position: Double)

    private var loaded = false
    private val items = HashMap<Int, Item>()
    /** Morceaux dont les empreintes sont encore dans `songs/`. */
    private val fresh = HashSet<Int>()
    private var recent = LongArray(0)
    private var big: LongBuffer? = null
    private var generation = 0
    private var next = 1

    private val manifest get() = File(folder, "manifest.tsv")
    private fun songFile(number: Int) = File(folder, "songs/$number.bin")
    private fun indexFile(generation: Int) = File(folder, "index-$generation.bin")

    // Une ligne : signe, puis champs séparés par des tabulations. `=` en-tête, `+` récent, `*` réuni, `-` oublié.
    private fun clean(text: String) = text.replace('\t', ' ').replace('\n', ' ').replace('\r', ' ')
    private fun line(item: Item, merged: Boolean) =
        "${if (merged) "*" else "+"}\t${item.number}\t${item.size}\t${clean(item.path)}\t${clean(item.title)}\t${clean(item.thumbnail ?: "")}\t.\n"

    // Lecture

    private fun load() {
        if (loaded) return
        loaded = true
        File(folder, "songs").mkdirs()
        val text = runCatching { manifest.readText() }.getOrNull() ?: return
        // App fermée au milieu d'une écriture : on termine la ligne, sinon la suivante serait perdue avec elle.
        if (text.isNotEmpty() && !text.endsWith("\n")) runCatching { manifest.appendText("\n") }
        for (raw in text.split('\n')) {
            val f = raw.split('\t')
            val number = f.getOrNull(1)?.toIntOrNull() ?: continue
            when (f[0]) {
                "=" -> { next = maxOf(next, number); generation = f.getOrNull(2)?.toIntOrNull() ?: 0; continue }
                "+", "*" -> {
                    // Une ligne abîmée (sans son point final) est ignorée, les autres restent.
                    if (f.size < 7 || f[6] != ".") continue
                    items[number] = Item(number, f[3], f[4], f[2].toLongOrNull() ?: -1, f[5].ifBlank { null })
                    if (f[0] == "+") fresh.add(number)
                }
                "-" -> { items.remove(number); fresh.remove(number) }
                else -> continue
            }
            next = maxOf(next, number + 1)
        }
        if (generation > 0) big = map(indexFile(generation))
        val lists = ArrayList<LongArray>()
        for (number in fresh.toList()) {
            val prints = read(songFile(number))
            if (prints == null) { items.remove(number); fresh.remove(number) } else lists.add(prints)
        }
        val all = LongArray(lists.sumOf { it.size })
        var at = 0
        for (list in lists) { list.copyInto(all, at); at += list.size }
        all.sort()
        recent = all
    }

    @Synchronized
    fun known(): List<Item> { load(); return items.values.toList() }

    // Écriture

    /** Numéro du prochain morceau. Un numéro ne sert qu'une fois ; au bout de 65 000, on repart de zéro. */
    @Synchronized
    fun reserve(): Int {
        load()
        if (next > 65_000) {
            folder.deleteRecursively()
            File(folder, "songs").mkdirs()
            items.clear(); fresh.clear(); recent = LongArray(0); big = null; generation = 0; next = 1
        }
        return next++
    }

    /** Ajoute un morceau : il est reconnaissable dès maintenant, et gardé même si l'app se ferme. */
    @Synchronized
    fun add(item: Item, prints: LongArray) {
        load()
        items.values.filter { it.path == item.path }.forEach { forget(it.number) }
        val saved = runCatching {
            val bytes = ByteBuffer.allocate(prints.size * 8).order(ByteOrder.LITTLE_ENDIAN)
            bytes.asLongBuffer().put(prints)
            songFile(item.number).writeBytes(bytes.array())
            manifest.appendText(line(item, false))
        }
        if (saved.isFailure) return
        items[item.number] = item
        fresh.add(item.number)
        recent = merged(recent, prints)
        if (fresh.size >= 25) compact()
    }

    @Synchronized
    fun forget(number: Int) {
        load()
        if (items.remove(number) == null) return
        runCatching { manifest.appendText("-\t$number\n") }
        if (fresh.remove(number)) songFile(number).delete()
    }

    /**
     * Réunit la grande liste et les derniers morceaux dans un nouveau fichier, par petits blocs (peu de mémoire).
     * Le manifeste n'est remplacé qu'à la fin : une coupure au milieu laisse l'ancienne version intacte.
     */
    @Synchronized
    fun compact() {
        load()
        if (fresh.isEmpty()) return
        val target = indexFile(generation + 1)
        val draft = File(folder, "manifest.new")
        val done = runCatching {
            target.outputStream().use { out ->
                val block = ByteBuffer.allocate(1 shl 18).order(ByteOrder.LITTLE_ENDIAN)
                fun write(value: Long) {
                    if (((value ushr 16) and 0xFFFF).toInt() !in items) return
                    block.putLong(value)
                    if (!block.hasRemaining()) { out.write(block.array()); block.clear() }
                }
                val old = big
                val size = old?.limit() ?: 0
                var i = 0
                var j = 0
                while (i < size || j < recent.size) {
                    if (j == recent.size || (i < size && old!!.get(i) <= recent[j])) write(old!!.get(i++)) else write(recent[j++])
                }
                out.write(block.array(), 0, block.position())
            }
            draft.bufferedWriter().use { out ->
                out.write("=\t$next\t${generation + 1}\n")
                items.values.forEach { out.write(line(it, true)) }
            }
            check(draft.renameTo(manifest))
        }
        if (done.isFailure) {
            // Plus de place sur le téléphone : on garde l'ancienne version.
            target.delete(); draft.delete()
            return
        }
        val old = generation
        generation++
        big = map(target)
        fresh.forEach { songFile(it).delete() }
        fresh.clear()
        recent = LongArray(0)
        if (old > 0) indexFile(old).delete()
    }

    private fun read(file: File): LongArray? = runCatching {
        val buffer = ByteBuffer.wrap(file.readBytes()).order(ByteOrder.LITTLE_ENDIAN).asLongBuffer()
        LongArray(buffer.remaining()).also { buffer.get(it) }
    }.getOrNull()

    private fun map(file: File): LongBuffer? = runCatching {
        RandomAccessFile(file, "r").use { it.channel.map(FileChannel.MapMode.READ_ONLY, 0, file.length()).order(ByteOrder.LITTLE_ENDIAN).asLongBuffer() }
    }.getOrNull()

    /** Fusion de deux listes triées. */
    private fun merged(a: LongArray, b: LongArray): LongArray {
        val out = LongArray(a.size + b.size)
        var i = 0
        var j = 0
        for (k in out.indices) out[k] = if (j == b.size || (i < a.size && a[i] <= b[j])) a[i++] else b[j++]
        return out
    }

    // Recherche

    /** Cherche un extrait (mono 16 kHz) parmi les morceaux déjà écoutés. */
    @Synchronized
    fun find(samples: FloatArray): Found? {
        load()
        if (items.isEmpty()) return null
        val lists = ArrayList<Fingerprint.Sorted>(2)
        big?.let { buffer ->
            lists.add(object : Fingerprint.Sorted {
                override val size = buffer.limit()
                override fun get(index: Int) = buffer.get(index)
            })
        }
        val last = recent
        lists.add(object : Fingerprint.Sorted {
            override val size = last.size
            override fun get(index: Int) = last[index]
        })
        val hit = Fingerprint.search(samples, lists) { it in items } ?: return null
        return Found(items[hit.number] ?: return null, hit.score, hit.offset * Fingerprint.frameSeconds)
    }
}
