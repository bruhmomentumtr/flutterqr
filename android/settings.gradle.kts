pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    // Flutter 3.24 uyumlu AGP ve Kotlin sürümleri (Gradle 8.3 ile eşleşir).
    // Daha yeni sürümler Flutter 3.24'ün flutter_tools/gradle groovy
    // dosyasındaki `groovy.xml.QName` import'unu yükleyemez (Groovy 4'te kaldırıldı).
    id("com.android.application") version "8.1.0" apply false
    id("org.jetbrains.kotlin.android") version "1.9.20" apply false
}

include(":app")
