package com.faxel.app.ui

import android.content.Context
import android.webkit.CookieManager
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import java.io.File

/** Comptes ouverts dans le navigateur de Cinevo, reconnus à leurs cookies de connexion. */
object WebAccounts {
    class Account(val name: String, val hosts: List<String>, val keys: Set<String>)

    private val all = listOf(
        Account("YouTube", listOf("youtube.com", "google.com"), setOf("SAPISID", "__Secure-3PSID", "LOGIN_INFO")),
        Account("Facebook", listOf("facebook.com"), setOf("c_user")),
        Account("Instagram", listOf("instagram.com"), setOf("sessionid")),
        Account("TikTok", listOf("tiktok.com"), setOf("sessionid", "sid_tt")),
        Account("X", listOf("x.com", "twitter.com"), setOf("auth_token")),
        Account("Threads", listOf("threads.net", "threads.com"), setOf("sessionid")),
    )

    private fun addresses(host: String) = listOf("https://$host/", "https://www.$host/", "https://m.$host/", "https://accounts.$host/")

    private fun names(address: String): List<String> =
        runCatching { CookieManager.getInstance().getCookie(address) }.getOrNull().orEmpty()
            .split(";").map { it.substringBefore('=').trim() }.filter { it.isNotEmpty() }

    fun connected(): List<Account> = all.filter { account ->
        account.hosts.any { host -> addresses(host).any { address -> names(address).any { it in account.keys } } }
    }

    /** Android n'efface pas les cookies d'un seul site : on les fait expirer un par un. */
    fun signOut(context: Context, account: Account) {
        val manager = CookieManager.getInstance()
        for (host in account.hosts) for (address in addresses(host)) for (name in names(address)) {
            val expired = "$name=; Max-Age=0; Path=/; Secure"
            manager.setCookie(address, expired)
            manager.setCookie(address, "$expired; Domain=.$host")
        }
        manager.flush()
        // La copie donnée au moteur part aussi.
        runCatching { File(context.filesDir, "data/cookies.txt").delete() }
    }
}

/** Ligne des réglages « Comptes connectés ». */
@Composable
fun ConnectedAccountsRow() {
    var open by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().clickable { open = true }.padding(horizontal = 16.dp, vertical = 12.dp)) {
        Text(stringResource(R.string.accounts_title), color = Ink, fontSize = 16.sp)
        Text(stringResource(R.string.accounts_hint), color = Color.Gray, fontSize = 13.sp)
    }
    if (open) ConnectedAccountsDialog { open = false }
}

@Composable
private fun ConnectedAccountsDialog(onClose: () -> Unit) {
    val context = LocalContext.current
    var accounts by remember { mutableStateOf(WebAccounts.connected()) }
    AlertDialog(
        onDismissRequest = onClose,
        confirmButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.close)) } },
        title = { Text(stringResource(R.string.accounts_title)) },
        text = {
            Column {
                if (accounts.isEmpty()) Text(stringResource(R.string.accounts_none))
                accounts.forEach { account ->
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(account.name, Modifier.weight(1f), fontSize = 16.sp)
                        TextButton(
                            onClick = {
                                WebAccounts.signOut(context, account)
                                accounts = WebAccounts.connected()
                            },
                        ) { Text(stringResource(R.string.accounts_sign_out)) }
                    }
                }
            }
        },
    )
}
