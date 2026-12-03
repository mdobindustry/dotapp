package com.mdobindustry.remote.mdob_remote_native

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat

/**
 * Visible foreground service that must be running while the screen is captured
 * (foregroundServiceType="mediaProjection"). The persistent notification tells the
 * owner who is viewing the screen and offers an immediate Stop action.
 *
 * Android 14+: start this only AFTER the user accepted the system capture dialog.
 */
class ScreenCaptureService : Service() {
    companion object {
        const val CHANNEL_ID = "mdob_remote_session"
        const val NOTIFICATION_ID = 7201
        const val EXTRA_PEER = "peer"
        const val ACTION_STOP = "com.mdobindustry.remote.STOP_SESSION"

        fun start(context: Context, peer: String) {
            val i = Intent(context, ScreenCaptureService::class.java).putExtra(EXTRA_PEER, peer)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(i) else context.startService(i)
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, ScreenCaptureService::class.java))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            SessionBridge.emergencyStop()
            stopSelf()
            return START_NOT_STICKY
        }
        val peer = intent?.getStringExtra(EXTRA_PEER) ?: SessionBridge.peerName
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, getString(R.string.mdob_capture_channel), NotificationManager.IMPORTANCE_LOW),
            )
        }
        val launch = packageManager.getLaunchIntentForPackage(packageName)
        val openPi = PendingIntent.getActivity(this, 0, launch, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val stopPi = PendingIntent.getService(
            this, 1,
            Intent(this, ScreenCaptureService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val n: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.presence_video_online)
            .setContentTitle(getString(R.string.mdob_capture_title, peer))
            .setContentText(getString(R.string.mdob_capture_text))
            .setOngoing(true)
            .setContentIntent(openPi)
            .addAction(0, getString(R.string.mdob_stop), stopPi)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .build()
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION else 0
        ServiceCompat.startForeground(this, NOTIFICATION_ID, n, type)
        return START_NOT_STICKY
    }
}
