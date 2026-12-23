import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

// Written once per release machine and never committed; see "Signing" in the README.
val signingFile = file(
    System.getenv("CLPR_ANDROID_SIGNING") ?: "${System.getProperty("user.home")}/.config/clpr-android/signing.properties",
)

android {
    namespace = "tv.clpr.app"
    compileSdk {
        version = release(37) { minorApiLevel = 2 }
    }

    defaultConfig {
        applicationId = "tv.clpr.app"
        minSdk = 26
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        buildConfigField("String", "API_BASE_URL", "\"https://clpr.tv/api/v1\"")
    }
    // Without the key the release build still works, but comes out unsigned.
    if (signingFile.exists()) {
        val signing = Properties().apply { signingFile.reader().use(::load) }
        signingConfigs.create("release") {
            storeFile = file(signing.getProperty("storeFile"))
            storePassword = signing.getProperty("storePassword")
            keyAlias = signing.getProperty("keyAlias")
            keyPassword = signing.getProperty("keyPassword")
        }
    }
    // -PclprApi=http://10.0.2.2:18188/api/v1 uses the disposable backend from scripts/mobile-backend.sh.
    providers.gradleProperty("clprApi").orNull?.let { url ->
        buildTypes.named("debug") { buildConfigField("String", "API_BASE_URL", "\"$url\"") }
    }
    buildTypes.named("release") {
        isMinifyEnabled = true
        isShrinkResources = true
        proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
        signingConfig = signingConfigs.findByName("release")
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    // Gradle downloads, starts and stops this emulator for `task mobile:android:ui`.
    testOptions.managedDevices.localDevices.create("phone") {
        device = "Pixel 7"
        apiLevel = 35
        systemImageSource = "google"
        testedAbi = if (System.getProperty("os.arch") == "aarch64") "arm64-v8a" else "x86_64"
    }
    lint {
        warningsAsErrors = true
        // Dependabot proposes upgrades; a new release must not fail an old commit.
        disable += setOf("GradleDependency", "NewerVersionAvailable", "AndroidGradlePluginVersion", "OldTargetApi")
    }
    // Both test suites read the responses that the iOS app is tested with.
    sourceSets {
        getByName("test") {
            kotlin.directories += "src/sharedTest/kotlin"
            resources.directories += "../../../docs/openapi/mobile"
        }
        getByName("androidTest") {
            kotlin.directories += "src/sharedTest/kotlin"
            resources.directories += "../../../docs/openapi/mobile"
        }
    }
}

// The accessibility checks bring Guava, which already contains this class.
configurations.named("androidTestImplementation") { exclude("com.google.guava", "listenablefuture") }

dependencies {
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.material3)
    implementation(libs.activity.compose)
    implementation(libs.browser)
    implementation(libs.lifecycle.runtime.compose)
    implementation(libs.lifecycle.viewmodel.compose)
    implementation(libs.navigation.compose)
    implementation(libs.serialization.json)
    implementation(libs.okhttp)
    implementation(libs.coil.compose)
    implementation(libs.coil.okhttp)
    implementation(libs.media3.exoplayer)
    implementation(libs.media3.exoplayer.hls)
    implementation(libs.media3.ui)
    implementation(libs.commonmark)
    implementation(libs.commonmark.autolink)
    // The test libraries need this version, and the app and its tests must agree on one.
    constraints { implementation(libs.concurrent.futures) }
    debugImplementation(libs.compose.ui.test.manifest)

    testImplementation(libs.junit)
    testImplementation(libs.coroutines.test)

    androidTestImplementation(platform(libs.compose.bom))
    androidTestImplementation(libs.compose.ui.test)
    androidTestImplementation(libs.compose.ui.test.accessibility)
    androidTestImplementation(libs.androidx.test.junit)
    androidTestImplementation(libs.androidx.test.runner)
}
