package com.faxel.app.data

import android.content.Context
import android.net.Uri
import android.os.Environment
import android.provider.DocumentsContract
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Sources de la bibliothèque : des dossiers du téléphone (ou d'une carte SD) reliés à Cinevo.
 * Leurs vidéos et leurs sons apparaissent dans la bibliothèque sans être copiés.
 * Il faut l'accès à tous les fichiers (Réglages › Stockage).
 */
object LinkedFolders {
    private const val KEY = "linkedFolders"

    var folders by mutableStateOf<List<String>>(emptyList())
        private set
    var entries by mutableStateOf<List<Entry>>(emptyList())
        private set

    fun load() {
        folders = Prefs.prefs.getString(KEY, "").orEmpty().split('\n').filter { it.isNotBlank() }
    }

    private fun save() {
        Prefs.prefs.edit().putString(KEY, folders.joinToString("\n")).apply()
    }

    /** Chemin réel d'un dossier choisi avec le sélecteur d'Android (téléphone ou carte SD). */
    fun pathFromTree(uri: Uri): String? {
        val id = runCatching { DocumentsContract.getTreeDocumentId(uri) }.getOrNull() ?: return null
        val volume = id.substringBefore(':')
        val relative = id.substringAfter(':', "")
        val root = if (volume.equals("primary", ignoreCase = true)) {
            Environment.getExternalStorageDirectory().absolutePath
        } else {
            "/storage/$volume"
        }
        val path = if (relative.isBlank()) root else "$root/$relative"
        return path.takeIf { File(it).isDirectory }
    }

    /** Relie un dossier ; renvoie le nombre de fichiers trouvés, ou -1 s'il est illisible. */
    suspend fun link(path: String): Int {
        val folder = File(path)
        if (!folder.isDirectory || !folder.canRead()) return -1
        if (path !in folders) {
            folders = folders + path
            save()
        }
        scan()
        return entries.count { it.path.startsWith("$path/") }
    }

    suspend fun unlink(path: String) {
        folders = folders - path
        save()
        scan()
    }

    fun count(path: String): Int = entries.count { it.path.startsWith("$path/") }

    private var lastScan = 0L

    /** Relit les dossiers au plus toutes les 30 secondes (la bibliothèque est rafraîchie souvent). */
    suspend fun scanIfStale(force: Boolean = false) {
        if (folders.isEmpty()) { if (entries.isNotEmpty()) entries = emptyList(); return }
        if (!force && System.currentTimeMillis() - lastScan < 30_000) return
        scan()
    }

    /** Relit les dossiers reliés (fichiers ajoutés ou retirés depuis le gestionnaire de fichiers). */
    suspend fun scan() {
        lastScan = System.currentTimeMillis()
        val list = folders
        if (list.isEmpty()) {
            entries = emptyList()
            return
        }
        val found = withContext(Dispatchers.IO) {
            val format = SimpleDateFormat("dd/MM/yyyy HH:mm", Locale.FRANCE)
            val result = ArrayList<Entry>()
            for (root in list) {
                val base = File(root)
                if (!base.isDirectory) continue
                base.walkTopDown()
                    .onEnter { !it.name.startsWith(".") }
                    .filter { it.isFile && !it.name.startsWith(".") }
                    .forEach { file ->
                        if (result.size >= 5000) return@forEach
                        val ext = file.extension.lowercase()
                        val audio = ext in AUDIO_EXT
                        if (!audio && ext !in VIDEO_EXT) return@forEach
                        result += Entry(
                            uid = "",
                            path = file.absolutePath,
                            title = file.nameWithoutExtension,
                            duration = null,
                            filesize = file.length().toDouble(),
                            thumbnail = null,
                            date = format.format(Date(file.lastModified())),
                            uploader = "",
                            platformName = base.name,
                            sourceUrl = "",
                            mediaType = if (audio) "audio" else "video",
                            isFolder = false,
                            exists = true,
                        )
                    }
            }
            result.sortedBy { it.title.lowercase() }
        }
        entries = found
    }

    /** Bibliothèque du moteur + fichiers des dossiers reliés (sans doublons). */
    fun merge(engine: List<Entry>): List<Entry> {
        if (entries.isEmpty()) return engine
        val known = engine.mapTo(HashSet()) { it.path }
        return engine + entries.filter { it.path !in known }
    }
}
