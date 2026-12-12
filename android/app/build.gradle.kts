import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.example.udhar_book"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "app.udharbook.client"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            val storeFileEnv = System.getenv("KEYSTORE_PATH")?.takeIf { it.isNotBlank() }
            val storePassEnv = System.getenv("KEYSTORE_PASSWORD")?.takeIf { it.isNotBlank() }
            val keyAliasEnv = System.getenv("KEY_ALIAS")?.takeIf { it.isNotBlank() }
            val keyPassEnv = System.getenv("KEY_PASSWORD")?.takeIf { it.isNotBlank() }

            val storeFilePath = (storeFileEnv ?: keystoreProperties.getProperty("storeFile"))?.takeIf { it.isNotBlank() }
            val storePasswordProp = (storePassEnv ?: keystoreProperties.getProperty("storePassword"))?.takeIf { it.isNotBlank() }
            val keyAliasProp = (keyAliasEnv ?: keystoreProperties.getProperty("keyAlias"))?.takeIf { it.isNotBlank() }
            val keyPasswordProp = (keyPassEnv ?: keystoreProperties.getProperty("keyPassword"))?.takeIf { it.isNotBlank() }

            if (storeFilePath != null && storePasswordProp != null && keyAliasProp != null && keyPasswordProp != null) {
                val resolvedStoreFile = rootProject.file(storeFilePath)
                if (resolvedStoreFile.exists()) {
                    storeFile = resolvedStoreFile
                    storePassword = storePasswordProp
                    keyAlias = keyAliasProp
                    keyPassword = keyPasswordProp
                } else {
                    val directFile = file(storeFilePath)
                    if (directFile.exists()) {
                        storeFile = directFile
                        storePassword = storePasswordProp
                        keyAlias = keyAliasProp
                        keyPassword = keyPasswordProp
                    } else {
                        throw GradleException(
                            "Release keystore file specified at '$storeFilePath' does not exist. Failing release build to prevent unsigned or debug-signed artifact."
                        )
                    }
                }
            } else {
                // If a release build task is being invoked, fail safely
                val isReleaseBuildRequested = gradle.startParameter.taskNames.any {
                    it.contains("Release", ignoreCase = true)
                }
                if (isReleaseBuildRequested) {
                    throw GradleException(
                        "Release signing configuration is missing. Provide KEYSTORE_PATH, KEYSTORE_PASSWORD, KEY_ALIAS, and KEY_PASSWORD via environment variables or android/key.properties. Fallback to debug signing is strictly prohibited for production releases."
                    )
                }
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
        debug {
            signingConfig = signingConfigs.getByName("debug")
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

if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}
