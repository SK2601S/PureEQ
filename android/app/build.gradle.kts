import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.pureeq.pure_eq"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.pureeq.skeq"
        // DynamicsProcessing (the system-wide equalizer) needs Android 9.
        minSdk = 28
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Release signing: android/key.properties (never committed) or, in CI,
    // the SKEQ_KEYSTORE_* environment variables. Every release must use the
    // same key, or phones refuse to install it as an update.
    val keyProps = Properties().apply {
        val f = rootProject.file("key.properties")
        if (f.exists()) f.inputStream().use { load(it) }
    }
    fun key(name: String, env: String): String? =
        keyProps.getProperty(name) ?: System.getenv(env)
    val storePath = key("storeFile", "SKEQ_KEYSTORE_FILE")

    signingConfigs {
        if (storePath != null) {
            create("release") {
                storeFile = file(storePath)
                storePassword = key("storePassword", "SKEQ_KEYSTORE_PASSWORD")
                keyAlias = key("keyAlias", "SKEQ_KEY_ALIAS")
                keyPassword = key("keyPassword", "SKEQ_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            // Without a release key (local test builds) fall back to the
            // debug key so `flutter build apk` still works.
            signingConfig = signingConfigs.findByName("release")
                ?: signingConfigs.getByName("debug")
        }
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
