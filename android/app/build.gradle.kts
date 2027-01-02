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

val unsignedRelease = providers.gradleProperty("sairoUnsignedRelease").orNull == "true"

android {
    namespace = "agency.sairo.sairo_mobile"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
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

    // production: 스토어용. 운영 웹 주소가 코드에 고정된다.
    // internal: 시험용. 앱 ID와 이름이 달라 정식 앱과 함께 설치되고 운영 주소를 거부한다.
    flavorDimensions += "channel"
    productFlavors {
        create("production") {
            dimension = "channel"
            manifestPlaceholders["appLabel"] = "사이로"
            if (releaseReady) signingConfig = signingConfigs.getByName("production")
        }
        create("internal") {
            dimension = "channel"
            applicationIdSuffix = ".internal"
            versionNameSuffix = "-internal"
            manifestPlaceholders["appLabel"] = "사이로 시험"
            // 릴리스 형태의 시험 설치본에는 기기마다 생기는 디버그 서명만 쓴다. 스토어에 올릴 수 없다.
            if (!unsignedRelease) signingConfig = signingConfigs.getByName("debug")
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-test"
        }
    }
}

// Fail before release packaging instead of producing a debug-signed release.
// CI may pass -PsairoUnsignedRelease=true to compile an unsigned bundle that no store accepts.
tasks.matching { it.name == "preProductionReleaseBuild" }.configureEach {
    val ready = releaseReady || unsignedRelease
    doFirst {
        check(ready) { "Release signing is unavailable. Check android/key.properties and the upload key." }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("androidx.core:core:1.16.0")
    implementation("androidx.webkit:webkit:1.15.0")
}

flutter {
    source = "../.."
}
