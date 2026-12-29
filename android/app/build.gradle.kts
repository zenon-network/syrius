import java.io.File

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseKeystorePath: String? = System.getenv("SYRIUS_ANDROID_KEYSTORE_PATH")
val releaseKeystorePassword: String? = System.getenv("SYRIUS_ANDROID_KEYSTORE_PASSWORD")
val releaseKeyAlias: String? = System.getenv("SYRIUS_ANDROID_KEY_ALIAS")
val releaseKeyPassword: String? = System.getenv("SYRIUS_ANDROID_KEY_PASSWORD")
val hasReleaseSigning: Boolean = !releaseKeystorePath.isNullOrBlank() &&
    !releaseKeystorePassword.isNullOrBlank() &&
    !releaseKeyAlias.isNullOrBlank() &&
    !releaseKeyPassword.isNullOrBlank()

android {
    namespace = "network.zenon.syrius.mobile"
    compileSdk = 36
    // Flutter 3.47 defaults to NDK 28.2.13676358 (NDK 27+ with 16 KB page alignment).
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "network.zenon.syrius.mobile"
        minSdk = 24
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = File(releaseKeystorePath!!)
                storePassword = releaseKeystorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }

    packaging {
        jniLibs {
            // Preserve 16 KB ELF page alignment required for Android 15+ devices.
            useLegacyPackaging = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    // Required for AppCompat LaunchTheme/NormalTheme used by local_auth on API <= 27.
    implementation("androidx.appcompat:appcompat:1.7.0")
}

flutter {
    source = "../.."
}

gradle.taskGraph.whenReady {
    val isReleaseBuild = allTasks.any { task ->
        task.name.contains("Release", ignoreCase = false) &&
            (task.name.startsWith("assemble") ||
                task.name.startsWith("bundle") ||
                task.name.startsWith("package") ||
                task.name.startsWith("validateSigning"))
    }
    if (isReleaseBuild) {
        val missingEnv = listOf(
            "SYRIUS_ANDROID_KEYSTORE_PATH" to releaseKeystorePath,
            "SYRIUS_ANDROID_KEYSTORE_PASSWORD" to releaseKeystorePassword,
            "SYRIUS_ANDROID_KEY_ALIAS" to releaseKeyAlias,
            "SYRIUS_ANDROID_KEY_PASSWORD" to releaseKeyPassword,
        ).filter { (_, value) -> value.isNullOrBlank() }.map { (key, _) -> key }
        if (missingEnv.isNotEmpty()) {
            throw org.gradle.api.GradleException(
                "Android release signing is not configured. Missing environment " +
                    "variable(s): ${missingEnv.joinToString(", ")}. " +
                    "Release builds do not fall back to the debug keystore."
            )
        }
        val keystoreFile = File(releaseKeystorePath!!)
        if (!keystoreFile.isFile) {
            throw org.gradle.api.GradleException(
                "Android release keystore file not found at " +
                    "SYRIUS_ANDROID_KEYSTORE_PATH=${keystoreFile.path}."
            )
        }
    }
}
