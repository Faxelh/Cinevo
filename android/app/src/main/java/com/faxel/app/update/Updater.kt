package com.faxel.app.update

import com.faxel.app.ui.Ink
import com.faxel.app.ui.Bg
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.text.format.Formatter
import android.widget.Toast
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import com.faxel.app.BuildConfig
import com.faxel.app.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/** Nouvelle version publiée sur GitHub (onglet « Releases », étiquette android-NUMÉRO). */
data class NewVersion(
    val number: Int,
    val title: String,
    val apkUrl: String,
    val notes: String,
    /** Taille de l'APK (octets) et date de publication (ms). */
    val size: Long = 0L,
    val published: Long = 0L,
    /** Empreinte SHA-256 du fichier publié (vide si GitHub ne la donne pas). */
    val sha256: String = "",
) {
    /** Version affichée, ex. « 2026.1.3 » (dernier mot du titre de la Release). */
    val version: String get() = title.trim().substringAfterLast(' ')
}

/**
 * Mises à jour depuis GitHub : chaque compilation publie l'APK dans une Release.
 * L'app compare ce numéro au sien, télécharge l'APK et ouvre l'installateur d'Android.
 */
object Updater {
    const val REPO = "Faxelh/Cinevo"

    var available by mutableStateOf<NewVersion?>(null); private set
    var checking by mutableStateOf(false); private set
    var downloading by mutableStateOf(false); private set
    var progress by mutableFloatStateOf(0f); private set
    var lastError by mutableStateOf<String?>(null); private set

    /** Pourquoi la mise à jour n'a pas pu s'installer, dit clairement (place, fichier abîmé). */
    var problem by mutableStateOf<String?>(null); private set
    var checked by mutableStateOf(false); private set

    val currentBuild: Int get() = BuildConfig.VERSION_CODE
    val currentVersion: String get() = BuildConfig.VERSION_NAME

    /** Date et heure de compilation (écrite par GitHub, sinon le numéro de build en minutes). */
    val buildTime: Long
        get() = runCatching {
            java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", java.util.Locale.US)
                .apply { timeZone = java.util.TimeZone.getTimeZone("UTC") }
                .parse(BuildConfig.BUILD_TIME)?.time
        }.getOrNull() ?: (currentBuild * 60_000L)

    private fun prefs(ctx: Context) = ctx.getSharedPreferences("updates", Context.MODE_PRIVATE)

    /** Vérifie au plus une fois par jour, sauf si `force`. Renvoie la version plus récente, ou null. */
    suspend fun check(ctx: Context, force: Boolean = false): NewVersion? = withContext(Dispatchers.IO) {
        val now = System.currentTimeMillis()
        val last = prefs(ctx).getLong("last", 0L)
        if (!force && now - last < 24 * 3600 * 1000L) {
            // La version trouvée plus tôt reste connue : la pastille et la carte restent possibles.
            if (available == null) available = cached(ctx)?.takeIf { it.number > currentBuild }
            return@withContext available
        }
        checking = true
        lastError = null
        try {
            val c = URL("https://api.github.com/repos/$REPO/releases?per_page=20").openConnection() as HttpURLConnection
            c.setRequestProperty("Accept", "application/vnd.github+json")
            c.setRequestProperty("User-Agent", "Faxel-Android")
            c.connectTimeout = 15_000
            c.readTimeout = 15_000
            if (c.responseCode !in 200..299) throw Exception("GitHub : ${c.responseCode}")
            val list = JSONArray(c.inputStream.bufferedReader().readText())
            c.disconnect()
            var best: NewVersion? = null
            for (i in 0 until list.length()) {
                val r = list.getJSONObject(i)
                val tag = r.optString("tag_name")
                if (!tag.startsWith("android-")) continue
                val number = tag.removePrefix("android-").toIntOrNull() ?: continue
                val assets = r.optJSONArray("assets") ?: continue
                val apk = (0 until assets.length()).map { assets.getJSONObject(it) }
                    .firstOrNull { it.optString("name").endsWith(".apk") } ?: continue
                if (best == null || number > best.number) {
                    val published = runCatching {
                        java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", java.util.Locale.US)
                            .apply { timeZone = java.util.TimeZone.getTimeZone("UTC") }
                            .parse(r.optString("published_at"))?.time ?: 0L
                    }.getOrDefault(0L)
                    best = NewVersion(
                        number, r.optString("name", tag), apk.optString("browser_download_url"), r.optString("body"),
                        apk.optLong("size", 0L), published,
                        apk.optString("digest").takeIf { it.startsWith("sha256:") }?.removePrefix("sha256:").orEmpty(),
                    )
                }
            }
            prefs(ctx).edit().putLong("last", now).apply()
            available = best?.takeIf { it.number > currentBuild }
            store(ctx, available)
            available
        } catch (e: Exception) {
            lastError = e.message ?: "?"
            null
        } finally {
            checking = false
            checked = true
        }
    }

