package com.faxel.app.ui

import android.content.Context
import android.content.Intent
import android.provider.Settings.Global
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AcUnit
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.CardGiftcard
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.NightsStay
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import kotlinx.coroutines.launch
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.repeatOnLifecycle
import com.faxel.app.R
import com.faxel.app.data.Prefs
import java.util.Calendar
import java.util.GregorianCalendar
import kotlin.math.sin
import kotlinx.coroutines.delay
import org.json.JSONObject

/** Vœux des fêtes : trouvés avec la date du téléphone, sans réseau, et de retour chaque année. */
data class Season(val kind: Kind, val year: Int) {
    /** `code` : le nom de la fête dans le livre de vœux (voeux.json). */
    enum class Kind(val code: String) { Noel("noel"), Fetes("fetes"), Reveillon("reveillon"), NouvelAn("nouvelAn") }

    val snow: Boolean get() = kind == Kind.Noel || kind == Kind.Fetes

    val key: String get() = kind.name + "-" + year

    /** Ce que la croix range : la fête, pour aujourd'hui seulement. */
    val today: String get() = GregorianCalendar().let { key + "-" + it.get(Calendar.YEAR) + "-" + it.get(Calendar.DAY_OF_YEAR) }

    /** Remplace « Bonjour » sur l'accueil. */
    val hello: Int
        get() = when (kind) {
            Kind.Noel -> R.string.season_noel
            Kind.Fetes -> R.string.season_fetes
            Kind.Reveillon -> R.string.season_reveillon
            Kind.NouvelAn -> R.string.season_nouvelan
        }

    val icon: ImageVector
        get() = when (kind) {
            Kind.Noel -> Icons.Rounded.CardGiftcard
            Kind.Fetes -> Icons.Rounded.AcUnit
            Kind.Reveillon -> Icons.Rounded.NightsStay
            Kind.NouvelAn -> Icons.Rounded.AutoAwesome
        }

    /** Le médaillon illustré, dans la langue de l'app. */
    fun emblem(context: Context): Int = when (context.resources.configuration.locales[0].language) {
        "fr" -> listOf(R.drawable.fete_noel_fr, R.drawable.fete_fetes_fr, R.drawable.fete_reveillon_fr, R.drawable.fete_an_fr)
        "es" -> listOf(R.drawable.fete_noel_es, R.drawable.fete_fetes_es, R.drawable.fete_reveillon_es, R.drawable.fete_an_es)
        "de" -> listOf(R.drawable.fete_noel_de, R.drawable.fete_fetes_de, R.drawable.fete_reveillon_de, R.drawable.fete_an_de)
        "ru" -> listOf(R.drawable.fete_noel_ru, R.drawable.fete_fetes_ru, R.drawable.fete_reveillon_ru, R.drawable.fete_an_ru)
        else -> listOf(R.drawable.fete_noel_en, R.drawable.fete_fetes_en, R.drawable.fete_reveillon_en, R.drawable.fete_an_en)
    }[kind.ordinal]

    val colors: List<Color>
        get() = if (snow) listOf(Color(0xFF0D5C3D), Color(0xFFB8212E)) else listOf(Color(0xFF29216B), Color(0xFF8C33C7))

    fun title(context: Context): String =
        if (kind == Kind.NouvelAn) context.getString(R.string.season_nouvelan_year, year.toString()) else context.getString(hello)

    /** Avec le nom choisi dans « Mon espace », s'il y en a un. */
    fun titleWithName(context: Context): String {
        val name = Prefs.profileName.value.trim()
        return if (name.isEmpty()) title(context) else title(context) + ", " + name
    }

    /** Le message du moment : assemblé tout seul à partir du livre de vœux, un nouveau toutes les 5 minutes. */
    fun message(context: Context, slot: Int): String =
        Wishes.text(context, this, slot) ?: context.getString(R.string.season_nouvelan_text, FaxelApps.ME)

