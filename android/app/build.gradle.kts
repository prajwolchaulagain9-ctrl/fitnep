import java.util.Properties

plugins {
    id("com.android.application")
    id("com.google.gms.google-services") apply false
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Omit native Firebase configuration when running the in-memory tests.
val fakeTests = providers.gradleProperty("FITNEP_FAKE_TESTS").orNull == "true"
if (!fakeTests) {
    apply(plugin = "com.google.gms.google-services")
}
val releaseKeyFile = rootProject.file("key.properties")

android {
    namespace = "com.fitnep.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.fitnep.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseKeyFile.isFile) {
            val keys = Properties().apply { releaseKeyFile.inputStream().use { load(it) } }
            fun requiredKey(name: String) = requireNotNull(keys.getProperty(name)?.takeIf { it.isNotBlank() }) {
                "Missing $name in android/key.properties"
            }
            create("release") {
                storeFile = rootProject.file(requiredKey("storeFile"))
                storePassword = requiredKey("storePassword")
                keyAlias = requiredKey("keyAlias")
                keyPassword = requiredKey("keyPassword")
            }
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }
    if (fakeTests) {
        sourceSets.getByName("debug").manifest.srcFile("src/fakeTest/AndroidManifest.xml")
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("androidx.health.connect:connect-client:1.1.0")
    // connect-client uses coroutines but does not expose them.
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    // Saves daily steps while the app is closed (HealthConnectSyncWorker).
    implementation("androidx.work:work-runtime:2.9.0")
}

flutter {
    source = "../.."
}
