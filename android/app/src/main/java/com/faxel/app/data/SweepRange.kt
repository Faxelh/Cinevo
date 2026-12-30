package com.faxel.app.data

/**
 * Sélection en glissant : le premier élément touché décide (choisir ou retirer), tout ce qui est entre lui et le doigt
 * le suit, et ce que le doigt quitte redevient comme avant. Même calcul que SweepRange.swift.
 */
class SweepRange(private val before: Set<String>, val selecting: Boolean) {
    fun result(covered: Collection<String>): Set<String> = if (selecting) before + covered else before - covered.toSet()

    companion object {
        /** Vitesse du défilement automatique près des bords (-1 à 1) ; 0 au milieu. */
        fun pull(y: Float, top: Float, bottom: Float, zone: Float): Float = when {
            bottom - top < zone * 3 -> 0f
            y < top + zone -> -minOf(1f, (top + zone - y) / zone)
            y > bottom - zone -> minOf(1f, (y - bottom + zone) / zone)
            else -> 0f
        }
    }
}
