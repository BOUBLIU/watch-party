package com.boubliu.watch_party

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Rational
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val MEDIA_ACTION = "com.boubliu.watch_party.MEDIA_ACTION"
        private const val CHANNEL_ID = "lecture"
        private const val NOTIFICATION_ID = 7
    }

    // ------------------------------------------------ Image dans l'image

    private var pipAllowed = false
    private var pipRatio = Rational(16, 9)
    private var pipChannel: MethodChannel? = null

    /** Lecture en cours : choisit le bouton Pause ou Lecture de la petite fenêtre. */
    private var pipPlaying = true

    private fun pipSupported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    /** Le système accepte un format entre 1:2,39 et 2,39:1. */
    private fun ratioOf(width: Int, height: Int): Rational {
        if (width <= 0 || height <= 0) return Rational(16, 9)
        val r = width.toDouble() / height.toDouble()
        return when {
            r > 2.39 -> Rational(239, 100)
            r < 1 / 2.39 -> Rational(100, 239)
            else -> Rational(width, height)
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun pipAction(icon: Int, label: String, name: String, code: Int): RemoteAction {
        val intent = Intent(MEDIA_ACTION).setPackage(packageName).putExtra("action", name)
        val pending = PendingIntent.getBroadcast(
            this, code, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        return RemoteAction(Icon.createWithResource(this, icon), label, label, pending)
    }

    /** Boutons de la petite fenêtre : reculer de 10 s, lecture/pause, avancer de 10 s. */
    @RequiresApi(Build.VERSION_CODES.O)
    private fun pipActions(): List<RemoteAction> = listOf(
        pipAction(android.R.drawable.ic_media_rew, "Reculer de 10 s", "rewind", 11),
        if (pipPlaying) pipAction(android.R.drawable.ic_media_pause, "Pause", "pause", 12)
        else pipAction(android.R.drawable.ic_media_play, "Lecture", "play", 13),
        pipAction(android.R.drawable.ic_media_ff, "Avancer de 10 s", "forward", 14),
    )

    @RequiresApi(Build.VERSION_CODES.O)
    private fun pipParams(): PictureInPictureParams {
        ensureReceiver()
        val builder = PictureInPictureParams.Builder().setAspectRatio(pipRatio).setActions(pipActions())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(pipAllowed)
            builder.setSeamlessResizeEnabled(true)
        }
        return builder.build()
    }

    private fun applyPip() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !pipSupported()) return
        setPictureInPictureParams(pipParams())
    }

    private fun enterPip(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !pipSupported()) return false
        return enterPictureInPictureMode(pipParams())
    }

    // Android 8 à 11 : bouton Accueil pendant la lecture → image dans l'image.
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (pipAllowed && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            try {
                enterPip()
            } catch (_: Exception) {
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pipChannel?.invokeMethod("changed", isInPictureInPictureMode)
    }

    // ------------------------------------- Commandes de lecture du système

    private var mediaChannel: MethodChannel? = null
    private var session: MediaSession? = null
    private var receiverRegistered = false
    private val actionReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val action = intent?.getStringExtra("action") ?: return
            mediaChannel?.invokeMethod("action", mapOf("action" to action))
        }
    }

    /** Reçoit les boutons de la notification et de la petite fenêtre. */
    private fun ensureReceiver() {
        if (receiverRegistered) return
        ContextCompat.registerReceiver(
            this, actionReceiver, IntentFilter(MEDIA_ACTION), ContextCompat.RECEIVER_NOT_EXPORTED
        )
        receiverRegistered = true
    }

    private fun sendAction(action: String, position: Long? = null) {
        val args = HashMap<String, Any>()
        args["action"] = action
        if (position != null) args["position"] = position
        mediaChannel?.invokeMethod("action", args)
    }

    private fun ensureSession(): MediaSession {
        session?.let { return it }
        val s = MediaSession(this, "Choupiflix")
        s.setCallback(object : MediaSession.Callback() {
            override fun onPlay() = sendAction("play")
            override fun onPause() = sendAction("pause")
            override fun onSkipToNext() = sendAction("next")
            override fun onFastForward() = sendAction("forward")
            override fun onRewind() = sendAction("rewind")
            override fun onSeekTo(pos: Long) = sendAction("seek", pos)
        })
        s.isActive = true
        session = s
        return s
    }

    private fun mediaAction(icon: Int, label: String, name: String, code: Int): Notification.Action {
        val intent = Intent(MEDIA_ACTION).setPackage(packageName).putExtra("action", name)
        val pending = PendingIntent.getBroadcast(
            this, code, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        return Notification.Action.Builder(Icon.createWithResource(this, icon), label, pending).build()
    }

    private fun updateSession(
        title: String, subtitle: String, playing: Boolean, position: Long, duration: Long, hasNext: Boolean
    ) {
        val s = ensureSession()
        s.setMetadata(
            MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, subtitle)
                .putLong(MediaMetadata.METADATA_KEY_DURATION, duration)
                .build()
        )
        var actions = PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_SEEK_TO or PlaybackState.ACTION_FAST_FORWARD or PlaybackState.ACTION_REWIND
        if (hasNext) actions = actions or PlaybackState.ACTION_SKIP_TO_NEXT
        s.setPlaybackState(
            PlaybackState.Builder()
                .setActions(actions)
                .setState(
                    if (playing) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED,
                    position,
                    if (playing) 1f else 0f
                )
                .build()
        )
        postNotification(s, title, subtitle, playing, hasNext)
        if (playing != pipPlaying) {
            pipPlaying = playing
            try {
                applyPip()
            } catch (_: Exception) {
            }
        }
    }

    private fun canNotify(): Boolean =
        Build.VERSION.SDK_INT < 33 ||
            ContextCompat.checkSelfPermission(this, "android.permission.POST_NOTIFICATIONS") ==
            PackageManager.PERMISSION_GRANTED

    private fun postNotification(s: MediaSession, title: String, subtitle: String, playing: Boolean, hasNext: Boolean) {
        if (!canNotify()) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Lecture en cours", NotificationManager.IMPORTANCE_LOW)
            )
        }
        ensureReceiver()
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        builder
            .setSmallIcon(if (playing) android.R.drawable.ic_media_play else android.R.drawable.ic_media_pause)
            .setContentTitle(title)
            .setContentText(subtitle)
            .setContentIntent(open)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setShowWhen(false)
            .setOngoing(playing)
            .addAction(mediaAction(android.R.drawable.ic_media_rew, "Reculer", "rewind", 1))
            .addAction(
                if (playing) mediaAction(android.R.drawable.ic_media_pause, "Pause", "pause", 2)
                else mediaAction(android.R.drawable.ic_media_play, "Lecture", "play", 3)
            )
            .addAction(mediaAction(android.R.drawable.ic_media_ff, "Avancer", "forward", 4))
        if (hasNext) builder.addAction(mediaAction(android.R.drawable.ic_media_next, "Épisode suivant", "next", 5))
        builder.setStyle(Notification.MediaStyle().setMediaSession(s.sessionToken).setShowActionsInCompactView(0, 1, 2))
        manager.notify(NOTIFICATION_ID, builder.build())
    }

    private fun clearSession() {
        try {
            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(NOTIFICATION_ID)
        } catch (_: Exception) {
        }
        session?.release()
        session = null
    }

    override fun onDestroy() {
        clearSession()
        if (receiverRegistered) {
            try {
                unregisterReceiver(actionReceiver)
            } catch (_: Exception) {
            }
            receiverRegistered = false
        }
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        pipChannel = MethodChannel(messenger, "choupiflix/pip").also { channel ->
            channel.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "supported" -> result.success(pipSupported())
                        "setAllowed" -> {
                            pipAllowed = call.argument<Boolean>("allowed") ?: false
                            pipRatio = ratioOf(call.argument<Int>("width") ?: 16, call.argument<Int>("height") ?: 9)
                            applyPip()
                            result.success(null)
                        }
                        "enter" -> result.success(enterPip())
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("pip", e.message, null)
                }
            }
        }
        mediaChannel = MethodChannel(messenger, "choupiflix/media").also { channel ->
            channel.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "update" -> {
                            updateSession(
                                call.argument<String>("title") ?: "",
                                call.argument<String>("subtitle") ?: "",
                                call.argument<Boolean>("playing") ?: false,
                                call.argument<Number>("position")?.toLong() ?: 0L,
                                call.argument<Number>("duration")?.toLong() ?: 0L,
                                call.argument<Boolean>("hasNext") ?: false
                            )
                            result.success(null)
                        }
                        "clear" -> {
                            clearSession()
                            result.success(null)
                        }
                        "askNotifications" -> {
                            if (Build.VERSION.SDK_INT >= 33 && !canNotify()) {
                                requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"), 42)
                            }
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("media", e.message, null)
                }
            }
        }
        // Mises à jour : vérifier l'autorisation, puis ouvrir l'installeur du système.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "choupiflix/update").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "canInstall" -> result.success(
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()
                    )
                    "openInstallSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startActivity(
                                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                            )
                        }
                        result.success(null)
                    }
                    "install" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("args", "Chemin manquant", null)
                        } else {
                            val uri = FileProvider.getUriForFile(this, "$packageName.updates", File(path))
                            val intent = Intent(Intent.ACTION_VIEW)
                                .setDataAndType(uri, "application/vnd.android.package-archive")
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("update", e.message, null)
            }
        }
    }
}
