package com.faxel.app.ui

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Android
import androidx.compose.material.icons.rounded.Apps
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.graphics.drawable.toBitmap
import com.faxel.app.R
import com.faxel.app.data.Find
import java.io.File
import java.io.IOException
import java.util.zip.CRC32
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Une application installée par l'utilisateur, avec ses fichiers (un seul, ou plusieurs quand elle vient du Play Store). */
class PhoneApp(val id: String, val name: String, val version: String, val files: List<File>) {
    val size = files.sumOf { it.length() }.toDouble()
}

/** Applications envoyées d'un Android à un autre : l'application seule, jamais ses données ni ses comptes. */
object NearApps {
    private const val MORCEAUX = 200
    private const val ACTION = "com.faxel.app.INSTALLATION"

    /** Celles qui ont une icône sur l'écran d'accueil, sans les applications livrées avec le téléphone. Hors du fil de l'interface. */
    fun installed(context: Context): List<PhoneApp> {
        val packages = context.packageManager
        return packages.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0)
            .map { it.activityInfo.applicationInfo }.distinctBy { it.packageName }
            .filter { it.flags and ApplicationInfo.FLAG_SYSTEM == 0 }
            .mapNotNull { info ->
                runCatching {
                    val files = (listOf(info.sourceDir) + info.splitSourceDirs.orEmpty()).map { File(it) }
                    if (files.any { !it.canRead() }) return@runCatching null
                    PhoneApp(info.packageName, info.loadLabel(packages).toString(), packages.getPackageInfo(info.packageName, 0).versionName.orEmpty(), files)
                }.getOrNull()
            }.sortedBy { it.name.lowercase() }
    }

    fun icon(context: Context, id: String): ImageBitmap? =
        runCatching { context.packageManager.getApplicationIcon(id).toBitmap(96, 96).asImageBitmap() }.getOrNull()

    /** Copie prête à partir : un .apk, ou un .apks (une archive) si l'application est en plusieurs morceaux. */
    fun pack(app: PhoneApp, folder: File): String? {
        val stem = "${app.name} ${app.version}".replace(Regex("[^\\p{L}\\p{N} ._-]"), " ").trim(' ', '.').take(80).ifEmpty { app.id }
        val target = File(folder, stem + if (app.files.size == 1) ".apk" else ".apks")
        return try {
            if (target.exists() || folder.usableSpace < app.size + 200e6) return null
            if (app.files.size == 1) app.files[0].copyTo(target) else ZipOutputStream(target.outputStream().buffered(1 shl 20)).use { zip ->
                for (file in app.files) {
                    val sum = CRC32()                   // sans compression : un .apk l'est déjà
                    file.inputStream().use { input -> pieces(input) { bytes, n -> sum.update(bytes, 0, n) } }
                    zip.putNextEntry(ZipEntry(file.name).apply { method = ZipEntry.STORED; size = file.length(); compressedSize = file.length(); crc = sum.value })
                    file.inputStream().use { input -> pieces(input) { bytes, n -> zip.write(bytes, 0, n) } }
                    zip.closeEntry()
                }
            }
            target.absolutePath
        } catch (_: Exception) {
            target.delete()
            null
        }
    }

    private inline fun pieces(input: java.io.InputStream, each: (ByteArray, Int) -> Unit) {
        val bytes = ByteArray(1 shl 18)
        while (true) {
            val n = input.read(bytes)
            if (n < 0) return
            each(bytes, n)
        }
    }

    /** Les morceaux d'un .apks : des .apk à la racine, et rien d'autre. */
    fun parts(zip: ZipFile): List<ZipEntry> {
        val found = zip.entries().asSequence().filter { !it.isDirectory && it.name.endsWith(".apk") && '/' !in it.name && '\\' !in it.name }.toList()
        if (found.isEmpty() || found.size > MORCEAUX || found.any { it.size <= 0 }) throw IOException("archive")
        return found
    }

    /** Android demande une fois « Installer des applis inconnues » ; renvoie false s'il vient d'ouvrir ce réglage. */
    fun allowed(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || context.packageManager.canRequestPackageInstalls()) return true
        context.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + context.packageName)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        return false
    }

    /** Un .apk : l'installateur d'Android, comme pour les mises à jour de Cinevo. */
    fun open(context: Context, file: File) = context.startActivity(
        Intent(Intent.ACTION_VIEW)
            .setDataAndType(FileProvider.getUriForFile(context, context.packageName + ".files", file), "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
    )

    /** Un .apks : tous les morceaux d'un coup. Android montre sa propre confirmation. `done` : null si installée, sinon la raison. */
    fun install(context: Context, file: File, done: (String?) -> Unit) {
        val app = context.applicationContext
        val installer = app.packageManager.packageInstaller
        var id = 0
        try {
            ZipFile(file).use { zip ->
                val parts = parts(zip)
                id = installer.createSession(PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply { setSize(parts.sumOf { it.size }) })
                installer.openSession(id).use { session ->
                    for (part in parts) zip.getInputStream(part).use { input ->
                        session.openWrite(part.name, 0, part.size).use { output ->
                            input.copyTo(output, 1 shl 18)
                            session.fsync(output)
                        }
                    }
                    val action = "$ACTION.$id"
                    ContextCompat.registerReceiver(app, object : BroadcastReceiver() {
                        override fun onReceive(from: Context, intent: Intent) {
                            val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
                            if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                                @Suppress("DEPRECATION")
                                val ask = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT) ?: return
                                runCatching { app.startActivity(ask.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                                return
                            }
                            app.unregisterReceiver(this)
                            done(
                                when (status) {
                                    PackageInstaller.STATUS_SUCCESS -> null
                                    PackageInstaller.STATUS_FAILURE_ABORTED -> ""
                                    PackageInstaller.STATUS_FAILURE_INCOMPATIBLE -> app.getString(R.string.near_app_incompatible)
                                    PackageInstaller.STATUS_FAILURE_CONFLICT -> app.getString(R.string.near_app_conflict)
                                    PackageInstaller.STATUS_FAILURE_STORAGE -> app.getString(R.string.near_room)
                                    else -> app.getString(R.string.near_app_failed)
                                },
                            )
                        }
                    }, IntentFilter(action), ContextCompat.RECEIVER_NOT_EXPORTED)
                    val flags = PendingIntent.FLAG_UPDATE_CURRENT or if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
                    session.commit(PendingIntent.getBroadcast(app, id, Intent(action).setPackage(app.packageName), flags).intentSender)
                }
            }
        } catch (_: Exception) {
            if (id != 0) runCatching { installer.abandonSession(id) }
            androidx.core.os.HandlerCompat.createAsync(android.os.Looper.getMainLooper()).post { done(app.getString(R.string.near_app_failed)) }
        }
    }
}

