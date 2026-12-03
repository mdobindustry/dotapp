package com.mdobindustry.remote.mdob_remote_native

import android.os.Handler
import android.os.Looper
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/**
 * Process-wide state shared by the plugin and the Android services.
 * Remote input is accepted ONLY while [sessionActive] is true, i.e. after the
 * owner approved a session and the visible overlay is on screen.
 */
object SessionBridge {
    @Volatile var events: RemoteHostEvents? = null
    @Volatile var sessionActive: Boolean = false
    @Volatile var forwardNotifications: Boolean = false
    @Volatile var peerName: String = ""

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val main = Handler(Looper.getMainLooper())

    fun emergencyStop() {
        sessionActive = false
        main.post { MdobAccessibilityService.instance?.hideOverlay() }
        scope.launch { runCatching { events?.onEmergencyStop() } }
    }

    fun notification(info: NotificationInfo) {
        if (!sessionActive || !forwardNotifications) return
        scope.launch { runCatching { events?.onNotification(info) } }
    }
}
