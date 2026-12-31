package com.faxel.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.data.Prefs
import java.util.Locale
import kotlin.math.roundToInt

/** Calcul de l'IMC (adultes), seuils de l'Organisation mondiale de la santé. Même calcul que src/faxel/core/bmi.py. */
object BodyMass {
    val limits = listOf(18.5, 25.0, 30.0)
    val heights = 100.0..250.0      // cm
    val weights = 20.0..400.0       // kg
    private const val SCALE_LOW = 15.0
    private const val SCALE_HIGH = 40.0
    const val POUND = 0.45359237
    const val INCH = 2.54
    val colors = listOf(Color(0xFF3B82F6), Color(0xFF22C55E), Color(0xFFF97316), Color(0xFFEF4444))
    val names = listOf(R.string.imc_low, R.string.imc_normal, R.string.imc_over, R.string.imc_obese)

    fun index(height: Double, weight: Double): Double? {
        if (height !in heights || weight !in weights) return null
        val metres = height / 100
        return (weight / (metres * metres) * 10).roundToInt() / 10.0
    }

    /** 0 : insuffisant, 1 : normal, 2 : surpoids, 3 : obésité. */
    fun category(value: Double): Int = limits.count { value >= it }

    fun usual(height: Double): Pair<Double, Double> {
        val square = height / 100 * height / 100
        return limits[0] * square to 24.9 * square
    }

    fun place(value: Double): Float = ((value - SCALE_LOW) / (SCALE_HIGH - SCALE_LOW)).coerceIn(0.0, 1.0).toFloat()
}

private fun number(text: String): Double? = text.trim().replace(',', '.').toDoubleOrNull()

/** Réglages › Extras › Calculer mon IMC. */
@Composable
fun BodyMassContent() {
    val imperial = Prefs.bodyUnits.value.ifEmpty { if (Locale.getDefault().country == "US") "imperial" else "metric" } == "imperial"
    val saved = Prefs.bodyHeight.value
    val savedInches = (saved / BodyMass.INCH).roundToInt()
    // Repris à l'ouverture et au changement d'unité, pas pendant la frappe.
    var height by remember(imperial) { mutableStateOf(if (saved <= 0f) "" else if (imperial) "${savedInches / 12}" else "${saved.roundToInt()}") }
    var inches by remember(imperial) { mutableStateOf(if (saved <= 0f) "" else "${savedInches % 12}") }
    var weight by remember(imperial) { mutableStateOf("") }

    fun centimetres(): Double? {
        val value = number(height) ?: return null
        return if (imperial) (value * 12 + (number(inches) ?: 0.0)) * BodyMass.INCH else value
    }
    fun keep() { centimetres()?.let { if (it in BodyMass.heights) Prefs.bodyHeight.value = it.toFloat() } }

    val tall = centimetres()
    val kilos = number(weight)?.let { if (imperial) it * BodyMass.POUND else it }
    val value = if (tall != null && kilos != null) BodyMass.index(tall, kilos) else null

    Column {
        BodyCard {
            Row(Modifier.fillMaxWidth().clip(CircleShape).background(Surface2).padding(3.dp)) {
                listOf(false to R.string.imc_metric, true to R.string.imc_imperial).forEach { (kind, label) ->
                    Text(
                        stringResource(label), color = if (kind == imperial) Color.White else Ink, fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center,
                        modifier = Modifier.weight(1f).clip(CircleShape).background(if (kind == imperial) accent else Color.Transparent)
                            .clickable { Prefs.bodyUnits.value = if (kind) "imperial" else "metric" }.padding(vertical = 9.dp),
                    )
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Field(stringResource(R.string.imc_height), height, if (imperial) stringResource(R.string.imc_feet) else "cm", Modifier.weight(1f)) { height = it; keep() }
                if (imperial) Field("", inches, stringResource(R.string.imc_inches), Modifier.weight(1f)) { inches = it; keep() }
            }
            Field(stringResource(R.string.imc_weight), weight, if (imperial) "lb" else "kg", Modifier.fillMaxWidth()) { weight = it }
            Text(stringResource(R.string.imc_private), color = Muted, fontSize = 12.5.sp, lineHeight = 17.sp)
        }
        if (value != null && tall != null) {
            BodyCard { Result(value, tall, imperial) }
        } else if (tall != null && kilos != null) {
            BodyCard { Text(stringResource(R.string.imc_check), color = Muted, fontSize = 14.sp) }
        }
        BodyCard { Text(stringResource(R.string.imc_note), color = Muted, fontSize = 13.sp, lineHeight = 18.sp) }
    }
}

@Composable
private fun BodyCard(content: @Composable () -> Unit) {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 5.dp).clip(RoundedCornerShape(18.dp)).background(Surface1).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) { content() }
}

@Composable
private fun Field(label: String, value: String, unit: String, modifier: Modifier, onChange: (String) -> Unit) {
    OutlinedTextField(
        value, { text -> onChange(text.filter { it.isDigit() || it == ',' || it == '.' }.take(6)) }, modifier, singleLine = true,
        label = { Text(label.ifEmpty { unit }) }, suffix = { Text(unit, color = Muted) },
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal),
    )
}

@Composable
private fun Result(value: Double, tall: Double, imperial: Boolean) {
    val category = BodyMass.category(value)
    val color = BodyMass.colors[category]
    fun shown(kilos: Double) = "${(if (imperial) kilos / BodyMass.POUND else kilos).roundToInt()} ${if (imperial) "lb" else "kg"}"
    val (low, high) = BodyMass.usual(tall)
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(stringResource(R.string.imc_yours), color = Muted, fontSize = 14.sp)
        Text(String.format(Locale.getDefault(), "%.1f", value), color = Ink, fontSize = 46.sp, fontWeight = FontWeight.Bold)
        Text(
            stringResource(BodyMass.names[category]), color = color, fontSize = 15.sp, fontWeight = FontWeight.SemiBold,
            modifier = Modifier.clip(CircleShape).background(color.copy(alpha = 0.14f)).padding(horizontal = 14.dp, vertical = 6.dp),
        )
        BoxWithConstraints(Modifier.fillMaxWidth().height(20.dp)) {
            val edges = listOf(0f) + BodyMass.limits.map { BodyMass.place(it) } + 1f
            Row(Modifier.align(Alignment.Center).fillMaxWidth().height(10.dp).clip(CircleShape)) {
                BodyMass.colors.forEachIndexed { i, part ->
                    Box(Modifier.weight(edges[i + 1] - edges[i]).fillMaxHeight().background(part.copy(alpha = 0.75f)))
                }
            }
            Box(Modifier.offset(x = (maxWidth - 20.dp) * BodyMass.place(value)).size(20.dp).clip(CircleShape).background(Surface1).border(3.dp, Ink, CircleShape))
        }
        Text(stringResource(R.string.imc_range, shown(low), shown(high)), color = Muted, fontSize = 13.sp, lineHeight = 18.sp, textAlign = TextAlign.Center)
    }
}
