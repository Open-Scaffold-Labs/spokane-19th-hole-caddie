import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

// Satellite hole view: the map key is local only. Put MAPS_API_KEY=... in android/local.properties (never committed), or
// pass -PMAPS_API_KEY=... or set MAPS_API_KEY in the environment. With no key the build still compiles and every test
// passes, and the app draws the paper sketch of the hole instead of the satellite map.
val mapsApiKey: String = run {
    val local = Properties()
    val file = rootProject.file("local.properties")
    if (file.exists()) file.inputStream().use { local.load(it) }
    val raw = local.getProperty("MAPS_API_KEY")
        ?: providers.gradleProperty("MAPS_API_KEY").orNull
        ?: providers.environmentVariable("MAPS_API_KEY").orNull
        ?: ""
    // Keys are letters, digits, '-' and '_'; anything else is dropped so the value is always safe in XML and Java.
    raw.trim().filter { it.isLetterOrDigit() || it == '-' || it == '_' }
}

android {
    namespace = "com.openscaffoldlabs.spokanegolf"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.openscaffoldlabs.spokanegolf"
        minSdk = 26
        targetSdk = 36
        versionCode = 2
        versionName = "0.2.0-phase2"
        manifestPlaceholders["mapsApiKey"] = mapsApiKey
        buildConfigField("String", "MAPS_API_KEY", "\"$mapsApiKey\"")
    }

    buildTypes {
        debug {
            // Cleartext is allowed in debug builds only, and only to the emulator host and localhost
            // (see src/debug/res/xml/network_security_config.xml). Release stays HTTPS-only.
            manifestPlaceholders["usesCleartext"] = "true"
        }
        release {
            isMinifyEnabled = false
            manifestPlaceholders["usesCleartext"] = "false"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // The bundled pose model is memory-mapped, so it must be stored uncompressed in the APK.
    androidResources {
        noCompress += "tflite"
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
        unitTests.isIncludeAndroidResources = true
        unitTests.all {
            it.systemProperty("repo.root", rootProject.projectDir.parentFile.absolutePath)
            // Screenshot tests only run (and only write PNGs) with -Pscreenshots=true; a plain test run skips them.
            val shots = providers.gradleProperty("screenshots").orNull == "true"
            it.systemProperty("screenshots", shots.toString())
            if (shots) {
                it.systemProperty("roborazzi.test.record", "true")
                it.systemProperty("screenshot.dir", rootProject.projectDir.parentFile.resolve("docs/screenshots/android-v0.1").absolutePath)
                it.systemProperty("screenshot.dir.v02", rootProject.projectDir.parentFile.resolve("docs/screenshots/android-v0.2").absolutePath)
            }
            it.jvmArgs("-Xmx2g")
        }
    }

    lint {
        abortOnError = true
        checkReleaseBuilds = false
    }
}

kotlin {
    jvmToolchain(21)
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    implementation(project(":core"))
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.window)
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.ui.graphics)
    implementation(libs.compose.foundation)
    implementation(libs.compose.material3)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.litert)
    implementation(libs.camerax.core)
    implementation(libs.camerax.camera2)
    implementation(libs.camerax.lifecycle)
    implementation(libs.camerax.video)
    implementation(libs.camerax.view)
    implementation(libs.play.services.maps)
    implementation(libs.maps.compose)

    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.ext.junit)
    testImplementation(libs.roborazzi)
    testImplementation(libs.roborazzi.compose)
    testImplementation(libs.roborazzi.junit.rule)
    testImplementation(platform(libs.compose.bom))
    testImplementation(libs.compose.ui.test.junit4)
    debugImplementation(libs.compose.ui.test.manifest)
}
