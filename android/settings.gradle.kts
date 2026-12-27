pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        // Google's Maven Central mirror avoids HTTP 429 rate limits from
        // repo.maven.apache.org on shared CI runners while keeping
        // mavenCentral() as fallback.
        maven {
            url = uri("https://maven-central.storage-download.googleapis.com/maven2")
            // Allow Gradle 9.3+ to fall back to mavenCentral() if the mirror is
            // temporarily unreachable or disabled due to HTTP 5xx responses.
            allowInsecureContinueWhenDisabled.set(true)
        }
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.1.0" apply false
    id("org.jetbrains.kotlin.android") version "2.4.0" apply false
}

include(":app")