    companion object {
        /** La fête du jour, s'il y en a une. En russe, Noël est le 7 janvier. */
        fun at(date: Calendar, russian: Boolean): Season? {
            val year = date.get(Calendar.YEAR)
            val month = date.get(Calendar.MONTH)
            val day = date.get(Calendar.DAY_OF_MONTH)
            return when {
                month == Calendar.DECEMBER && day == 31 -> Season(Kind.Reveillon, year + 1)
                month == Calendar.JANUARY && day <= 10 -> Season(if (russian && day in 6..8) Kind.Noel else Kind.NouvelAn, year)
                month != Calendar.DECEMBER || day < 24 -> null
                // Du 27 au 30 : les fêtes continuent, on souhaite déjà l'année suivante.
                !russian && day <= 26 -> Season(Kind.Noel, year)
                else -> Season(Kind.Fetes, year + 1)
            }
        }
    }
}

/**
 * Le livre de vœux (voeux.json, le même sur iPhone, Android et Windows) : une accroche, un souhait et une fin.
 * Les trois listes ont 8, 25 et 11 phrases : 2 200 messages différents avant qu'un seul ne revienne.
 */
object Wishes {
    const val PERIOD = 300_000L

    private var opened: Pair<String, JSONObject>? = null

    fun slot(now: Long = System.currentTimeMillis()): Int = (now / PERIOD).toInt()

    fun text(context: Context, season: Season, slot: Int): String? = runCatching {
        val book = book(context)
        val first = book.getJSONObject("debut").getJSONArray(season.kind.code)
        val own = book.getJSONObject("propre").getJSONArray(season.kind.code)
        val all = book.getJSONArray("souhait")
        val last = book.getJSONArray("fin")
        val middle = slot % (own.length() + all.length())
        listOf(
            first.getString(slot % first.length()),
            if (middle < own.length()) own.getString(middle) else all.getString(middle - own.length()),
            last.getString(slot % last.length()),
        ).joinToString(" ").replace("{year}", season.year.toString()).replace("{app}", FaxelApps.ME)
    }.getOrNull()

    /** Lu une seule fois, et seulement pendant les fêtes. */
    private fun book(context: Context): JSONObject {
        val language = context.resources.configuration.locales[0].language
        opened?.let { if (it.first == language) return it.second }
        val all = JSONObject(context.assets.open("voeux.json").use { it.readBytes().toString(Charsets.UTF_8) })
        val book = all.optJSONObject(language) ?: all.getJSONObject("en")
        opened = language to book
        return book
    }
}

object SeasonCenter {
    /** Messages passés à la main (« Un autre message »). */
    var turned by mutableIntStateOf(0)
        private set
    /** Le bandeau qui passe quelques secondes quand la carte de l'accueil n'est pas à l'écran. */
    var passing by mutableStateOf<Season?>(null)
        private set
    var cardVisible = false

    fun another() { turned++ }

    fun stopPassing() { passing = null }

    /** Toutes les 5 minutes, tant que l'app est ouverte : un nouveau message passe, sans rien bloquer. */
    suspend fun pass(context: Context) {
        while (true) {
            delay((Wishes.PERIOD - System.currentTimeMillis() % Wishes.PERIOD).coerceAtLeast(1_000))
            val season = current(context) ?: continue
            if (hidden == season.today || shown != null || cardVisible) continue
            passing = season
            delay(9_000)
            passing = null
        }
    }

    var enabled by mutableStateOf(false)
        private set
    var hidden by mutableStateOf("")
        private set
    var shown by mutableStateOf<Season?>(null)
        private set

    private fun prefs(context: Context) = context.getSharedPreferences("season", Context.MODE_PRIVATE)

    fun load(context: Context) {
        hidden = prefs(context).getString("hidden", "").orEmpty()
        enabled = prefs(context).getBoolean("enabled", true)
    }

    fun change(context: Context, on: Boolean) {
        prefs(context).edit().putBoolean("enabled", on).apply()
        enabled = on
        if (!on) return
        // Rallumés dans les Réglages : la carte revient, et un message s'affiche tout de suite.
        prefs(context).edit().putString("hidden", "").apply()
        hidden = ""
        current(context)?.let { show(it) }
    }

    fun current(context: Context): Season? =
        if (!enabled) null else Season.at(GregorianCalendar(), context.resources.configuration.locales[0].language == "ru")

    /** Au premier passage pendant la fête : les vœux s'affichent, une seule fois. */
    fun offer(context: Context) {
        val season = current(context) ?: return
        if (prefs(context).getString("seen", "") == season.key) return
        prefs(context).edit().putString("seen", season.key).apply()
        shown = season
    }

