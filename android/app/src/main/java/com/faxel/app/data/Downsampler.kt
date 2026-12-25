package com.faxel.app.data

/**
 * Rééchantillonne un son mono vers 16 kHz, au fil de la lecture (sans dépendance à Android, pour être testé seul).
 *
 * Chaque valeur produite est la moyenne du son qu'elle remplace. Prendre simplement une valeur sur trois replierait les
 * aigus sur les fréquences écoutées, et abîmerait les empreintes.
 */
class Downsampler(private val out: FloatArray, rate: Int) {
    /** Nombre de valeurs produites. */
    var count = 0
        private set
    val full get() = count >= out.size

    private var stride = rate / 16_000.0
    private var left = stride
    private var sum = 0.0

    /** Le format annoncé par le décodeur a changé en cours de route. */
    fun setRate(rate: Int) {
        val next = rate / 16_000.0
        if (next == stride) return
        stride = next
        left = next
        sum = 0.0
    }

    fun add(value: Float) {
        var rest = 1.0
        // Cette valeur termine peut-être une ou plusieurs tranches : une part pour chacune.
        while (rest >= left && !full) {
            sum += value * left
            out[count++] = (sum / stride).toFloat()
            rest -= left
            left = stride
            sum = 0.0
        }
        sum += value * rest
        left -= rest
    }
}
