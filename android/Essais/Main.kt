import com.faxel.app.data.Recall
import java.io.File
import kotlin.system.exitProcess

// Essais du code Android, lancés avant chaque publication : android/Essais/lancer.sh
var failures = 0

fun check(ok: Boolean, name: String) {
    println((if (ok) "ok     " else "ÉCHEC  ") + name)
    if (!ok) failures++
}

fun main(args: Array<String>) {
    recallTests(File(args[0], "recall.txt").readText())
    println(if (failures == 0) "Tous les essais passent." else "$failures échec(s).")
    exitProcess(if (failures == 0) 0 else 1)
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