/** Réglages › De téléphone à téléphone : envoyer des applications installées. */
@Composable
fun NearAppsButton() {
    val context = LocalContext.current.applicationContext
    var choosing by remember { mutableStateOf(false) }
    var total by remember { mutableStateOf(0) }
    var done by remember { mutableStateOf(0) }
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Surface2).clickable(enabled = total == 0) { choosing = true }.padding(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Rounded.Apps, null, tint = accent, modifier = Modifier.size(34.dp))
        Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
            Text(stringResource(R.string.near_apps), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold)
            Text(if (total > 0) stringResource(R.string.near_photos_step, done, total) else stringResource(R.string.near_apps_text), color = Muted, fontSize = 13.sp, lineHeight = 17.sp)
        }
        if (total > 0) CircularProgressIndicator(Modifier.size(24.dp), color = accent, strokeWidth = 2.dp)
    }
    if (choosing) AppChooser({ choosing = false }) { apps ->
        choosing = false
        total = apps.size
        done = 0
        NearSend.offerApps(apps, { done = it }) { total = 0 }
    }
}

@Composable
private fun AppChooser(onClose: () -> Unit, onSend: (List<PhoneApp>) -> Unit) {
    val context = LocalContext.current.applicationContext
    var apps by remember { mutableStateOf<List<PhoneApp>?>(null) }
    var search by remember { mutableStateOf("") }
    var chosen by remember { mutableStateOf(setOf<String>()) }
    LaunchedEffect(Unit) { apps = withContext(Dispatchers.IO) { runCatching { NearApps.installed(context) }.getOrDefault(emptyList()) } }
    val picked = apps.orEmpty().filter { it.id in chosen }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.near_apps)) },
        text = {
            Column {
                OutlinedTextField(search, { search = it }, singleLine = true, modifier = Modifier.fillMaxWidth(), label = { Text(stringResource(R.string.kids_search)) })
                val shown = remember(apps, search) { Find(search).let { find -> apps.orEmpty().filter { find.hits(it.name) } } }
                if (apps == null) Box(Modifier.fillMaxWidth().height(120.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = accent) }
                else LazyColumn(Modifier.height(340.dp)) {
                    items(shown, key = { it.id }) { app ->
                        Row(
                            Modifier.fillMaxWidth().clickable { chosen = if (app.id in chosen) chosen - app.id else chosen + app.id }.padding(vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            AppIcon(app.id)
                            Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
                                Text(app.name, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(formatSize(app.size), color = Muted, fontSize = 12.sp)
                            }
                            if (app.id in chosen) Icon(Icons.Rounded.CheckCircle, null, tint = Color(0xFF22C55E))
                        }
                    }
                }
                if (picked.isNotEmpty()) Text(stringResource(R.string.near_total, picked.size, formatSize(picked.sumOf { it.size })), fontWeight = FontWeight.Bold, modifier = Modifier.padding(top = 8.dp))
                Text(stringResource(R.string.near_apps_note), color = Muted, fontSize = 12.sp, lineHeight = 16.sp, modifier = Modifier.padding(top = 8.dp))
            }
        },
        confirmButton = { TextButton(enabled = picked.isNotEmpty(), onClick = { onSend(picked) }) { Text(stringResource(R.string.near_send)) } },
        dismissButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.cancel)) } },
    )
}