    fun show(season: Season) {
        passing = null
        shown = season
    }

    fun close() { shown = null }

    /** La carte de l'accueil est rangée jusqu'à demain. */
    fun hide(context: Context, season: Season) {
        prefs(context).edit().putString("hidden", season.today).apply()
        hidden = season.today
    }
}

private class Flake(private val index: Int) {
    private fun part(step: Double) = (((index + 1) * step) % 1.0).toFloat()

    val x = part(0.618034)
    val y = part(0.414214)
    val size = 4f + part(0.732051) * 6f
    val speed = 0.05f + part(0.236068) * 0.09f
    val phase = part(0.302776) * 6.28f
    val hue = part(0.541381)
}

private val flakes = List(48) { Flake(it) }

/** Neige à Noël, confettis au Nouvel An. S'arrête au bout de quelques secondes : le téléphone ne chauffe pas. */
@Composable
private fun SeasonParticles(snow: Boolean, modifier: Modifier) {
    val context = LocalContext.current
    var time by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(Unit) {
        val scale = runCatching { Global.getFloat(context.contentResolver, Global.ANIMATOR_DURATION_SCALE, 1f) }.getOrDefault(1f)
        if (scale == 0f) return@LaunchedEffect
        val start = withFrameNanos { it }
        while (time < 14f) withFrameNanos { time = (it - start) / 1_000_000_000f }
    }
    Canvas(modifier) {
        for (flake in flakes) {
            val fall = (flake.y + time * flake.speed) % 1.1f - 0.05f
            val center = Offset((flake.x + sin(time * 0.9f + flake.phase) * 0.025f) * size.width, fall * size.height)
            val side = flake.size.dp.toPx()
            if (snow) {
                drawCircle(Color.White.copy(alpha = 0.45f + flake.hue * 0.45f), side / 2f, center)
            } else {
                rotate((time * 2f + flake.phase) * 57.3f, center) {
                    drawRect(Color.hsv(flake.hue * 359f, 0.8f, 1f), Offset(center.x - side * 0.65f, center.y - side * 0.3f), Size(side * 1.3f, side * 0.6f))
                }
            }
        }
    }
}

/** La carte de vœux en image, sans les boutons, dans la Galerie. */
private suspend fun savePicture(context: Context, season: Season, message: String): Boolean {
    val file = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
        runCatching {
            val width = 1200
            val margin = 90f
            fun text(value: String, size: Float, bold: Boolean, alpha: Int = 255): android.text.StaticLayout {
                val paint = android.text.TextPaint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply {
                    color = android.graphics.Color.WHITE
                    this.alpha = alpha
                    textSize = size
                    typeface = if (bold) android.graphics.Typeface.DEFAULT_BOLD else android.graphics.Typeface.DEFAULT
                }
                return android.text.StaticLayout.Builder.obtain(value, 0, value.length, paint, (width - 2 * margin).toInt())
                    .setAlignment(android.text.Layout.Alignment.ALIGN_CENTER).setLineSpacing(0f, 1.15f).build()
            }
            val parts = listOf(
                text(season.titleWithName(context), 96f, true),
                text(message, 54f, false),
                text(context.getString(R.string.season_sign, FaxelApps.ME), 42f, true, 215),
            )
            val side = 720
            val gap = 48f
            val height = (margin * 2 + side + parts.sumOf { it.height } + gap * parts.size).toInt()
            val picture = android.graphics.Bitmap.createBitmap(width, height, android.graphics.Bitmap.Config.ARGB_8888)
            val canvas = android.graphics.Canvas(picture)
            canvas.drawPaint(android.graphics.Paint().apply {
                shader = android.graphics.LinearGradient(0f, 0f, width.toFloat(), height.toFloat(),
                    season.colors.first().toArgb(), season.colors.last().toArgb(), android.graphics.Shader.TileMode.CLAMP)
            })
            val emblem = android.graphics.BitmapFactory.decodeResource(context.resources, season.emblem(context))
            val left = (width - side) / 2
            canvas.drawBitmap(emblem, null, android.graphics.Rect(left, margin.toInt(), left + side, margin.toInt() + side),
                android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG))
            var top = margin + side + gap
            for (part in parts) {
                canvas.save()
                canvas.translate(margin, top)
                part.draw(canvas)
                canvas.restore()
                top += part.height + gap
            }
            java.io.File(context.cacheDir, "Voeux_Cinevo_${System.currentTimeMillis()}.png").also { out ->
                out.outputStream().use { picture.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }
            }
        }.getOrNull()
    } ?: return false
    return try {
        Exporter.toGallery(context, listOf(file)) == 1
    } finally {
        file.delete()
    }
}

