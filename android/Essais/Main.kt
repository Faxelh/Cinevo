import com.faxel.app.data.FlashFinder
import com.faxel.app.data.KidsRules
import com.faxel.app.data.Recall
import com.faxel.app.data.VoiceOrders
import com.faxel.app.data.SweepRange
import com.faxel.app.data.SpokenWord
import com.faxel.app.data.SubtitleBuilder
import com.faxel.app.data.SpeechCutter
import com.faxel.app.data.To16k
import java.io.File
import kotlin.system.exitProcess

// Essais du code Android, lancés avant chaque publication : android/Essais/lancer.sh
var failures = 0

fun check(ok: Boolean, name: String) {
    println((if (ok) "ok     " else "ÉCHEC  ") + name)
    if (!ok) failures++
}

fun main(args: Array<String>) {
    kidsTests()
    ledgerTests()
    recallTests(File(args[0], "recall.txt").readText())
    ordersTests(File(args[0], "orders.txt").readText())
    sweepTests()
    builderTests(File(args[0], "builder.txt").readText())
    cutterTests()
    flashTests(File(args[0], "flashes.txt").readText())
    println(if (failures == 0) "Tous les essais passent." else "$failures échec(s).")
    exitProcess(if (failures == 0) 0 else 1)
}

fun ordersTests(text: String) {
    val rows = text.lines().filter { it.isNotEmpty() && !it.startsWith("#") }.map { it.split("|") }
    val wrong = rows.filter { (language, phrase, expected) -> VoiceOrders.parse(phrase, language)?.let { "${it.first} ${it.second}" }.orEmpty() != expected }
    check(rows.size == 26 && wrong.isEmpty(), "mains libres : ${rows.size} phrases communes, ${wrong.size} différente(s)")
}

fun sweepTests() {
    val add = SweepRange(setOf("a", "e"), true)
    check(add.result(listOf("b", "c", "d")) == setOf("a", "b", "c", "d", "e"), "glisser : tout est choisi sur le passage")
    check(add.result(listOf("b")) == setOf("a", "b", "e"), "glisser : ce que le doigt quitte redevient comme avant")
    val drop = SweepRange(setOf("a", "b", "c"), false)
    check(drop.result(listOf("b", "c", "d")) == setOf("a") && drop.result(listOf("b", "a")) == setOf("c"), "glisser : retire si le premier etait choisi")
    val p = listOf(0f, 100f, 145f, 400f, 655f, 900f).map { SweepRange.pull(it, 100f, 700f, 90f) }
    check(p == listOf(-1f, -1f, -0.5f, 0f, 0.5f, 1f), "glisser : defile seul pres des bords")
}

fun flashTests(text: String) {
    var finder = FlashFinder(8)
    var count = 0
    var wrong = 0
    for (row in text.lines()) {
        val words = row.split(" ").filter { it.isNotEmpty() }
        when {
            words.isEmpty() -> Unit
            words[0] == "case" -> finder = FlashFinder(8)
            words[0] == "expect" -> {
                count++
                if (finder.spans.map { "${Math.round(it.start * 1000)}-${Math.round(it.end * 1000)}" } != words.drop(1)) wrong++
            }
            words[0].toIntOrNull() != null -> finder.feed(words[0].toInt() / 1000.0, IntArray(words.size - 1) { words[it + 1].toInt() })
        }
    }
    check(count == 12 && wrong == 0, "flashs : $count cas communs, $wrong différent(s)")
}

fun kidsTests() {
    check(listOf("123", "1234", "12345678", "123456789", "12a4", "", "١٢٣٤").map(KidsRules::validCode) == listOf(false, true, true, false, false, false, false), "enfant : codes de 4 à 8 chiffres")
    check(KidsRules.remaining(30, 600.0) == 1200.0 && KidsRules.remaining(30, 5000.0) == 0.0 && KidsRules.remaining(0, 9999.0) == null, "enfant : temps restant")
    check(listOf(1.0, 5.0, 5.1, 0.0, -3.0, 90000.0).map(KidsRules::counted) == listOf(1.0, 5.0, 0.0, 0.0, 0.0, 0.0), "enfant : une veille ne compte pas")
    check(listOf(0, 4, 5, 6, 9, 500).map(KidsRules::wait) == listOf(0.0, 0.0, 60.0, 120.0, 900.0, 900.0), "enfant : attente après des erreurs")
}

