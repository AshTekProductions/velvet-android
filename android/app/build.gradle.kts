import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

/**
 * Release signing credentials live OUTSIDE the project (never in source control).
 * Location: $VELVET_SIGNING_PROPERTIES, or ~/.velvet-signing/key.properties.
 * Keys: storeFile, storePassword, keyAlias, keyPassword. See docs/RELEASE_SIGNING.md.
 */
val signingPropertiesFile: File = System.getenv("VELVET_SIGNING_PROPERTIES")?.let(::File)
    ?: File(System.getProperty("user.home"), ".velvet-signing/key.properties")
val signingProperties = Properties().apply {
    if (signingPropertiesFile.isFile) signingPropertiesFile.inputStream().use(::load)
}
/**
 * Integrated updater configuration (see docs/UPDATES.md). Everything here is public:
 * the repository, the release manifest PUBLIC key and the APK signing certificate digest.
 */
fun velvetProp(name: String): String = (project.findProperty(name) as String?)?.trim().orEmpty()
val updateManifestPublicKey: String = rootProject.file("update-manifest-public-key.txt")
    .takeIf { it.isFile }?.readText()?.trim().orEmpty()

val hasReleaseSigning = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
    .all { !signingProperties.getProperty(it).isNullOrBlank() }

android {
    namespace = "app.velvet"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "app.velvet"
        // Android 11 minimum (Pixel 5 launch OS).
        minSdk = 30
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        buildConfigField("String", "UPDATE_REPOSITORY", "\"${velvetProp("velvet.updates.repository")}\"")
        buildConfigField("String", "UPDATE_MANIFEST_PUBLIC_KEY", "\"$updateManifestPublicKey\"")
        buildConfigField("String", "TRUSTED_SIGNING_CERT_SHA256", "\"${velvetProp("velvet.signing.certSha256")}\"")
        // Empty in every shipped build: only the staging build type overrides these.
        buildConfigField("String", "UPDATE_API_BASE_OVERRIDE", "\"\"")
        buildConfigField("String", "UPDATE_HOSTS_OVERRIDE", "\"\"")
        buildConfigField("int", "UPDATE_PORT_OVERRIDE", "443")
    }

    buildFeatures {
        buildConfig = true
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(signingProperties.getProperty("storeFile"))
                storePassword = signingProperties.getProperty("storePassword")
                keyAlias = signingProperties.getProperty("keyAlias")
                keyPassword = signingProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Never fall back to the debug key for a release build.
            signingConfig = if (hasReleaseSigning) signingConfigs.getByName("release") else null
            isDebuggable = false
        }
        /*
         * Emulator end-to-end testing of the updater only. Identical to release except
         * that a local HTTPS test server (with its own test certificate, trusted only by
         * this build type) stands in for GitHub. Never distributed.
         */
        create("staging") {
            initWith(getByName("release"))
            matchingFallbacks += listOf("release")
            buildConfigField("String", "UPDATE_REPOSITORY", "\"staging/velvet-android\"")
            buildConfigField("String", "UPDATE_API_BASE_OVERRIDE", "\"https://10.0.2.2:8443\"")
            buildConfigField("String", "UPDATE_HOSTS_OVERRIDE", "\"10.0.2.2\"")
            buildConfigField("int", "UPDATE_PORT_OVERRIDE", "8443")
        }
    }

    testOptions {
        unitTests.isReturnDefaultValues = false
    }

    packaging {
        resources.excludes += setOf("META-INF/*.kotlin_module", "DebugProbesKt.bin")
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
        allWarningsAsErrors = false
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.core:core-ktx:1.17.0")
    // Resonance: Media3 (Apache-2.0). Local playback, MediaSession, notification.
    implementation("androidx.media3:media3-exoplayer:1.11.1")
    implementation("androidx.media3:media3-session:1.11.1")
    testImplementation("junit:junit:4.13.2")
    // Real org.json for JVM unit tests (Android provides it at runtime).
    testImplementation("org.json:json:20250517")
}

gradle.taskGraph.whenReady {
    val releaseRequested = allTasks.any { it.project == project && it.name.contains("Release") && it.name.startsWith("assemble") }
    if (releaseRequested && !hasReleaseSigning) {
        throw GradleException(
            "Release signing is not configured. Create ${signingPropertiesFile.path} (see docs/RELEASE_SIGNING.md).",
        )
    }
}

// Staging builds carry a lower versionCode so the real release can update them.
androidComponents {
    onVariants(selector().withBuildType("staging")) { variant ->
        variant.outputs.forEach { output ->
            output.versionCode.set(2)
            output.versionName.set("1.1.1-staging")
        }
    }
}
