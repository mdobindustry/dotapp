package com.mdobindustry.remote.mdob_remote_native

import android.app.Notification
import android.content.pm.PackageManager
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * Forwards notifications to the controller ONLY while a session is active AND the
 * owner switched sharing on. Nothing is stored. Ongoing/foreground notifications
 * (including our own) are skipped. Android 15+ already redacts sensitive content
 * such as one-time passwords for listeners like this one.
 */
class NotificationRelayService : NotificationListenerService() {
    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (!SessionBridge.sessionActive || !SessionBridge.forwardNotifications) return
        if (sbn.packageName == packageName || sbn.isOngoing) return
        val extras = sbn.notification.extras
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val text = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString().orEmpty()
        if (title.isEmpty() && text.isEmpty()) return
        val appName = try {
            val ai = packageManager.getApplicationInfo(sbn.packageName, 0)
            packageManager.getApplicationLabel(ai).toString()
        } catch (_: PackageManager.NameNotFoundException) {
            sbn.packageName
        }
        SessionBridge.notification(
            NotificationInfo(appName = appName, title = title.take(200), text = text.take(500), postedAt = sbn.postTime),
        )
    }
}