/** Les mêmes cas que Python et Swift. */
fun recallTests(text: String) {
    var stop = 0.0
    val lines = ArrayList<Recall.Line>()
    val chapters = ArrayList<Double>()
    var count = 0
    var wrong = 0
    for (row in text.lines()) {
        val words = row.split(" ").filter { it.isNotEmpty() }
        when (words.firstOrNull()) {
            "stop" -> { stop = words[1].toDouble(); lines.clear(); chapters.clear() }
            "cue" -> lines += Recall.Line(words[1].toDouble(), words[2].toDouble(), words[3].toInt())
            "chapter" -> chapters += words[1].toDouble()
            "expect" -> {
                val clips = Recall.plan(stop, lines, chapters)
                count++
                if (clips.map { Math.round(it.start * 1000) } != words.drop(1).map { it.toLong() } || clips.any { it.end > stop }) wrong++
            }
        }
    }
    check(count == 40 && wrong == 0, "rappel : $count cas communs, $wrong différent(s)")
    check(Recall.spoken("[rires] Déjà là ?") == 6 && Recall.spoken("♪ La vie ♪") == 0, "rappel : seulement ce qui est dit")
    check(!Recall.due(0.0, 1e9) && !Recall.due(1e9 - 200_000, 1e9) && Recall.due(1e9 - 259_200, 1e9), "rappel : après trois jours")
}

fun builderTests(text: String) {
    var wrong = 0
    val cases = text.split("# ").filter { it.isNotBlank() }
    for (case in cases) {
        val rows = case.trim().lines()
        val words = rows.filter { it.startsWith("w|") }.map { it.split("|").let { p -> SpokenWord(p[1].toDouble(), p[2].toDouble(), p[3]) } }
        val got = SubtitleBuilder.build(words, rows[0].substringBefore("|")).map { "=|" + String.format(java.util.Locale.US, "%.2f|%.2f|", it.start, it.end) + it.text }
        if (got != rows.filter { it.startsWith("=|") }) { wrong++; println("       " + rows[0]); got.forEach { println("       $it") } }
    }
    check(cases.size == 11 && wrong == 0, "repliques : ${cases.size} cas communs, $wrong different(s)")
    check(SubtitleBuilder.words("Quoi ? Rien.", 1.0, 2.2, "fr").map { it.text } == listOf("Quoi?", "Rien."), "repliques : ponctuation seule rattachee")
}

fun cutterTests() {
    val found = ArrayList<Pair<Long, Int>>()
    val cutter = SpeechCutter { start, samples -> found.add(start to samples.size / 16) }
    val noise = java.util.Random(1)
    fun play(ms: Int, level: Double) = repeat(ms * 16) { cutter.add((Math.sin(it * 0.2) * level + noise.nextGaussian() * 20).toInt().toShort()) }
    play(3_000, 0.0); play(1_000, 6_000.0); play(300, 0.0); play(500, 6_000.0); play(2_000, 0.0)
    play(350, 6_000.0); play(1_000, 0.0)
    check(found.size == 2 && found[0] == (2_800L to 2_200) && found[1] == (6_600L to 750), "decoupe : passages a leur place, reponse courte gardee $found")
    cutter.skip(5_000); play(1_000, 6_000.0)
    check(cutter.position == 14_150L, "decoupe : un trou dans la piste ne decale rien")
    found.clear()
    play(9_000, 6_000.0); play(150, 0.0); play(9_000, 6_000.0); play(1_000, 0.0); cutter.finish()
    check(found.size == 2 && found[1].first == found[0].first + found[0].second && found[1].first in 23_100..23_350, "decoupe : voix sans pause coupee a l'instant calme $found")

    fun out(rate: Int, seconds: Int): List<Short> { val l = ArrayList<Short>(); To16k { l.add(it) }.apply { setRate(rate); repeat(rate * seconds) { add(1_000.0) } }; return l }
    check(listOf(8_000, 16_000, 44_100, 48_000).all { out(it, 2).size in 31_999..32_001 && out(it, 1).all { v -> v in 999..1_000 } }, "decoupe : 16 kHz exact depuis 8, 16, 44,1 et 48 kHz")
}
