package com.mdobindustry.remote.mdob_remote_native

import android.annotation.SuppressLint
import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.InstallSourceInfo
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.MediaStore
import android.provider.Settings
import android.util.DisplayMetrics
import android.view.WindowManager
import java.io.File

/** Android implementation of the remote-device (host) features. */
class RemoteHost(private val context: Context) : RemoteHostApi {
    private val main = Handler(Looper.getMainLooper())

    private fun isAccessibilityEnabled(): Boolean {
        val expected = ComponentName(context, MdobAccessibilityService::class.java).flattenToString()
        val enabled = Settings.Secure.getString(context.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
        return enabled.split(':').any { it.equals(expected, ignoreCase = true) }
    }

    private fun isNotificationAccessEnabled(): Boolean {
        val flat = Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners") ?: return false
        val expected = ComponentName(context, NotificationRelayService::class.java).flattenToString()
        return flat.split(':').any { it.equals(expected, ignoreCase = true) }
    }

    /** Android 13+ blocks accessibility for apps not installed by an app store ("restricted settings"). */
    private fun installedFromStore(): Boolean = try {
        val installer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val info: InstallSourceInfo = context.packageManager.getInstallSourceInfo(context.packageName)
            info.installingPackageName
        } else {
            @Suppress("DEPRECATION")
            context.packageManager.getInstallerPackageName(context.packageName)
        }
        installer in setOf("com.android.vending", "com.sec.android.app.samsungapps", "com.huawei.appmarket")
    } catch (_: Exception) {
        false
    }

    override fun getPermissionStatus(): PermissionStatus {
        val pm = context.getSystemService(PowerManager::class.java)
        return PermissionStatus(
            accessibilityEnabled = isAccessibilityEnabled() && MdobAccessibilityService.instance != null,
            notificationAccessEnabled = isNotificationAccessEnabled(),
            batteryOptimizationIgnored = pm.isIgnoringBatteryOptimizations(context.packageName),
            restrictedSettingsMayApply = Build.VERSION.SDK_INT >= 33 && !installedFromStore(),
            remoteInputSupported = true,
            sdkInt = Build.VERSION.SDK_INT.toLong(),
        )
    }

    private fun open(intent: Intent) {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
    }

    override fun openAccessibilitySettings() = open(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))

    override fun openNotificationAccessSettings() = open(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))

    override fun openAppInfo() = open(
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + context.packageName)),
    )

    @SuppressLint("BatteryLife")
    override fun requestIgnoreBatteryOptimizations() = open(
        Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:" + context.packageName)),
    )

    override fun startCaptureService(peerName: String) {
        SessionBridge.peerName = peerName
        ScreenCaptureService.start(context, peerName)
    }

    override fun stopCaptureService() = ScreenCaptureService.stop(context)

    override fun showSessionOverlay(peerName: String) {
        SessionBridge.peerName = peerName
        SessionBridge.sessionActive = true
        main.post { MdobAccessibilityService.instance?.showOverlay(peerName) }
    }

    override fun hideSessionOverlay() {
        SessionBridge.sessionActive = false
        SessionBridge.forwardNotifications = false
        main.post { MdobAccessibilityService.instance?.hideOverlay() }
    }

    override fun performInput(command: InputCommand): Boolean {
        val svc = MdobAccessibilityService.instance ?: return false
        return svc.perform(command)
    }

    override fun listLaunchableApps(): List<AppEntry> {
        val pm = context.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return pm.queryIntentActivities(intent, 0)
            .map { AppEntry(packageName = it.activityInfo.packageName, label = it.loadLabel(pm).toString()) }
            .filter { it.packageName != context.packageName }
            .distinctBy { it.packageName }
            .sortedBy { it.label.lowercase() }
    }

    override fun getDeviceStatus(): DeviceStatus {
        val battery = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val status = battery?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val cm = context.getSystemService(ConnectivityManager::class.java)
        val caps = cm.getNetworkCapabilities(cm.activeNetwork)
        val network = when {
            caps == null -> "none"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
            else -> "unknown"
        }
        val wm = context.getSystemService(WindowManager::class.java)
        val (w, h) = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            wm.maximumWindowMetrics.bounds.let { it.width() to it.height() }
        } else {
            val dm = DisplayMetrics()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealMetrics(dm)
            dm.widthPixels to dm.heightPixels
        }
        return DeviceStatus(
            batteryLevel = if (level >= 0) (level * 100L / scale) else -1L,
            charging = status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL,
            network = network,
            screenWidth = w.toLong(),
            screenHeight = h.toLong(),
        )
    }

    override fun setNotificationForwarding(enabled: Boolean) {
        SessionBridge.forwardNotifications = enabled
    }

    override fun saveToDownloads(tempPath: String, fileName: String, mimeType: String): String {
        val src = File(tempPath)
        val safeName = fileName.replace(Regex("[\\\\/:*?\"<>|]"), "_").take(120).ifBlank { "file" }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, safeName)
                put(MediaStore.Downloads.MIME_TYPE, mimeType.ifBlank { "application/octet-stream" })
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/MDOB Remote Access")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = context.contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("cannot create download entry")
            resolver.openOutputStream(uri)!!.use { out -> src.inputStream().use { it.copyTo(out) } }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            src.delete()
            return "Downloads/MDOB Remote Access/$safeName"
        }
        // Android 8-9: app-specific external Downloads folder (no storage permission needed).
        val dir = File(context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "MDOB Remote Access").apply { mkdirs() }
        val dest = File(dir, safeName)
        src.copyTo(dest, overwrite = true)
        src.delete()
        return dest.absolutePath
    }

    @Suppress("unused")
    private fun isDebuggable() = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
}
