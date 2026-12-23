package com.faxel.app.ui

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R

/**
 * Icône de l'application au choix. Android ne sait pas changer l'icône d'une app installée :
 * on active l'« alias » correspondant dans le manifeste et on désactive les autres.
 */
object AppIcons {

    /** alias (suffixe dans le manifeste), nom affiché, image d'aperçu. */
    data class Option(val alias: String, val nameRes: Int, val image: Int) {
        /** Icône d'écran d'accueil (même image que l'alias du manifeste). */
        val mipmap: Int get() = MIPMAPS[alias] ?: R.mipmap.ic_launcher
    }

    private val MIPMAPS = mapOf(
        "Original" to R.mipmap.ic_launcher, "Bleu" to R.mipmap.ic_icone_bleu, "Cercle" to R.mipmap.ic_icone_cercle,
        "Anneau" to R.mipmap.ic_icone_anneau, "Pellicule" to R.mipmap.ic_icone_pellicule, "Clap" to R.mipmap.ic_icone_clap,
        "Bobine" to R.mipmap.ic_icone_bobine, "Camera" to R.mipmap.ic_icone_camera, "Ecran" to R.mipmap.ic_icone_ecran,
        "Direct" to R.mipmap.ic_icone_direct, "Avance" to R.mipmap.ic_icone_avance, "Telecharger" to R.mipmap.ic_icone_telecharger,
        "Neon" to R.mipmap.ic_icone_neon, "Contour" to R.mipmap.ic_icone_contour, "Corail" to R.mipmap.ic_icone_corail,
        "Graphite" to R.mipmap.ic_icone_graphite, "Clair" to R.mipmap.ic_icone_clair,
    )

    private const val PACKAGE = "com.faxel.app"

    val all = listOf(
        Option("Original", R.string.icon_original, R.drawable.ic_launcher_artwork),
        Option("Bleu", R.string.icon_bleu, R.drawable.ic_icone_bleu),
        Option("Cercle", R.string.icon_cercle, R.drawable.ic_icone_cercle),
        Option("Anneau", R.string.icon_anneau, R.drawable.ic_icone_anneau),
        Option("Pellicule", R.string.icon_pellicule, R.drawable.ic_icone_pellicule),
        Option("Clap", R.string.icon_clap, R.drawable.ic_icone_clap),
        Option("Bobine", R.string.icon_bobine, R.drawable.ic_icone_bobine),
        Option("Camera", R.string.icon_camera, R.drawable.ic_icone_camera),
        Option("Ecran", R.string.icon_ecran, R.drawable.ic_icone_ecran),
        Option("Direct", R.string.icon_direct, R.drawable.ic_icone_direct),
        Option("Avance", R.string.icon_avance, R.drawable.ic_icone_avance),
        Option("Telecharger", R.string.icon_telecharger, R.drawable.ic_icone_telecharger),
        Option("Neon", R.string.icon_neon, R.drawable.ic_icone_neon),
        Option("Contour", R.string.icon_contour, R.drawable.ic_icone_contour),
        Option("Corail", R.string.icon_corail, R.drawable.ic_icone_corail),
        Option("Graphite", R.string.icon_graphite, R.drawable.ic_icone_graphite),
        Option("Clair", R.string.icon_clair, R.drawable.ic_icone_clair),
    )

    private fun component(context: Context, alias: String) =
        ComponentName(context.packageName, "$PACKAGE.IconeAlias$alias")

