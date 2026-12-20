import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ---------------------------------------------------------------------------
// Release signing credentials — loaded from android/key.properties, which is
// Git-ignored and never committed. Expected content (created locally):
//   storeFile=D:/Boriif_Signing/boriif-upload-key.jks   (absolute path, or
//                                                            relative to android/)
//   storePassword=...
//   keyAlias=boriif-upload
//   keyPassword=...
// A path with backslashes must escape them ("D:\\Boriif_Signing\\...") or use
// forward slashes as above. Release builds REQUIRE all four properties plus a
// resolvable keystore: when anything is missing the release build fails with
// an actionable error instead of silently signing with the debug key. Debug
// builds keep the standard debug signing configuration.
// ---------------------------------------------------------------------------
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        load(FileInputStream(keystorePropertiesFile))
    }
}

android {
    namespace = "com.boriiftech.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Required by flutter_local_notifications (java.time / desugared APIs).
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.boriiftech.app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // Read the four required signing values; a missing or blank entry is
            // a hard release-build error — never a silent debug-key fallback.
            val storeFilePath = (keystoreProperties["storeFile"] as? String)?.trim().orEmpty()
            val storePassword = (keystoreProperties["storePassword"] as? String).orEmpty()
            val keyAlias = (keystoreProperties["keyAlias"] as? String).orEmpty()
            val keyPassword = (keystoreProperties["keyPassword"] as? String).orEmpty()

            // Project.file() resolves absolute paths as-is and anchors relative
            // paths at the Android project root (android/). Resolve only when a
            // path was supplied — Project.file('') throws immediately.
            val storeFile = storeFilePath.takeIf { it.isNotEmpty() }?.let { rootProject.file(it) }

            val missing = mutableListOf<String>()
            if (storeFilePath.isEmpty()) missing.add("storeFile")
            if (storePassword.isEmpty()) missing.add("storePassword")
            if (keyAlias.isEmpty()) missing.add("keyAlias")
            if (keyPassword.isEmpty()) missing.add("keyPassword")
            if (storeFilePath.isNotEmpty() && (storeFile == null || !storeFile.exists())) {
                missing.add("keystore not found at '$storeFilePath' (resolved: ${storeFile?.absolutePath ?: "-"})")
            }

            // Fail only release-oriented invocations so debug builds and plain
            // Gradle configuration (e.g. :app:tasks, assembleDebug) keep working
            // while key.properties is still absent.
            val releaseRequested = gradle.startParameter.taskNames.any { task ->
                task.contains("Release", ignoreCase = true) ||
                    task.equals("build", ignoreCase = true)
            }

            if (missing.isNotEmpty()) {
                if (releaseRequested) {
                    throw org.gradle.api.GradleException(
                        "Release signing is incomplete: ${missing.joinToString(", ")}.\n" +
                            "Action: create android/key.properties containing\n" +
                            "  storeFile=D:/Boriif_Signing/boriif-upload-key.jks  (absolute, or relative to android/)\n" +
                            "  storePassword=<keystore password>\n" +
                            "  keyAlias=boriif-upload\n" +
                            "  keyPassword=<key password>\n" +
                            "and ensure the keystore exists at that path, then rebuild.",
                    )
                }
                // No release task requested: leave release unsigned for now; any
                // later release invocation hits the actionable error above.
                return@release
            }

            signingConfig = signingConfigs.create("release") {
                this.storeFile = requireNotNull(storeFile) { "storeFile must be resolved" }
                this.storePassword = storePassword
                this.keyAlias = keyAlias
                this.keyPassword = keyPassword
            }

            // R8 shrinking (Flutter's release default) with the app-level rules
            // attached, so the reflective WorkManager/Room classes required by
            // Google Mobile Ads survive optimization at process startup.
            isMinifyEnabled = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}

// Automatically apply Google Services plugin when google-services.json is present
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}
