package com.faxel.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.playback.WatchParty

/** Séance à deux : ouvrir (un code), rejoindre (taper le code), quitter. */
@Composable
fun PartyDialog(onClose: () -> Unit) {
    val party = WatchParty
    var typed by remember { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(stringResource(R.string.party_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (party.together) {
                    Text(stringResource(if (party.same) R.string.party_on else if (party.waiting) R.string.party_wait else R.string.party_other))
                    TextButton(onClick = { party.leave() }) { Text(stringResource(R.string.party_leave)) }
                } else {
                    if (party.code.isEmpty()) {
                        TextButton(onClick = { party.open() }) { Text(stringResource(R.string.party_open)) }
                    } else {
                        Text(party.code, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                        Text(stringResource(R.string.party_give), fontSize = 13.sp)
                        TextButton(onClick = { party.leave() }) { Text(stringResource(R.string.cancel)) }
                    }
                    OutlinedTextField(
                        value = typed,
                        onValueChange = { text -> typed = text.uppercase().filter { it.isLetterOrDigit() }.take(16) },
                        singleLine = true,
                        visualTransformation = CodeDashes,
                        label = { Text(stringResource(R.string.dev_other_code)) },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    TextButton(onClick = { party.join(typed) }, enabled = typed.length == 16 && !party.busy) {
                        Text(if (party.busy) "…" else stringResource(R.string.party_join))
                    }
                    if (party.failed.isNotEmpty()) {
                        Text(
                            stringResource(when (party.failed) { "code" -> R.string.dev_bad; "wifi" -> R.string.party_wifi; else -> R.string.party_missing }),
                            color = Color(0xFFF97316), fontSize = 13.sp,
                        )
                    }
                }
                Text(stringResource(R.string.party_hint), fontSize = 12.sp, lineHeight = 16.sp)
            }
        },
        confirmButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.close)) } },
    )
}
