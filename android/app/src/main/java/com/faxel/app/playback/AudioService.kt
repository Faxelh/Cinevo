package com.faxel.app.playback

import android.app.PendingIntent
import android.content.Intent
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import com.faxel.app.MainActivity

/** Musique en arrière-plan : notification, écran verrouillé, casque Bluetooth. */
class AudioService : MediaSessionService() {
    private var session: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        val attributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .build()
        val player = ExoPlayer.Builder(this)
            .setAudioAttributes(attributes, true)
            .setHandleAudioBecomingNoisy(true)
            .setWakeMode(C.WAKE_MODE_LOCAL)
            .build()
        // Égaliseur et renfort des basses branchés sur le lecteur.
        AudioFx.attach(player.audioSessionId)
        com.faxel.app.data.MySpace.watch(player, video = false)
        player.addListener(object : androidx.media3.common.Player.Listener {
            override fun onAudioSessionIdChanged(audioSessionId: Int) {
                AudioFx.attach(audioSessionId)
            }
        })
        val open = PendingIntent.getActivity(
            this, 1, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        // Favori, aléatoire et répéter dans la notification et sur l'écran verrouillé.
        val buttons = SessionButtons(
            this, player,
            isFavorite = { path -> path != null && path in com.faxel.app.engine.Engine.favorites },
            toggleFavorite = { path ->
                path?.let { com.faxel.app.engine.Engine.entry(it) }?.let { com.faxel.app.engine.Engine.toggleFavorite(it) }
            },
        )
        session = MediaSession.Builder(this, player).setSessionActivity(open).setCallback(buttons).build()
        buttons.session = session
        player.addListener(buttons)
        buttons.refresh()
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        val player = session?.player
        if (player == null || !player.playWhenReady || player.mediaItemCount == 0) stopSelf()
    }

    override fun onDestroy() {
        session?.run {
            player.release()
            release()
        }
        session = null
        AudioFx.release()
        super.onDestroy()
    }
}