    fun ignored(ctx: Context): Int = prefs(ctx).getInt("ignored", 0)
    fun ignore(ctx: Context, version: NewVersion) = prefs(ctx).edit().putInt("ignored", version.number).apply()

    /** « Plus tard » : la carte revient demain ; en attendant, une pastille discrète. */
    fun snooze(ctx: Context) = prefs(ctx).edit().putLong("snoozedUntil", System.currentTimeMillis() + 24 * 3600 * 1000L).apply()
    fun snoozed(ctx: Context): Boolean = System.currentTimeMillis() < prefs(ctx).getLong("snoozedUntil", 0L)

    private fun store(ctx: Context, version: NewVersion?) {
        val editor = prefs(ctx).edit()
        if (version == null) {
            editor.remove("cached")
        } else {
            editor.putString(
                "cached",
                org.json.JSONObject()
                    .put("number", version.number).put("title", version.title).put("url", version.apkUrl)
                    .put("notes", version.notes).put("size", version.size).put("published", version.published)
                    .put("sha256", version.sha256)
                    .toString(),
            )
        }
        editor.apply()
    }

    private fun cached(ctx: Context): NewVersion? = runCatching {
        val o = org.json.JSONObject(prefs(ctx).getString("cached", null) ?: return null)
        NewVersion(
            o.getInt("number"), o.optString("title"), o.optString("url"), o.optString("notes"),
            o.optLong("size"), o.optLong("published"), o.optString("sha256"),
        )
    }.getOrNull()

    /** Télécharge l'APK puis ouvre l'installateur d'Android. Renvoie false si une autorisation manque. */
    suspend fun install(ctx: Context, version: NewVersion): Boolean {
        lastError = null
        problem = null
        // Android demande une fois l'autorisation « Installer des applis inconnues ».
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !ctx.packageManager.canRequestPackageInstalls()) {
            ctx.startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + ctx.packageName))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            return false
        }
        val file = withContext(Dispatchers.IO) {
            downloading = true
            progress = 0f
            try {
                val folder = File(ctx.cacheDir, "maj").apply { mkdirs() }
                val dest = File(folder, "Cinevo-${version.number}.apk")
                folder.listFiles()?.forEach { if (it != dest) it.delete() }
                if (!healthy(ctx, dest, version)) {
                    // Le fichier, la copie qu'en fait Android et ses bibliothèques : environ trois fois sa taille.
                    val needed = version.size * 3 - dest.length()
                    if (version.size > 0 && folder.usableSpace < needed) {
                        problem = ctx.getString(R.string.upd_space, Formatter.formatShortFileSize(ctx, needed))
                        throw IOException("espace insuffisant")
                    }
                    fetch(dest, version)
                    if (!healthy(ctx, dest, version)) {
                        // Fichier abîmé en route : on repart de zéro, une fois.
                        dest.delete()
                        progress = 0f
                        fetch(dest, version)
                    }
                    if (!healthy(ctx, dest, version)) {
                        dest.delete()
                        problem = ctx.getString(R.string.upd_broken)
                        throw IOException("fichier abîmé")
                    }
                }
                dest
            } catch (e: Exception) {
                lastError = e.message ?: "?"
                null
            } finally {
                downloading = false
            }
        } ?: return false
        val uri = FileProvider.getUriForFile(ctx, ctx.packageName + ".files", file)
        ctx.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        return true
    }

    /** Le fichier est complet, identique à celui publié (empreinte) et lisible par Android. */
    private fun healthy(ctx: Context, file: File, version: NewVersion): Boolean {
        if (!file.isFile || file.length() == 0L) return false
        if (version.size > 0 && file.length() != version.size) return false
        if (version.sha256.isNotEmpty() && !sha256(file).equals(version.sha256, ignoreCase = true)) return false
        val info = runCatching { ctx.packageManager.getPackageArchiveInfo(file.path, 0) }.getOrNull()
        return info?.packageName == ctx.packageName
    }

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(256 * 1024)
            while (true) {
                val n = input.read(buffer)
                if (n < 0) break
                digest.update(buffer, 0, n)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    /** Télécharge l'APK ; une coupure de réseau reprend là où elle s'est arrêtée. */
    private suspend fun fetch(dest: File, version: NewVersion) {
        var attempt = 0
        while (true) {
            try {
                receive(dest, version)
                return
            } catch (e: IOException) {
                attempt++
                if (attempt >= 4) throw e
                delay(1500L * attempt)
            }
        }
    }

    private fun receive(dest: File, version: NewVersion) {
        if (version.size > 0 && dest.length() > version.size) dest.delete()
        val start = dest.length()
        if (version.size > 0 && start == version.size) return
        var address = version.apkUrl
        var c = connect(address, start)
        var hops = 0
        while (c.responseCode in 300..399 && hops < 6) {
            address = c.getHeaderField("Location") ?: break
            c.disconnect()
            c = connect(address, start)
            hops++
        }
        try {
            val code = c.responseCode
            if (code != 200 && code != 206) {
                if (code == 416) dest.delete()
                throw IOException("GitHub : $code")
            }
            val resumed = code == 206
            var received = if (resumed) start else 0L
            val total = if (version.size > 0) version.size else received + c.contentLengthLong
            c.inputStream.use { input ->
                FileOutputStream(dest, resumed).use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        output.write(buffer, 0, n)
                        received += n
                        if (total > 0) progress = (received.toFloat() / total).coerceIn(0f, 1f)
                    }
                }
            }
            if (version.size > 0 && received < version.size) throw IOException("téléchargement coupé")
        } finally {
            c.disconnect()
        }
    }

    private fun connect(address: String, start: Long): HttpURLConnection {
        val c = URL(address).openConnection() as HttpURLConnection
        c.instanceFollowRedirects = false
        c.connectTimeout = 20_000
        c.readTimeout = 30_000
        c.setRequestProperty("User-Agent", "Faxel-Android")
        c.setRequestProperty("Accept-Encoding", "identity")
        if (start > 0) c.setRequestProperty("Range", "bytes=$start-")
        return c
    }
}

