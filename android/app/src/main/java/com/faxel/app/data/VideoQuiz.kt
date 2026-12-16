package com.faxel.app.data

/**
 * Quiz construit à partir des sous-titres de la vidéo (même logique que sur iPhone) :
 * compléter une réplique, trouver la réplique suivante, ou situer une réplique dans la vidéo.
 */
object VideoQuiz {
    enum class Kind { Blank, Next, Moment }

    class Question(val kind: Kind, val context: String, val options: List<String>, val answer: Int, val timeMs: Long)

    private val common = setOf(
        "avec", "dans", "pour", "mais", "plus", "tout", "tous", "toute", "cette", "comme", "être", "avoir", "fait",
        "faire", "bien", "très", "elle", "elles", "nous", "vous", "leur", "leurs", "sont", "était", "suis", "quoi",
        "alors", "aussi", "encore", "rien", "juste", "parce", "quand", "même", "veux", "peux", "dois", "allez",
        "that", "this", "with", "have", "what", "your", "from", "they", "there", "were", "been", "just", "about",
        "would", "could", "should", "know", "like", "want", "going", "gonna", "right", "think", "yeah", "come",
        "porque", "para", "pero", "esta", "este", "como", "nicht", "eine", "dass", "sich", "auch", "noch",
    )

    fun clean(text: String): String = text.replace("\n", " ")
        .replace(Regex("""\[[^\]]*]|\([^)]*\)|<[^>]*>|\{[^}]*}|♪"""), " ")
        .replace(Regex("""^\s*-\s*"""), "")
        .replace(Regex("""\s+-\s+"""), " ")
        .replace(Regex("""\s{2,}"""), " ")
        .trim()

    private fun words(text: String): List<String> = text.split(Regex("""[^\p{L}]+""")).filter { it.length >= 4 }

    private fun short(text: String) = if (text.length > 90) text.take(88) + "…" else text

    /** Libellés des réponses « à quel moment » : début, milieu, fin. */
    fun make(cues: List<SubtitleFormat.Cue>, moments: List<String>, count: Int = 10): List<Question> {
        val lines = cues.map { clean(it.text) to it.start }.filter { it.first.split(" ").size >= 4 }
        if (lines.size < 12) return emptyList()
        val total = maxOf(lines.last().second, 1L)
        val pool = HashMap<String, Int>()
        lines.forEach { (t, _) -> words(t).forEach { w -> pool[w.lowercase()] = (pool[w.lowercase()] ?: 0) + 1 } }
        val poolWords = pool.keys.toList()
        val used = HashSet<Int>()
        val order = lines.indices.shuffled()
        var cursor = 0
        fun nextIndex(ok: (Int) -> Boolean): Int? {
            while (cursor < order.size) {
                val i = order[cursor++]
                if (i !in used && ok(i)) { used += i; return i }
            }
            return null
        }
        val out = mutableListOf<Question>()
        for (n in 0 until count) {
            val kind = if (n % 5 == 4) Kind.Moment else if (n % 3 == 2) Kind.Next else Kind.Blank
            when (kind) {
                Kind.Blank -> {
                    val i = nextIndex { idx -> words(lines[idx].first).any { it.lowercase() !in common } } ?: continue
                    val (text, start) = lines[i]
                    val word = words(text).filter { it.lowercase() !in common }
                        .minWithOrNull(compareBy<String>({ pool[it.lowercase()] ?: 0 }, { -it.length })) ?: continue
                    val lower = word.lowercase()
                    var wrong = poolWords.filter { it != lower && kotlin.math.abs(it.length - word.length) <= 3 && it !in common }.shuffled()
                    if (wrong.size < 3) wrong = poolWords.filter { it != lower }.shuffled()
                    if (wrong.size < 3) continue
                    val capital = word.first().isUpperCase()
                    val options = (wrong.take(3).map { if (capital) it.replaceFirstChar { c -> c.uppercase() } else it } + word).shuffled()
                    val at = text.indexOf(word)
                    if (at < 0) continue
                    val blanked = text.substring(0, at) + "_____" + text.substring(at + word.length)
                    out += Question(Kind.Blank, short(blanked), options, options.indexOf(word), start)
                }
                Kind.Next -> {
                    val i = nextIndex { it + 1 < lines.size } ?: continue
                    val right = short(lines[i + 1].first)
                    val wrong = lines.indices.filter { kotlin.math.abs(it - i) > 2 }.shuffled().take(3).map { short(lines[it].first) }
                    if (wrong.size < 3) continue
                    val options = (wrong + right).shuffled()
                    out += Question(Kind.Next, short(lines[i].first), options, options.indexOf(right), lines[i].second)
                }
                Kind.Moment -> {
                    val i = nextIndex { true } ?: continue
                    val part = minOf(2, (lines[i].second * 3 / total).toInt())
                    out += Question(Kind.Moment, short(lines[i].first), moments, part, lines[i].second)
                }
            }
        }
        return out
    }
}