/** Les vœux en plein écran, au premier passage ou en touchant la carte de l'accueil. */
@Composable
private fun SeasonCard(season: Season) {
    val context = LocalContext.current
    // Le message ne change pas sous les yeux de qui le lit : seulement avec « Un autre message ».
    val opened = remember { Wishes.slot() }
    val message = season.message(context, opened + SeasonCenter.turned)
    var asking by remember { mutableStateOf(Prefs.profileName.value.isBlank()) }
    var typed by remember { mutableStateOf("") }
    var saving by remember { mutableStateOf(false) }
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    Dialog(onDismissRequest = { SeasonCenter.close() }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            SeasonParticles(season.snow, Modifier.fillMaxSize())
            Column(
                Modifier.padding(24.dp).widthIn(max = 360.dp).clip(RoundedCornerShape(28.dp))
                    .background(Brush.linearGradient(season.colors)).verticalScroll(rememberScrollState()).padding(24.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Image(painterResource(season.emblem(context)), null, modifier = Modifier.size(196.dp))
                Text(season.titleWithName(context), color = Color.White, fontSize = 28.sp, lineHeight = 34.sp, fontWeight = FontWeight.ExtraBold, textAlign = TextAlign.Center)
                // Pas encore de nom : on le demande ici, une fois, pour des vœux à son nom.
                if (asking) {
                    val keep = {
                        val clean = typed.trim()
                        if (clean.isNotEmpty()) { Prefs.profileName.value = clean; asking = false }
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        androidx.compose.material3.OutlinedTextField(
                            value = typed, onValueChange = { typed = it.take(32) }, singleLine = true,
                            placeholder = { Text(stringResource(R.string.first_name), color = Color.White.copy(alpha = 0.7f)) },
                            textStyle = androidx.compose.ui.text.TextStyle(color = Color.White, fontSize = 16.sp),
                            shape = RoundedCornerShape(50), modifier = Modifier.weight(1f),
                        )
                        TextButton(onClick = keep) { Text("OK", color = Color.White, fontWeight = FontWeight.Bold) }
                    }
                }
                Crossfade(message, label = "voeux") { text ->
                    Text(text, color = Color.White, fontSize = 16.sp, lineHeight = 23.sp, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
                }
                TextButton(
                    onClick = { SeasonCenter.another() },
                    colors = ButtonDefaults.textButtonColors(containerColor = Color.White.copy(alpha = 0.18f), contentColor = Color.White),
                ) {
                    Icon(Icons.Rounded.Refresh, null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.season_another), fontWeight = FontWeight.SemiBold)
                }
                Text(
                    stringResource(R.string.season_sign, FaxelApps.ME),
                    color = Color.White.copy(alpha = 0.8f), fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                )
                Button(
                    onClick = { SeasonCenter.close() },
                    modifier = Modifier.fillMaxWidth().height(48.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = season.colors.first()),
                ) { Text(stringResource(R.string.season_thanks), fontWeight = FontWeight.Bold, fontSize = 16.sp) }
                TextButton(enabled = !saving, onClick = {
                    saving = true
                    scope.launch {
                        val ok = savePicture(context, season, message)
                        saving = false
                        android.widget.Toast.makeText(context, if (ok) R.string.season_saved else R.string.season_not_saved, android.widget.Toast.LENGTH_LONG).show()
                    }
                }) { Text(stringResource(R.string.season_save), color = Color.White, fontWeight = FontWeight.SemiBold) }
                TextButton(onClick = {
                    val send = Intent(Intent.ACTION_SEND).setType("text/plain")
                        .putExtra(Intent.EXTRA_TEXT, season.title(context) + " !\n" + message)
                    runCatching { context.startActivity(Intent.createChooser(send, null)) }
                }) { Text(stringResource(R.string.season_share), color = Color.White, fontWeight = FontWeight.SemiBold) }
            }
        }
    }
}

