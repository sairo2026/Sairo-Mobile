import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Only the signing workstation has this ignored file. CI never needs a release key.
val signingFile = rootProject.file("key.properties")
val releaseKeys = Properties().apply {
    if (signingFile.isFile) signingFile.inputStream().use { load(it) }
}
val keyFields = listOf("storeFile", "keyAlias", "storePassword", "keyPassword")
val hasReleaseKey = keyFields.all { !releaseKeys.getProperty(it).isNullOrBlank() }
val signingStore = releaseKeys.getProperty("storeFile")?.let { rootProject.file(it) }
val releaseReady = hasReleaseKey && signingStore?.isFile == true &&
    !signingStore?.name.equals("debug.keystore", ignoreCase = true) &&
    !releaseKeys.getProperty("keyAlias").equals("androiddebugkey", ignoreCase = true)

android {
    namespace = "agency.sairo.sairo_mobile"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "agency.sairo.sairo_mobile"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseReady) {
            create("production") {
                storeFile = signingStore
                storePassword = releaseKeys.getProperty("storePassword")
                keyAlias = releaseKeys.getProperty("keyAlias")
                keyPassword = releaseKeys.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-test"
        }
        release {
            if (releaseReady) signingConfig = signingConfigs.getByName("production")
        }
    }
}

// Fail before release packaging instead of producing a debug-signed release.
tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    val ready = releaseReady
    doFirst {
        check(ready) { "Release signing is unavailable. Check android/key.properties and the upload key." }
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
