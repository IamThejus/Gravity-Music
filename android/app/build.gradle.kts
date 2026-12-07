import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ── Release signing ──────────────────────────────────────────────────────────
// Release builds are signed with a STABLE, dedicated keystore so the app's
// signature (and therefore its Google-OAuth SHA-1) is identical on every
// machine and in CI. Register that one keystore's SHA-1 in the Google Cloud
// Android OAuth client ONCE and Google sign-in works everywhere, forever —
// unlike the debug keystore, which is generated per-machine (a different SHA-1
// on your laptop vs each CI runner, which is why CI builds couldn't sign in).
//
// The keystore + passwords are provided via android/key.properties (gitignored;
// written locally and by CI from encrypted secrets — never committed). When the
// file is ABSENT (e.g. a fork with no secrets), we fall back to the debug key so
// the app still builds — Google sign-in just won't work on that unregistered
// signature, which is expected.
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKeystore = keystorePropertiesFile.exists()
val keystoreProperties = Properties().apply {
    if (hasReleaseKeystore) load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.iamthejus.gravitymusic"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.iamthejus.gravitymusic"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                // storeFile is resolved relative to android/app/.
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
            }
        }
    }

    buildTypes {
        debug {
            // Opt-in side-by-side install: `$env:GM_SIDE_BY_SIDE='1'; flutter run`
            // installs the debug build as com.iamthejus.gravitymusic.debug, next
            // to a release-signed install instead of failing with
            // INSTALL_FAILED_UPDATE_INCOMPATIBLE (which would force an uninstall
            // that wipes the user's library). Off by default because Google
            // sign-in is registered for the real package name only.
            if (providers.environmentVariable("GM_SIDE_BY_SIDE").orNull == "1") {
                applicationIdSuffix = ".debug"
            }
        }
        release {
            // Stable release key when configured; debug fallback otherwise
            // (keeps the app buildable for contributors without the keystore).
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

// `android { kotlinOptions {} }` is an error from Kotlin Gradle Plugin 2.2 on.
kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // FileProvider (androidx.core.content.FileProvider) — used by the in-app
    // updater to hand the downloaded APK to the package installer.
    implementation("androidx.core:core-ktx:1.13.1")
}
