import org.gradle.api.GradleException
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

val releaseStoreFileProp = keystoreProperties.getProperty("storeFile")?.trim().orEmpty()
val releaseStorePassword = keystoreProperties.getProperty("storePassword")?.trim().orEmpty()
val releaseKeyAlias = keystoreProperties.getProperty("keyAlias")?.trim().orEmpty()
val releaseKeyPassword = keystoreProperties.getProperty("keyPassword")?.trim().orEmpty()
val releaseStoreFile = if (releaseStoreFileProp.isNotEmpty()) file(releaseStoreFileProp) else null
val hasReleaseKeystore =
    releaseStoreFile != null &&
        releaseStoreFile.exists() &&
        releaseStorePassword.isNotEmpty() &&
        releaseKeyAlias.isNotEmpty() &&
        releaseKeyPassword.isNotEmpty()

if (keystorePropertiesFile.exists() && !hasReleaseKeystore) {
    throw GradleException(
        "Konfigurasi release signing pada android/key.properties tidak lengkap atau file keystore tidak ditemukan " +
            "(storeFile='${releaseStoreFileProp.ifEmpty { "<kosong>" }}'). " +
            "Build dihentikan agar tidak jatuh diam-diam ke debug signing.",
    )
}

val allowCiDebugSigningOptIn =
    project.findProperty("allowCiPrDebugSigning")?.toString()?.equals("true", ignoreCase = true) == true
val isReleaseBuildRequested =
    gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }
if (isReleaseBuildRequested && !hasReleaseKeystore && !allowCiDebugSigningOptIn) {
    throw GradleException(
        "Build release mewajibkan android/key.properties dan file keystore rilis yang valid. " +
            "Silent debug signing fallback dinonaktifkan; hanya PR CI tanpa Secrets yang boleh meneruskan allowCiPrDebugSigning=true secara eksplisit.",
    )
}

android {
    namespace = "id.apotekpribadi.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "id.apotekpribadi.app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
                storeFile = releaseStoreFile
                storePassword = releaseStorePassword
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            signingConfig =
                if (hasReleaseKeystore) {
                    signingConfigs.getByName("release")
                } else if (allowCiDebugSigningOptIn) {
                    signingConfigs.getByName("debug")
                } else {
                    null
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

dependencies {
    implementation("com.google.mlkit:text-recognition:16.0.1")
}