/** Carte discrète de l'accueil pendant les fêtes : la toucher rouvre les vœux, la croix la range. */
@Composable
fun SeasonBanner(season: Season, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    var slot by remember { mutableIntStateOf(Wishes.slot()) }
    // Un nouveau message toutes les 5 minutes, seulement quand la carte est à l'écran.
    LaunchedEffect(Unit) {
        while (true) {
            delay((Wishes.PERIOD - System.currentTimeMillis() % Wishes.PERIOD).coerceAtLeast(1_000))
            slot = Wishes.slot()
        }
    }
    DisposableEffect(Unit) {
        SeasonCenter.cardVisible = true
        onDispose { SeasonCenter.cardVisible = false }
    }
    Box(modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Brush.linearGradient(season.colors)).clickable { SeasonCenter.show(season) }) {
    // La neige ne tombe que quelques secondes à chaque passage sur l'accueil : le téléphone ne chauffe pas.
    SeasonParticles(season.snow, Modifier.matchParentSize())
    Row(Modifier.fillMaxWidth().padding(start = 8.dp, end = 6.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Image(painterResource(season.emblem(context)), null, modifier = Modifier.size(104.dp))
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(season.titleWithName(context), color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Crossfade(season.message(context, slot + SeasonCenter.turned), label = "voeux") { text ->
                Text(text, color = Color.White.copy(alpha = 0.9f), fontSize = 13.sp, lineHeight = 17.sp, maxLines = 3, overflow = TextOverflow.Ellipsis)
            }
        }
        Box(
            Modifier.size(40.dp).clip(CircleShape).clickable { SeasonCenter.hide(context, season) },
            contentAlignment = Alignment.Center,
        ) { Icon(Icons.Rounded.Close, stringResource(R.string.close), tint = Color.White, modifier = Modifier.size(18.dp)) }
    }
    }
}

/** À poser une fois à la racine. `busy` : lecture en plein écran, les vœux attendent. */
@Composable
fun SeasonWishes(busy: Boolean) {
    val context = LocalContext.current
    val scope = LocalLifecycleOwner.current
    LaunchedEffect(busy) {
        SeasonCenter.load(context)
        SeasonCenter.stopPassing()
        if (busy) return@LaunchedEffect
        // Seulement quand l'app est à l'écran : rien ne tourne en arrière-plan.
        scope.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            delay(1_600)
            SeasonCenter.offer(context)
            try {
                SeasonCenter.pass(context)
            } finally {
                SeasonCenter.stopPassing()
            }
        }
    }
    SeasonCenter.shown?.let { SeasonCard(it) }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        val season = SeasonCenter.passing
        var last by remember { mutableStateOf(season) }
        if (season != null) last = season
        AnimatedVisibility(
            season != null && !busy,
            enter = slideInVertically { -it } + fadeIn(),
            exit = slideOutVertically { -it } + fadeOut(),
        ) { last?.let { SeasonPassing(it) } }
    }
}

/** Le message qui passe en haut de l'écran : le toucher ouvre les vœux, la croix le range. */
@Composable
private fun SeasonPassing(season: Season) {
    val context = LocalContext.current
    val slot = remember { Wishes.slot() }
    Row(
        Modifier.statusBarsPadding().padding(horizontal = 14.dp, vertical = 6.dp).widthIn(max = 520.dp).fillMaxWidth()
            .clip(RoundedCornerShape(20.dp)).background(Brush.linearGradient(season.colors))
            .clickable { SeasonCenter.show(season) }.padding(start = 14.dp, end = 4.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(season.icon, null, tint = Color.White, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(10.dp))
        Text(
            season.message(context, slot + SeasonCenter.turned), color = Color.White, fontSize = 13.sp, lineHeight = 17.sp,
            maxLines = 3, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f),
        )
        Box(Modifier.size(40.dp).clip(CircleShape).clickable { SeasonCenter.stopPassing() }, contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.Close, stringResource(R.string.close), tint = Color.White, modifier = Modifier.size(16.dp))
        }
    }
}
