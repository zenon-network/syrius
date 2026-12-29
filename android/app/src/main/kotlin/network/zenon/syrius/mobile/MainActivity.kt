package network.zenon.syrius.mobile

import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

class MainActivity : FlutterFragmentActivity() {
    private val platformChannelName = "network.zenon.syrius.mobile/platform"
    private var privacyScreenEnabled: Boolean = true
    private var secureCaptureProtected: Boolean = false
    private val clipboardHandler = Handler(Looper.getMainLooper())
    private var pendingClipboardClear: Runnable? = null
    private var pendingClipboardClearHash: ByteArray? = null
    private var pendingClipboardClearDeadlineMs: Long = 0L

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Enable screenshot and app-switcher privacy protection by default.
        updateSecureWindowFlag()
    }

    override fun onResume() {
        super.onResume()
        recheckPendingClipboardClear()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            recheckPendingClipboardClear()
        }
    }

    override fun onDestroy() {
        clearPendingClipboardState()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            platformChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setPrivacyScreenEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    runOnUiThread {
                        privacyScreenEnabled = enabled
                        updateSecureWindowFlag()
                        result.success(null)
                    }
                }
                "setSecureCaptureProtection" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        secureCaptureProtected = enabled
                        updateSecureWindowFlag()
                        result.success(null)
                    }
                }
                "copySensitiveToClipboard" -> {
                    val text = call.argument<String>("text")
                    if (text == null) {
                        result.error("INVALID_ARGS", "Missing text argument", null)
                        return@setMethodCallHandler
                    }
                    val rawTtl = call.argument<Int>("ttlSeconds") ?: 120
                    val ttlSeconds = if (rawTtl > 0) rawTtl else 120
                    runOnUiThread {
                        copySensitiveText(text, ttlSeconds)
                        result.success(null)
                    }
                }
                "excludeFromBackup" -> {
                    // Handled declaratively via android:allowBackup="false" and
                    // android:dataExtractionRules on Android.
                    result.success(null)
                }
                "isDeviceCompromised" -> {
                    result.success(isDeviceRooted())
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun updateSecureWindowFlag() {
        val shouldProtect = privacyScreenEnabled || secureCaptureProtected
        if (shouldProtect) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    private fun copySensitiveText(text: String, ttlSeconds: Int) {
        val clipData = ClipData.newPlainText("sensitive", text)
        val extras = PersistableBundle().apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
            } else {
                putBoolean("android.content.extra.IS_SENSITIVE", true)
            }
        }
        clipData.description.extras = extras

        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        clipboard.setPrimaryClip(clipData)

        val ttlMs = ttlSeconds.toLong() * 1000L
        pendingClipboardClearHash = sha256(text)
        pendingClipboardClearDeadlineMs = System.currentTimeMillis() + ttlMs
        schedulePendingClipboardClear(ttlMs)
    }

    private fun schedulePendingClipboardClear(delayMs: Long) {
        pendingClipboardClear?.let { clipboardHandler.removeCallbacks(it) }
        val clearRunnable = Runnable {
            pendingClipboardClear = null
            attemptPendingClipboardClear()
        }
        pendingClipboardClear = clearRunnable
        clipboardHandler.postDelayed(clearRunnable, delayMs.coerceAtLeast(0L))
    }

    private fun recheckPendingClipboardClear() {
        if (pendingClipboardClearHash == null) {
            return
        }
        val remainingMs = pendingClipboardClearDeadlineMs - System.currentTimeMillis()
        if (remainingMs <= 0L) {
            pendingClipboardClear?.let { clipboardHandler.removeCallbacks(it) }
            pendingClipboardClear = null
            attemptPendingClipboardClear()
        } else {
            schedulePendingClipboardClear(remainingMs)
        }
    }

    private fun attemptPendingClipboardClear() {
        val expectedDigest = pendingClipboardClearHash ?: return
        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        try {
            val primaryClip = clipboard.primaryClip
            if (primaryClip == null || primaryClip.itemCount == 0) {
                // Android 10+ may return null/empty primaryClip while unfocused;
                // keep the pending hash & deadline so onResume/onWindowFocusChanged
                // re-checks once the activity returns to the foreground.
                if (hasWindowFocus()) {
                    clearPendingClipboardState()
                }
                return
            }
            val currentText = primaryClip.getItemAt(0)?.text?.toString()
            if (currentText != null && sha256(currentText).contentEquals(expectedDigest)) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    clipboard.clearPrimaryClip()
                } else {
                    clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
                }
                clearPendingClipboardState()
            } else if (hasWindowFocus()) {
                clearPendingClipboardState()
            }
        } catch (_: Exception) {
            // Keep pending state when unfocused so foreground resume retries.
            if (hasWindowFocus()) {
                clearPendingClipboardState()
            }
        }
    }

    private fun clearPendingClipboardState() {
        pendingClipboardClear?.let { clipboardHandler.removeCallbacks(it) }
        pendingClipboardClear = null
        pendingClipboardClearHash = null
        pendingClipboardClearDeadlineMs = 0L
    }

    private fun sha256(input: String): ByteArray {
        return MessageDigest.getInstance("SHA-256").digest(input.toByteArray(Charsets.UTF_8))
    }

    private fun isDeviceRooted(): Boolean {
        val tags = Build.TAGS
        if (tags != null && tags.contains("test-keys")) {
            return true
        }
        val rootPaths = arrayOf(
            "/system/app/Superuser.apk",
            "/sbin/su",
            "/system/bin/su",
            "/system/xbin/su",
            "/data/local/xbin/su",
            "/data/local/bin/su",
            "/system/sd/xbin/su",
            "/system/bin/failsafe/su",
            "/data/local/su",
            "/su/bin/su",
            "/sbin/.magisk",
        )
        return rootPaths.any { path ->
            try {
                File(path).exists()
            } catch (_: SecurityException) {
                false
            }
        }
    }
}
