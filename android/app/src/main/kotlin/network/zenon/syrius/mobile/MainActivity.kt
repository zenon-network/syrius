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
import java.security.MessageDigest

class MainActivity : FlutterFragmentActivity() {
    private val platformChannelName = "network.zenon.syrius.mobile/platform"
    private var privacyScreenEnabled: Boolean = true
    private var secureCaptureProtected: Boolean = false
    private val clipboardHandler = Handler(Looper.getMainLooper())
    private var pendingClipboardClear: Runnable? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Enable screenshot and app-switcher privacy protection by default.
        updateSecureWindowFlag()
    }

    override fun onDestroy() {
        pendingClipboardClear?.let { clipboardHandler.removeCallbacks(it) }
        pendingClipboardClear = null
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

        pendingClipboardClear?.let { clipboardHandler.removeCallbacks(it) }
        val expectedDigest = sha256(text)
        val clearRunnable = Runnable {
            try {
                val currentText = clipboard.primaryClip
                    ?.takeIf { it.itemCount > 0 }
                    ?.getItemAt(0)
                    ?.text
                    ?.toString()
                if (currentText != null && sha256(currentText).contentEquals(expectedDigest)) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        clipboard.clearPrimaryClip()
                    } else {
                        clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
                    }
                }
            } catch (_: Exception) {
                // Best-effort auto-clear; Android 10+ may restrict background clipboard reads.
            } finally {
                pendingClipboardClear = null
            }
        }
        pendingClipboardClear = clearRunnable
        clipboardHandler.postDelayed(clearRunnable, ttlSeconds.toLong() * 1000L)
    }

    private fun sha256(input: String): ByteArray {
        return MessageDigest.getInstance("SHA-256").digest(input.toByteArray(Charsets.UTF_8))
    }
}
