package com.faxel.app.data

import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.pow
import kotlin.math.sin

/** Petits « morceaux » fabriqués pour vérifier la reconnaissance (les mêmes sur iPhone : SelfTestSound.swift). */
object SelfTestSound {
    /** Suite d'accords tirés au sort, toujours les mêmes pour un même numéro. */
    fun song(seed: Int, seconds: Int, rate: Int): FloatArray {
        var state = seed * 7919 + 17
        fun next(limit: Int): Int {
            state = state * 1_664_525 + 1_013_904_223
            return (state ushr 8) % limit
        }
        val out = FloatArray(seconds * rate)
        val step = rate / 4
        for (beat in 0 until seconds * 4) repeat(3) {
            val note = 220 * 2.0.pow(next(36) / 12.0)
            for (harmonic in 1..3) {
                val turn = 2 * PI * note * harmonic / rate
                val volume = 0.12 / harmonic
                for (i in 0 until step) {
                    if (beat * step + i < out.size) out[beat * step + i] += (volume * exp(-3.0 * i / step) * sin(turn * i)).toFloat()
                }
            }
        }
        return out
    }

    /** Bruit ajouté à l'extrait, comme dans une pièce. */
    fun noisy(sound: FloatArray, amount: Float): FloatArray {
        var state = 99
        var last = 0f
        return FloatArray(sound.size) {
            state = state * 1_664_525 + 1_013_904_223
            last = last * 0.7f + ((state ushr 8) / (1 shl 23).toFloat() - 1) * 0.3f
            sound[it] * 0.3f + last * amount
        }
    }
}
