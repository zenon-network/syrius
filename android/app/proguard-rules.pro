# Flutter wrapper & MainActivity platform channel
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class network.zenon.syrius.mobile.** { *; }

# Flutter's Play Store deferred-components embedding optionally references Play
# Core classes that are not bundled when deferred components are unused.
-dontwarn com.google.android.play.core.**

# Keep native methods (JNI / Dart FFI bridges)
-keepclasseswithmembernames class * {
    native <methods>;
}

# flutter_secure_storage & Tink / Android Keystore crypto primitives
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class com.google.crypto.tink.** { *; }
-dontwarn com.google.crypto.tink.**

# local_auth / AndroidX BiometricPrompt
-keep class io.flutter.plugins.localauth.** { *; }
-keep class androidx.biometric.** { *; }

# mobile_scanner / CameraX / ML Kit barcode scanning
-keep class dev.steenbakker.mobile_scanner.** { *; }
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.vision.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.gms.**

# flutter_local_notifications / Gson / scheduled notification metadata
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keep class com.google.gson.** { *; }
-keepattributes Signature
-keepattributes *Annotation*
-keepattributes EnclosingMethod
-keepattributes InnerClasses

# share_plus / file_selector / url_launcher / path_provider
-keep class dev.fluttercommunity.plus.share.** { *; }
-keep class dev.flutter.packages.file_selector_android.** { *; }
-keep class io.flutter.plugins.urllauncher.** { *; }
-keep class io.flutter.plugins.pathprovider.** { *; }

# sqlite3_flutter_libs / FFI native library loading
-keep class eu.simonbinder.sqlite3_flutter_libs.** { *; }

# Suppress optional JVM-only annotations referenced by transitive deps
-dontwarn javax.annotation.**
-dontwarn org.codehaus.mojo.animal_sniffer.**
-dontwarn java.lang.invoke.StringConcatFactory
