package com.faxel.app.playback

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import androidx.core.content.FileProvider
import java.io.File

/** Ouvrir une vidéo avec VLC ou le lecteur du téléphone. Le Coffre et les vidéos en ligne restent dans Cinevo. */
object OtherPlayer {
    private const val VLC = "org.videolan.vlc"

    fun allowed(file: File): Boolean = file.isFile && "/.coffre/" !in file.absolutePath

    /** `kind` : « system » ou « vlc ». Faux si l'application n'est pas installée. */
    fun open(context: Context, file: File, kind: String, position: Long = 0L): Boolean {
        if (!allowed(file)) return false
        return try {
            val link = FileProvider.getUriForFile(context, context.packageName + ".files", file)
            val intent = Intent(Intent.ACTION_VIEW).setDataAndType(link, "video/*")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                .putExtra("title", file.nameWithoutExtension)
            if (kind == "vlc") intent.setPackage(VLC)
            if (position > 0) intent.putExtra("position", position).putExtra("from_start", false)
            context.startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: IllegalArgumentException) {
            false                                   // dossier que Cinevo ne peut pas prêter
        } catch (_: SecurityException) {
            false
        }
    }
}
