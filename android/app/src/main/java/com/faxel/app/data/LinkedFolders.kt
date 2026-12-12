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

    /** Source « Musique du téléphone » : tous les sons connus d'Android (comme l'app Music). */
    var phoneMusic by mutableStateOf(false)
        private set
    var phoneCount by mutableStateOf(0)
        private set

    fun load() {
        folders = Prefs.prefs.getString(KEY, "").orEmpty().split('\n').filter { it.isNotBlank() }
        phoneMusic = Prefs.prefs.getBoolean("phoneMusic", false)
    }

    suspend fun setPhoneMusic(on: Boolean) {
        phoneMusic = on
        Prefs.prefs.edit().putBoolean("phoneMusic", on).apply()
        scan()
    }

    /** Sons du téléphone d'après Android (dossier Music, téléchargements, carte SD…). */
    private fun phoneSongs(format: SimpleDateFormat, skip: Set<String>): List<Entry> {
        val context = Prefs.appContext
        val result = ArrayList<Entry>()
        val musicName = context.getString(com.faxel.app.R.string.src_phone_music)
        val projection = arrayOf(
            android.provider.MediaStore.Audio.Media.DATA,
            android.provider.MediaStore.Audio.Media.TITLE,
            android.provider.MediaStore.Audio.Media.ARTIST,
            android.provider.MediaStore.Audio.Media.DURATION,
            android.provider.MediaStore.Audio.Media.SIZE,
            android.provider.MediaStore.Audio.Media.DATE_ADDED,
        )
        runCatching {
            context.contentResolver.query(
                android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, projection,
                android.provider.MediaStore.Audio.Media.IS_MUSIC + " != 0", null, null,
            )?.use { cursor ->
                while (cursor.moveToNext() && result.size < 10000) {
                    val path = cursor.getString(0) ?: continue
                    if (path in skip || !File(path).canRead()) continue
                    val artist = cursor.getString(2).orEmpty().takeIf { it != "<unknown>" }.orEmpty()
                    result += Entry(
                        uid = "",
                        path = path,
                        title = cursor.getString(1).orEmpty().ifBlank { File(path).nameWithoutExtension },
                        duration = cursor.getLong(3).takeIf { it > 0 }?.let { it / 1000.0 },
                        filesize = cursor.getLong(4).toDouble(),
                        thumbnail = null,
                        date = format.format(Date(cursor.getLong(5) * 1000)),
                        uploader = artist,
                        platformName = musicName,
                        sourceUrl = "",
                        mediaType = "audio",
                        isFolder = false,
                        exists = true,
                    )
                }
            }
        }
        return result
    }

    const val PHONE_MUSIC = "phone-music"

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
        if (folders.isEmpty() && !phoneMusic) { if (entries.isNotEmpty()) entries = emptyList(); return }
        if (!force && System.currentTimeMillis() - lastScan < 30_000) return
        scan()
    }

    /** Relit les dossiers reliés (fichiers ajoutés ou retirés depuis le gestionnaire de fichiers). */
    suspend fun scan() {
        lastScan = System.currentTimeMillis()
        val list = folders
        if (list.isEmpty() && !phoneMusic) {
            entries = emptyList()
            phoneCount = 0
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
            val phone = if (phoneMusic) phoneSongs(format, result.mapTo(HashSet()) { it.path }) else emptyList()
            phoneCount = phone.size
            (result + phone).sortedBy { it.title.lowercase() }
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