    /** L'icône active en ce moment (Original si aucune autre n'est activée). */
    fun current(context: Context): String {
        val manager = context.packageManager
        for (option in all) {
            if (option.alias == "Original") continue
            val state = runCatching { manager.getComponentEnabledSetting(component(context, option.alias)) }
                .getOrDefault(PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)
            if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) return option.alias
        }
        return "Original"
    }

    private fun prefs(context: Context) = context.getSharedPreferences("app_icon", Context.MODE_PRIVATE)

    /** Icône d'écran d'accueil de l'alias actif (pour le raccourci « nom »). */
    fun currentMipmap(context: Context): Int = all.firstOrNull { it.alias == current(context) }?.mipmap ?: R.mipmap.ic_launcher

    /**
     * Met l'icône choisie sur l'écran d'accueil. On active d'abord la nouvelle, puis on
     * désactive les autres : à aucun moment l'app ne se retrouve sans icône.
     * Le raccourci « nom » épinglé (Réglages › Nom de l'application) prend aussi la nouvelle image :
     * c'est souvent lui qui est sur l'écran d'accueil, et il gardait l'ancienne icône.
     */
    fun choose(context: Context, alias: String) {
        val manager = context.packageManager
        // Android 13+ : changement enregistré tout de suite (sinon il peut attendre que l'app se ferme).
        val flags = PackageManager.DONT_KILL_APP or
            (if (android.os.Build.VERSION.SDK_INT >= 33) PackageManager.SYNCHRONOUS else 0)
        runCatching { manager.setComponentEnabledSetting(component(context, alias), PackageManager.COMPONENT_ENABLED_STATE_ENABLED, flags) }
        for (option in all) {
            if (option.alias == alias) continue
            runCatching {
                manager.setComponentEnabledSetting(component(context, option.alias), PackageManager.COMPONENT_ENABLED_STATE_DISABLED, flags)
            }
        }
        prefs(context).edit().putString("alias", alias).apply()
        com.faxel.app.update.AppName.refreshShortcut(context)
    }

    /** Au lancement (et après une mise à jour) : le choix enregistré est réappliqué s'il s'est perdu. */
    fun sync(context: Context) {
        val wanted = prefs(context).getString("alias", null) ?: return
        if (all.none { it.alias == wanted }) return
        if (current(context) != wanted) choose(context, wanted) else com.faxel.app.update.AppName.refreshShortcut(context)
    }

    /**
     * Ferme Cinevo : l'écran d'accueil relit alors l'icône tout de suite
     * (certains lanceurs, Samsung notamment, ne la changent qu'à la fermeture de l'app).
     */
    fun closeApp(context: Context) {
        (context as? android.app.Activity)?.finishAndRemoveTask()
        android.os.Process.killProcess(android.os.Process.myPid())
    }
}

/** Réglages › Icône de l'application : grille d'icônes. */
@Composable
fun AppIconDialog(onClose: () -> Unit) {
    val context = LocalContext.current
    var current by remember { mutableStateOf(AppIcons.current(context)) }
    var changed by remember { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = onClose,
        confirmButton = { TextButton(onClose) { Text(stringResource(R.string.close)) } },
        dismissButton = {
            if (changed) TextButton(onClick = { AppIcons.closeApp(context) }) { Text(stringResource(R.string.icon_apply_now)) }
        },
        title = { Text(stringResource(R.string.settings_app_icon)) },
        text = {
            Column {
                LazyVerticalGrid(
                    columns = GridCells.Adaptive(84.dp),
                    contentPadding = PaddingValues(vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                    modifier = Modifier.heightIn(max = 380.dp),
                ) {
                    items(AppIcons.all) { option ->
                        val picked = option.alias == current
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            modifier = Modifier.clickable {
                                if (option.alias != current) {
                                    AppIcons.choose(context, option.alias)
                                    current = option.alias
                                    changed = true
                                }
                            },
                        ) {
                            Box {
                                Image(
                                    painter = painterResource(option.image),
                                    contentDescription = null,
                                    contentScale = ContentScale.Crop,
                                    modifier = Modifier
                                        .size(72.dp)
                                        .clip(RoundedCornerShape(17.dp))
                                        .background(Color.Black.copy(alpha = 0.2f))
                                        .border(
                                            if (picked) 3.dp else 1.dp,
                                            if (picked) accent else Color.White.copy(alpha = 0.15f),
                                            RoundedCornerShape(17.dp),
                                        ),
                                )
                                if (picked) {
                                    Text(
                                        "✓",
                                        color = accent,
                                        fontSize = 18.sp,
                                        fontWeight = FontWeight.Bold,
                                        modifier = Modifier.align(Alignment.BottomEnd).padding(4.dp),
                                    )
                                }
                            }
                            Text(
                                stringResource(option.nameRes),
                                color = if (picked) accent else Color.White,
                                fontSize = 12.sp,
                                textAlign = TextAlign.Center,
                                modifier = Modifier.fillMaxWidth().padding(top = 6.dp),
                            )
                        }
                    }
                }
                if (changed) {
                    Text(
                        stringResource(R.string.icon_changed_hint),
                        color = Color.Gray, fontSize = 13.sp,
                        modifier = Modifier.padding(top = 8.dp),
                    )
                }
            }
        },
    )
}