/**
 * Au démarrage : la carte complète la première fois qu'une version sort,
 * puis (après « Plus tard ») une pastille discrète en haut de l'écran.
 */
@Composable
fun UpdateCheck() {
    AppNameAfterUpdate()
    val context = LocalContext.current
    var offered by remember { mutableStateOf<NewVersion?>(null) }
    var pill by remember { mutableStateOf<NewVersion?>(null) }
    LaunchedEffect(Unit) {
        // L'icône choisie dans les Réglages est réappliquée (et le raccourci « nom » suit).
        kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { com.faxel.app.ui.AppIcons.sync(context) }
        val v = Updater.check(context) ?: return@LaunchedEffect
        if (Updater.ignored(context) == v.number) return@LaunchedEffect
        if (Updater.snoozed(context)) pill = v else {
            kotlinx.coroutines.delay(1200)
            offered = v
        }
    }
    pill?.let { v ->
        UpdatePill(v) {
            pill = null
            offered = v
        }
        LaunchedEffect(v.number) {
            kotlinx.coroutines.delay(12_000)
            pill = null
        }
    }
    offered?.let { v ->
        UpdateDialog(v) { ignore ->
            if (ignore) Updater.ignore(context, v)
            offered = null
        }
    }
}

/** Ligne des Réglages : version installée + « Rechercher une mise à jour ». */
@Composable
fun UpdateSettingsRow() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var found by remember { mutableStateOf<NewVersion?>(null) }
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(enabled = !Updater.checking) {
                scope.launch {
                    val v = Updater.check(context, force = true)
                    if (v != null) {
                        found = v
                    } else {
                        Toast.makeText(
                            context,
                            context.getString(if (Updater.lastError != null) R.string.upd_error else R.string.upd_uptodate),
                            Toast.LENGTH_SHORT,
                        ).show()
                    }
                }
            }
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.upd_check), color = Ink, fontSize = 16.sp)
            Text(
                stringResource(R.string.upd_installed, Updater.currentVersion),
                color = Color.Gray, fontSize = 13.sp,
            )
            Text(
                stringResource(R.string.upd_deployed, Changelog.day(Updater.buildTime)),
                color = Color.Gray, fontSize = 12.sp,
            )
        }
        if (Updater.checking) {
            CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.width(4.dp))
        } else if (Updater.available != null) {
            Text(Updater.available?.version.orEmpty(), color = MaterialTheme.colorScheme.primary, fontSize = 14.sp)
        }
    }
    found?.let { v ->
        UpdateDialog(v) { ignore ->
            if (ignore) Updater.ignore(context, v)
            found = null
        }
    }
}
