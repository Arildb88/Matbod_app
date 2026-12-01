import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val signingFile = rootProject.file("key.properties")
val uploadSigning = if (signingFile.isFile) {
    Properties().apply { signingFile.inputStream().use { load(it) } }
} else {
    null
}

fun Properties.signingValue(name: String): String =
    getProperty(name)?.takeIf { it.isNotBlank() }
        ?: error("Missing $name in android/key.properties")

android {
    namespace = "no.arildb.matbod"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "no.arildb.matbod"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(flutter.minSdkVersion, 23)
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (uploadSigning != null) {
            create("playUpload") {
                storeFile = rootProject.file(uploadSigning.signingValue("storeFile"))
                storePassword = uploadSigning.signingValue("storePassword")
                keyAlias = uploadSigning.signingValue("keyAlias")
                keyPassword = uploadSigning.signingValue("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            if (uploadSigning != null) {
                signingConfig = signingConfigs.getByName("playUpload")
            }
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
