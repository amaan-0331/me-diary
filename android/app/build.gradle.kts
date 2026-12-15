plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.amaan.diary"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Permanent: Android, Google sign-in and the stores know the app by it.
        applicationId = "dev.amaan.diary"
        minSdk = 34
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Releases are signed with Me's own key, which the release workflow
    // (.github/workflows/release.yml) restores from a GitHub secret and points
    // to with ME_KEYSTORE. Without it, a local build falls back to this
    // machine's debug key: fine to run, but it won't install over a release.
    val releaseKey = System.getenv("ME_KEYSTORE")?.let(::file)?.takeIf { it.exists() }
    signingConfigs {
        if (releaseKey != null) {
            create("release") {
                storeFile = releaseKey
                storePassword = System.getenv("ME_KEYSTORE_PASSWORD") ?: "android"
                keyAlias = System.getenv("ME_KEY_ALIAS") ?: "androiddebugkey"
                keyPassword = System.getenv("ME_KEY_PASSWORD") ?: "android"
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (releaseKey != null) "release" else "debug")
        }
    }

    // LiteRT (Ai.kt, Talk.kt) for ARM phones only: its x86_64 libraries are 8 MB and more, for emulators and
    // Chromebooks, where the AI simply says it isn't available. Talk it through is 64-bit only, so
    // 32-bit phones don't need its GPU library either.
    packaging {
        jniLibs {
            excludes += "lib/x86_64/libLiteRt.so"
            excludes += "lib/x86_64/liblitertlm_jni.so"
            excludes += "lib/x86_64/libLiteRtClGlAccelerator.so"
            excludes += "lib/armeabi-v7a/libLiteRtClGlAccelerator.so"
        }
    }
}

// Releases are 64-bit ARM only (release.yml builds with --target-platform android-arm64). Without
// this, plugins' 32-bit and x86_64 libraries still come along, and a 32-bit phone would install an
// app with no Flutter engine for it. Debug builds keep them, for x86_64 emulators.
androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.excludes.addAll(listOf("lib/armeabi-v7a/**", "lib/x86/**", "lib/x86_64/**"))
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // The Google Drive backup (DriveBackup.kt): Google's sign-in, and background runs.
    implementation("com.google.android.gms:play-services-auth:22.0.0")
    implementation("androidx.work:work-runtime:2.10.0")
    // AI on this phone (Ai.kt): runs the feelings model on the CPU.
    implementation("com.google.ai.edge.litert:litert:2.4.1")
    // Talk it through (Talk.kt): runs the chat model you chose.
    implementation("com.google.ai.edge.litertlm:litertlm-android:0.20.1")
}
