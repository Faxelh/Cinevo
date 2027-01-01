package com.faxel.app

import android.Manifest
import android.app.PictureInPictureParams
import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import com.faxel.app.R
import com.faxel.app.data.Prefs
import com.faxel.app.engine.Engine
import com.faxel.app.playback.AudioConnection
import com.faxel.app.playback.VideoState
import com.faxel.app.ui.FaxelRoot
import com.faxel.app.ui.FaxelTheme

class MainActivity : AppCompatActivity() {
    private val askPermissions = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {}

    override fun onCreate(savedInstanceState: Bundle?) {
        // Ouverture protégée : ni l'écran ni le lien d'avant ne sont repris.
        val guarded = com.faxel.app.data.StartGuard.safe && savedInstanceState != null && com.faxel.app.data.StartGuard.notice
        super.onCreate(if (guarded) null else savedInstanceState)
        enableEdgeToEdge()
        AudioConnection.connect(this)
        val wanted = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= 33) wanted += Manifest.permission.POST_NOTIFICATIONS
        if (Build.VERSION.SDK_INT < 30) wanted += Manifest.permission.WRITE_EXTERNAL_STORAGE
        if (wanted.isNotEmpty() && savedInstanceState == null) askPermissions.launch(wanted.toTypedArray())
        com.faxel.app.data.KidsSpace.load(this)
        if (!com.faxel.app.data.StartGuard.notice) handle(intent)
        setContent {
            FaxelTheme {
                // L'Espace enfant prend la place de l'app : rien d'elle n'est dessous.
                if (com.faxel.app.data.KidsSpace.active) com.faxel.app.ui.KidsScreen() else FaxelRoot()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handle(intent)
    }

    /** Lien partagé depuis YouTube, TikTok, Instagram… (« Partager » → Faxel). */
    private fun handle(intent: Intent?) {
        intent ?: return
        if (intent.getBooleanExtra("cinevo.essai", false)) com.faxel.app.data.SelfTest.run(this)
        val text = when (intent.action) {
            Intent.ACTION_SEND -> intent.getStringExtra(Intent.EXTRA_TEXT) ?: intent.getStringExtra(Intent.EXTRA_SUBJECT)
            Intent.ACTION_VIEW -> intent.dataString
            else -> null
        } ?: return
        if (text.startsWith("faxel://recevoir")) {
            com.faxel.app.ui.NearSend.receive(text)
            intent.action = null
            return
        }
        val link = Regex("""https?://\S+""").find(text)?.value ?: return
        Engine.pendingAutoDownload = Prefs.oneTapShare.value
        Engine.pendingLink = link
        intent.action = null
    }

    override fun onStart() {
        super.onStart()
        visible = true
        Engine.foreground = true
        if (VideoState.open) {
            VideoState.watchFlashes()
            com.faxel.app.playback.HandsFree.start(this)
        }
    }

    override fun onStop() {
        super.onStop()
        visible = false
        Engine.foreground = false
        com.faxel.app.playback.FlashGuard.stop()
        com.faxel.app.playback.HandsFree.stop()
        VideoState.savePosition()
        // On quitte Cinevo pendant qu'un son joue : la bulle flottante prend le relais.
        if (com.faxel.app.playback.AudioConnection.isPlaying && !isChangingConfigurations) {
            com.faxel.app.playback.FloatingBubble.show(this)
        }
    }

    override fun onResume() {
        super.onResume()
        com.faxel.app.playback.FloatingBubble.hide(this)
        runDailyRingtone()
    }

    /** Sonnerie du jour : un son favori (sinon un son au hasard), une fois par jour. */
    private fun runDailyRingtone() {
        val sounds = Engine.entries.filter { it.isAudio && it.exists }
        val pool = sounds.filter { it.path in Engine.favorites }.ifEmpty { sounds }
        com.faxel.app.ui.DailyRingtone.maybeRun(this, pool.map {
            Triple(android.net.Uri.fromFile(java.io.File(it.path)), it.title, ((it.duration ?: 0.0) * 1000).toLong())
        })
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (VideoState.open && VideoState.isPlaying && Prefs.autoPip.value) enterPip()
    }

    fun enterPip() {
        if (Build.VERSION.SDK_INT < 26) return
        runCatching { enterPictureInPictureMode(pipParams()) }
    }

    /** Boutons de l'image dans l'image : vidéo précédente, lecture/pause, vidéo suivante. */
    private fun pipParams(): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder().setAspectRatio(VideoState.aspect)
        if (Build.VERSION.SDK_INT >= 26) {
            fun action(icon: Int, title: String, code: Int): android.app.RemoteAction {
                val intent = Intent(PIP_ACTION).setPackage(packageName).putExtra("code", code)
                val pending = android.app.PendingIntent.getBroadcast(
                    this, code, intent,
                    android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE,
                )
                return android.app.RemoteAction(android.graphics.drawable.Icon.createWithResource(this, icon), title, title, pending)
            }
            builder.setActions(listOf(
                action(android.R.drawable.ic_media_previous, getString(R.string.pip_previous), 1),
                if (VideoState.isPlaying) action(android.R.drawable.ic_media_pause, getString(R.string.pip_pause), 2)
                else action(android.R.drawable.ic_media_play, getString(R.string.pip_play), 2),
                action(android.R.drawable.ic_media_next, getString(R.string.pip_next), 3),
            ))
        }
        return builder.build()
    }

    private val pipReceiver = object : android.content.BroadcastReceiver() {
        override fun onReceive(context: android.content.Context, intent: Intent) {
            when (intent.getIntExtra("code", 0)) {
                1 -> VideoState.previous()
                2 -> VideoState.toggle()
                3 -> if (VideoState.hasNext) VideoState.next()
            }
            // Le bouton Lecture/Pause suit l'état réel.
            window.decorView.postDelayed({ if (VideoState.inPip) runCatching { setPictureInPictureParams(pipParams()) } }, 300)
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        VideoState.inPip = isInPictureInPictureMode
        if (isInPictureInPictureMode) {
            val filter = android.content.IntentFilter(PIP_ACTION)
            if (Build.VERSION.SDK_INT >= 33) registerReceiver(pipReceiver, filter, android.content.Context.RECEIVER_NOT_EXPORTED)
            else registerReceiver(pipReceiver, filter)
        } else {
            runCatching { unregisterReceiver(pipReceiver) }
        }
        // Fenêtre fermée depuis l'image dans l'image : on arrête la vidéo.
        if (!isInPictureInPictureMode && lifecycle.currentState == androidx.lifecycle.Lifecycle.State.CREATED) {
            VideoState.close()
        }
    }

    companion object {
        private const val PIP_ACTION = "com.faxel.app.PIP_CONTROL"
        @Volatile
        var visible = false
    }
}
