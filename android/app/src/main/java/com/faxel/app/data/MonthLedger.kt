package com.faxel.app.data

/**
 * Les titres lus, mois par mois. L'historique ne garde que les 400 dernières lectures : sans ce relevé,
 * le bilan de l'année oublierait les premiers mois. Même calcul que MonthLedger.swift et journal.py.
 */
class MonthLedger {
    class Title(val title: String, val video: Boolean, var seconds: Double = 0.0, var plays: Int = 0)

    /** « 2027-01 » → chemin → titre. */
    val months = HashMap<String, HashMap<String, Title>>()

    fun add(month: String, path: String, title: String, video: Boolean, seconds: Double, play: Boolean) {
        val list = months.getOrPut(month) { HashMap() }
        // Mois plein : le titre le moins lu laisse sa place.
        if (path !in list && list.size >= TITLES) list.entries.minWithOrNull(compareBy({ it.value.seconds }, { it.key }))?.key?.let { list.remove(it) }
        val item = list.getOrPut(path) { Title(title, video) }
        item.seconds += seconds
        if (play) item.plays++
        if (months.size > KEPT) months.keys.minOrNull()?.let { months.remove(it) }
    }

    /** Une lecture retirée de l'historique disparaît aussi du bilan. */
    fun forget(month: String, path: String, seconds: Double) {
        val list = months[month] ?: return
        val item = list[path] ?: return
        item.seconds -= seconds
        item.plays--
        if (item.plays <= 0 || item.seconds < 8) list.remove(path)
    }

    companion object {
        const val TITLES = 200
        const val KEPT = 25
    }
}
