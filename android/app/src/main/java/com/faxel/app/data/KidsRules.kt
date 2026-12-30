package com.faxel.app.data

import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/** Règles de l'Espace enfant : durée, code et essais. Même calcul que kids.py et KidsRules.swift. */
object KidsRules {
    fun validCode(code: String): Boolean = code.length in 4..8 && code.all { it in '0'..'9' }

    /** Temps restant (secondes) ; null : pas de limite. */
    fun remaining(limitMinutes: Int, watched: Double): Double? = if (limitMinutes > 0) max(0.0, limitMinutes * 60.0 - watched) else null

    /** Une pause, une veille ou un changement d'heure ne comptent pas. */
    fun counted(gap: Double): Double = if (gap > 0 && gap <= 5) gap else 0.0

    /** Attente avant un nouvel essai (secondes) : rien jusqu'à quatre erreurs, puis de plus en plus. */
    fun wait(fails: Int): Double = if (fails < 5) 0.0 else min(900.0, 60.0 * 2.0.pow(min(fails, 20) - 5))
}
