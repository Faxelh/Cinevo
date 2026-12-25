package com.faxel.app.data

import android.content.Context
import android.content.Intent

/**
 * « Demander à Google » : quand un morceau n'est pas dans Cinevo, la recherche musicale de Google (déjà présente sur
 * la plupart des téléphones, gratuite et sans limite) l'écoute. Si elle manque, l'app Shazam si elle est installée.
 * Android ne renvoie pas le titre trouvé : on le tape ensuite dans Cinevo.
 */
object PhoneRecognition {
    /** Renvoie faux si aucune de ces apps n'est présente. */
    fun ask(context: Context): Boolean = listOf(
        "com.google.android.googlequicksearchbox.MUSIC_SEARCH",
        "com.shazam.android.intent.actions.START_TAGGING",
    ).any { action -> runCatching { context.startActivity(Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }.isSuccess }
}