@Composable
private fun AppIcon(id: String) {
    val context = LocalContext.current.applicationContext
    var image by remember(id) { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(id) { image = withContext(Dispatchers.IO) { NearApps.icon(context, id) } }
    image?.let { Image(it, null, Modifier.size(44.dp)) } ?: AppSign()
}

@Composable
fun AppSign() {
    Box(Modifier.size(44.dp).clip(RoundedCornerShape(10.dp)).background(accent.copy(alpha = 0.18f)), contentAlignment = Alignment.Center) {
        Icon(Icons.Rounded.Android, null, tint = accent)
    }
}

/** Applications reçues, à installer une par une. Visible aussi dans les Réglages tant qu'il en reste. */
@Composable
fun ReceivedApps(folder: File, again: Any? = null) {
    val context = LocalContext.current.applicationContext
    var files by remember { mutableStateOf(emptyList<File>()) }
    var turn by remember { mutableStateOf(0) }
    LaunchedEffect(folder, turn, again) {
        files = withContext(Dispatchers.IO) { folder.listFiles { file -> file.extension.lowercase() in setOf("apk", "apks") }?.sortedBy { it.name.lowercase() }.orEmpty() }
    }
    if (files.isEmpty()) return
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Surface1).padding(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(stringResource(R.string.near_apps_received), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.Bold)
        Text(stringResource(R.string.near_apps_trust), color = Muted, fontSize = 12.5.sp, lineHeight = 17.sp)
        files.forEach { file -> androidx.compose.runtime.key(file.path) { ReceivedApp(context, file) { turn++ } } }
    }
}

@Composable
private fun ReceivedApp(context: Context, file: File, onChange: () -> Unit) {
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var installed by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf("") }
    Row(verticalAlignment = Alignment.CenterVertically) {
        AppSign()
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(file.nameWithoutExtension, color = Ink, fontSize = 15.sp, lineHeight = 19.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(if (installed) stringResource(R.string.near_app_done) else problem.ifEmpty { formatSize(file.length().toDouble()) },
                color = if (problem.isEmpty() || installed) Muted else Color(0xFFF97316), fontSize = 12.sp, lineHeight = 16.sp)
            TextButton(enabled = !busy, onClick = { scope.launch { withContext(Dispatchers.IO) { file.delete() }; onChange() } }, contentPadding = androidx.compose.foundation.layout.PaddingValues(0.dp)) {
                Text(stringResource(R.string.near_app_delete), fontSize = 13.sp)
            }
        }
        if (busy) CircularProgressIndicator(Modifier.size(24.dp), color = accent, strokeWidth = 2.dp)
        else if (!installed) Button(shape = RoundedCornerShape(12.dp), onClick = {
            if (!NearApps.allowed(context)) return@Button
            problem = ""
            if (file.extension.lowercase() == "apk") {
                runCatching { NearApps.open(context, file) }.onFailure { problem = context.getString(R.string.near_app_failed) }
            } else {
                busy = true
                scope.launch(Dispatchers.IO) {
                    NearApps.install(context, file) { why ->
                        busy = false
                        installed = why == null
                        problem = why.orEmpty()
                    }
                }
            }
        }) { Text(stringResource(R.string.near_app_install)) }
    }
}
