package network.zenon.syrius.mobile

import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private val platformChannelName = "network.zenon.syrius.mobile/platform"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Enable screenshot and app-switcher privacy protection by default.
        setSecureWindowFlag(true)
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
                        setSecureWindowFlag(enabled)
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

    private fun setSecureWindowFlag(enabled: Boolean) {
        if (enabled) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }
}
