import groovy.json.JsonException
import groovy.json.JsonSlurper

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

val debugTokensFile = rootProject.layout.projectDirectory.file(
    "../../firebase/debug-tokens.local.json"
)
val debugTokensJson = providers.fileContents(debugTokensFile).asText

fun androidDebugToken(text: String): String {
    val config = try {
        JsonSlurper().parseText(text) as? Map<*, *>
    } catch (_: JsonException) {
        throw GradleException("Invalid JSON in firebase/debug-tokens.local.json")
    } ?: throw GradleException("Expected a JSON object in firebase/debug-tokens.local.json")
    val value = config["androidDebugToken"] ?: return ""
    val token = (value as? String)?.trim()
    val uuid = Regex("[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")
    if (token == null || (token.isNotEmpty() && !uuid.matches(token))) {
        throw GradleException("androidDebugToken must be a UUID or an empty string")
    }
    return token
}

android {
    namespace = "com.spendpause.spendpause_mobile"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
    }

    defaultConfig {
        applicationId = "com.spendpause.app"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        buildConfigField("String", "ANDROID_APP_CHECK_DEBUG_TOKEN", "\"\"")
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

androidComponents {
    onVariants(selector().withBuildType("debug")) { variant ->
        requireNotNull(variant.buildConfigFields).put(
            "ANDROID_APP_CHECK_DEBUG_TOKEN",
            debugTokensJson.orElse("{}").map { text ->
                com.android.build.api.variant.BuildConfigField(
                    "String", "\"${androidDebugToken(text)}\"", null,
                )
            },
        )
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation(platform("com.google.firebase:firebase-bom:35.2.0"))
    implementation("com.google.firebase:firebase-ai")
    implementation("com.google.firebase:firebase-ai-ondevice:16.0.0-beta08")
    implementation("com.google.mlkit:text-recognition:16.0.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-play-services:1.9.0")
}

flutter {
    source = "../.."
}
