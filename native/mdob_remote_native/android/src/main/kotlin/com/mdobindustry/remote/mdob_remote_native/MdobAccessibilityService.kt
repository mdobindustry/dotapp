package com.mdobindustry.remote.mdob_remote_native

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.Intent
import android.graphics.Color
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.util.DisplayMetrics
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/**
 * Applies remote input sent by an approved controller.
 *
 * Safety rules enforced here (not only in Flutter):
 *  - Every command is ignored unless [SessionBridge.sessionActive] is true.
 *  - While active, a red border and an "End session" button are drawn above all
 *    apps (TYPE_ACCESSIBILITY_OVERLAY), so a session can never be hidden.
 *  - The service never reads screen content for collection; it only locates the
 *    focused input field to type into.
 */
class MdobAccessibilityService : AccessibilityService() {
    companion object {
        @Volatile var instance: MdobAccessibilityService? = null
            private set
    }

    private var overlay: View? = null

    override fun onServiceConnected() {
        instance = this
    }

    override fun onDestroy() {
        hideOverlay()
        instance = null
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) { /* not used */ }

    override fun onInterrupt() { /* not used */ }

    // ---------- coordinates ----------

    private fun screenSize(): Pair<Int, Int> {
        val wm = getSystemService(WindowManager::class.java)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val b = wm.maximumWindowMetrics.bounds
            b.width() to b.height()
        } else {
            val dm = DisplayMetrics()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealMetrics(dm)
            dm.widthPixels to dm.heightPixels
        }
    }

    private fun toPx(nx: Double, ny: Double): Pair<Float, Float> {
        val (w, h) = screenSize()
        val x = (nx.coerceIn(0.0, 1.0) * (w - 1)).toFloat()
        val y = (ny.coerceIn(0.0, 1.0) * (h - 1)).toFloat()
        return x to y
    }

    // ---------- commands ----------

    fun perform(cmd: InputCommand): Boolean {
        if (!SessionBridge.sessionActive) return false
        return when (cmd.type) {
            "tap" -> stroke(cmd.x, cmd.y, cmd.x, cmd.y, 60)
            "long_press" -> stroke(cmd.x, cmd.y, cmd.x, cmd.y, 700)
            "swipe" -> stroke(cmd.x, cmd.y, cmd.x2, cmd.y2, (cmd.durationMs ?: 300).toInt().coerceIn(50, 3000))
            "global" -> global(cmd.action)
            "text" -> typeText(cmd.text ?: "", cmd.action ?: "append")
            "launch" -> launch(cmd.packageName)
            else -> false
        }
    }

    private fun stroke(x1: Double?, y1: Double?, x2: Double?, y2: Double?, durationMs: Int): Boolean {
        if (x1 == null || y1 == null || x2 == null || y2 == null) return false
        val (ax, ay) = toPx(x1, y1)
        val (bx, by) = toPx(x2, y2)
        val path = Path().apply {
            moveTo(ax, ay)
            lineTo(bx, by)
        }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, durationMs.toLong()))
            .build()
        return dispatchGesture(gesture, null, null)
    }

    private fun global(action: String?): Boolean {
        val a = when (action) {
            "back" -> GLOBAL_ACTION_BACK
            "home" -> GLOBAL_ACTION_HOME
            "recents" -> GLOBAL_ACTION_RECENTS
            "notifications" -> GLOBAL_ACTION_NOTIFICATIONS
            "quick_settings" -> GLOBAL_ACTION_QUICK_SETTINGS
            "lock" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) GLOBAL_ACTION_LOCK_SCREEN else return false
            else -> return false
        }
        return performGlobalAction(a)
    }

    private fun typeText(text: String, mode: String): Boolean {
        val node = rootInActiveWindow?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return false
        if (!node.isEditable) return false
        if (mode == "enter") {
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                node.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)
            } else {
                false
            }
        }
        val current = if (node.isShowingHintText) "" else node.text?.toString().orEmpty()
        val next = when (mode) {
            "replace" -> text
            "backspace" -> current.dropLast(1)
            else -> current + text
        }
        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, next)
        }
        return node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
    }

    private fun launch(pkg: String?): Boolean {
        if (pkg.isNullOrBlank()) return false
        val intent = packageManager.getLaunchIntentForPackage(pkg) ?: return false
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
        return try {
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    // ---------- always-visible session overlay ----------

    private var barView: View? = null

    fun showOverlay(peer: String) {
        if (overlay != null) return
        val wm = getSystemService(WindowManager::class.java)
        val density = resources.displayMetrics.density
        val red = Color.parseColor("#FF3B4D")

        // 1) Full-screen red border. Not touchable, so it never blocks the user.
        val border = View(this).apply {
            background = GradientDrawable().apply {
                setStroke((4 * density).toInt(), red)
                setColor(Color.TRANSPARENT)
            }
        }
        val borderParams = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        )

        // 2) Small banner with the emergency "End session" button.
        val bar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            val pad = (8 * density).toInt()
            setPadding(pad * 2, pad, pad, pad)
            background = GradientDrawable().apply {
                cornerRadius = 24 * density
                setColor(Color.parseColor("#E6FF3B4D"))
            }
            addView(TextView(context).apply {
                text = getString(R.string.mdob_overlay_banner, peer)
                setTextColor(Color.WHITE)
                textSize = 13f
            })
            addView(
                Button(context).apply {
                    text = getString(R.string.mdob_overlay_end)
                    setTextColor(red)
                    background = GradientDrawable().apply {
                        cornerRadius = 18 * density
                        setColor(Color.WHITE)
                    }
                    minHeight = (36 * density).toInt()
                    setOnClickListener { SessionBridge.emergencyStop() }
                },
                LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply { marginStart = (12 * density).toInt() },
            )
        }
        val barParams = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            y = (36 * density).toInt()
        }
        wm.addView(border, borderParams)
        wm.addView(bar, barParams)
        overlay = border
        barView = bar
    }

    fun hideOverlay() {
        val wm = getSystemService(WindowManager::class.java)
        overlay?.let { runCatching { wm.removeView(it) } }
        barView?.let { runCatching { wm.removeView(it) } }
        overlay = null
        barView = null
    }
}
