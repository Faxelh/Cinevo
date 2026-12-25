package com.faxel.app.data

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.Effect
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.FrameDropEffect
import androidx.media3.effect.Presentation
import kotlinx.coroutines.CancellationException
import java.io.File

/** Ce que la personne a choisi : un niveau, ou une taille à ne pas dépasser (en octets). */
sealed interface CompressionChoice {
    data class Quality(val level: CompressionPlan.Level) : CompressionChoice
    data class Limit(val bytes: Double) : CompressionChoice

    fun plan(source: CompressionPlan.Source, hevc: Boolean): CompressionPlan = when (this) {
        is Quality -> CompressionPlan.level(source, level, hevc)
        is Limit -> CompressionPlan.fit(source, bytes, hevc)
    }
}

object CompressionWork {
    enum class Outcome {
        DONE,
        /** Déjà aussi légère que possible : aucune copie n'est gardée. */
        ALREADY_LIGHT,
        /** La taille demandée est trop petite pour cette durée. */
        TOO_LONG,
    }

    /** Compresse une vidéo dans [target]. Annuler la coroutine arrête tout et efface le fichier. */
    suspend fun run(context: Context, file: File, target: File, choice: CompressionChoice, hevc: Boolean, progress: (Float) -> Unit): Outcome {
        val facts = VideoFacts.of(file) ?: throw IllegalArgumentException(file.name)
        var plan = choice.plan(facts.source, hevc)
        if (!plan.possible) return Outcome.TOO_LONG
        if (!plan.useful) return Outcome.ALREADY_LIGHT
        repeat(3) { attempt ->
            encode(context, file, target, facts, plan, progress)
            val size = target.length().toDouble()
            // L'encodeur vise un débit moyen : s'il dépasse la taille voulue, on recommence un peu plus bas.
            if (choice is CompressionChoice.Limit && size > choice.bytes && attempt < 2) {
                plan = plan.copy(video = plan.again(choice.bytes, size))
                return@repeat
            }
            // Jamais une copie plus lourde que l'original.
            if (size > 0 && size <= facts.source.bytes * 0.97) return Outcome.DONE
            target.delete()
            return Outcome.ALREADY_LIGHT
        }
        return Outcome.ALREADY_LIGHT
    }

    @OptIn(UnstableApi::class)
    private suspend fun encode(context: Context, file: File, target: File, facts: VideoFacts, plan: CompressionPlan, progress: (Float) -> Unit) {
        val source = facts.source
        val effects = buildList<Effect> {
            if (plan.fps < source.fps - 0.5) add(FrameDropEffect.createDefaultFrameDropEffect(plan.fps.toFloat()))
            if (plan.width != source.width || plan.height != source.height) add(Presentation.createForWidthAndHeight(plan.width, plan.height, Presentation.LAYOUT_SCALE_TO_FIT))
        }
        // Le son est recopié s'il est déjà léger, sinon refait à 128 kb/s : l'image paie la différence.
        val sound = if (source.audio > maxOf(plan.audio * 1.15, 150.0)) 128.0 else source.audio
        val video = maxOf(60, (plan.video - (sound - plan.audio)).toInt())
        try {
            VideoPipe.copy(context, file, target, facts, VideoPipe.Plan(video, plan.hevc, plan.audio), effects, progress)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            if (!plan.hevc) throw error
            // Certains téléphones annoncent le HEVC sans y arriver : H.264, au même débit.
            VideoPipe.copy(context, file, target, facts, VideoPipe.Plan(video, false, plan.audio), effects, progress)
        }
    }
}
