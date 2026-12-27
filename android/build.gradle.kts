import com.android.build.api.dsl.LibraryExtension
import com.android.build.api.variant.LibraryAndroidComponentsExtension

allprojects {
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
        // Scoped JitPack repository required by walletconnect_pay's
        // yttrium-wcpay Android artifact (restricts JitPack resolution solely
        // to that group).
        maven {
            url = uri("https://jitpack.io")
            content {
                includeGroup("com.github.reown-com.yttrium")
            }
        }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// Ensure legacy Android library plugins (e.g. clipboard_watcher, which pins
// compileSdk 33) compile against at least API 36 so checkReleaseAarMetadata
// passes with modern AndroidX transitive dependencies.
subprojects {
    pluginManager.withPlugin("com.android.library") {
        val androidComponents =
            extensions.getByType(LibraryAndroidComponentsExtension::class.java)
        androidComponents.finalizeDsl { extension: LibraryExtension ->
            if ((extension.compileSdk ?: 0) < 36) {
                extension.compileSdk = 36
            }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
