package com.faxel.app.data

import android.content.Context

/**
 * Clés API (OpenAI, ElevenLabs) : dans un fichier à part, exclu des sauvegardes Android,
 * pour qu'elles ne partent jamais dans le cloud. Les anciennes clés sont déplacées une fois.
 */
object Secrets {
    private val prefs get() = Prefs.appContext.getSharedPreferences("secrets", Context.MODE_PRIVATE)

    fun get(key: String): String? {
        val store = prefs
        store.getString(key, null)?.let { return it.takeIf { v -> v.isNotBlank() } }
        // Ancienne place (réglages ordinaires) : on déplace la clé, puis on l'efface de là.
        val old = Prefs.prefs.getString(key, null)?.takeIf { it.isNotBlank() } ?: return null
        store.edit().putString(key, old).apply()
        Prefs.prefs.edit().remove(key).apply()
        return old
    }

    fun set(key: String, value: String?) {
        val clean = value?.trim()?.takeIf { it.isNotEmpty() }
        prefs.edit().putString(key, clean).apply()
        Prefs.prefs.edit().remove(key).apply()
    }
}
