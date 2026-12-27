allprojects {
    repositories {
        google()
        // Google's Maven Central mirror avoids HTTP 429 rate limits from
        // repo.maven.apache.org on shared CI runners while keeping
        // mavenCentral() as fallback.
        maven {
            url = uri("https://maven-central.storage-download.googleapis.com/maven2")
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
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
