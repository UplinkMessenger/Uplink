// Builds the Android app: its signing, its Android libraries and the native code it carries, for arm64 phones alone.
// The library of native/p2p is taken from build/, where tool/build/build-p2p.sh leaves it. Flutter builds the core
// (native/core) and puts it in by itself.
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

/*
 * THE RELEASE KEY. Android installs an update only over an app signed with the same certificate, so every release is
 * signed with one key kept outside the repository: ~/.config/ghostmessaging/signing.properties (or the file
 * $GHOSTMESSAGING_SIGNING names) with storeFile, storePassword, keyAlias and keyPassword. tool/release/release.mjs makes it
 * the first time. Without it a release build is signed with this machine's debug key, and tool/release/release.mjs refuses to
 * publish that.
 */
val signingFile = file(System.getenv("GHOSTMESSAGING_SIGNING") ?: "${System.getProperty("user.home")}/.config/ghostmessaging/signing.properties")
val signing = Properties().apply { if (signingFile.exists()) signingFile.inputStream().use { load(it) } }

// Read the Rust core's ABI contract hash so Core.kt verifies the loaded library without a manual constant.
val coreContractFile = layout.projectDirectory.file("../../native/core/src/contract.rs")
val coreContractHex =
    providers
        .fileContents(coreContractFile)
        .asText
        .map { text ->
            val raw =
                Regex("""pub const CONTRACT:\s*u32\s*=\s*0x([0-9a-fA-F_]+);""")
                    .find(text)
                    ?.groupValues
                    ?.get(1)
                    ?.replace("_", "")
                    ?: error("Could not read CONTRACT from ${coreContractFile.asFile.path}")
            val parsed = raw.toLong(16)
            require(parsed in 0L..0xffff_ffffL) { "Invalid CONTRACT value 0x$raw in ${coreContractFile.asFile.path}" }
            parsed.toString(16).padStart(8, '0')
        }
        .get()

android {
    namespace = "com.infamousvague.ghostmessaging"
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
        applicationId = "com.infamousvague.ghostmessaging"
        // 26: Notification channels and MessagingStyle without the support library. 29: RoleManager for the SMS role.
        minSdk = 29
        targetSdk = 36
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // arm64 only: the phones this is for.
        ndk { abiFilters += listOf("arm64-v8a") }
        buildConfigField("long", "CORE_CONTRACT", "0x${coreContractHex}L")
    }

    // The Google Messages sidecar (libgmsidecar.so, an executable): unpacked on install, so the app may run it from
    // its native library folder (GmWeb.kt).
    // Only arm64's native libraries: the Flutter engine is built for arm64 alone (abiFilters above), so the app can't
    // start on any other kind of phone, yet some libraries brought their armeabi-v7a and x86_64 copies along anyway
    // (libmpv, WebRTC, translation, voice effects: about 85 MB unpacked that no phone could use).
    packaging { jniLibs { useLegacyPackaging = true; excludes += listOf("lib/armeabi-v7a/**", "lib/armeabi/**", "lib/x86/**", "lib/x86_64/**") } }

    // The other networks' helpers are fetched by the app (lib/inbox/helper_store.dart), not carried in it: what an
    // earlier --ship build left is kept out, even of an incremental build.
    packaging { jniLibs {
        excludes += listOf("lib/**/libtdjson.so", "lib/**/libsignalsidecar.so", "lib/**/libwhatsappsidecar.so", "lib/**/libmatrixsidecar.so", "lib/**/libmessengersidecar.so", "lib/**/libinstagramsidecar.so", "lib/**/libdiscordsidecar.so", "lib/**/libtwittersidecar.so", "lib/**/libslacksidecar.so", "lib/**/libteamssidecar.so", "lib/**/libgooglechatsidecar.so")
    } }

    // The direct network's core (native/p2p; lib/net/p2p/node_ffi.dart, P2pCore.kt), built by tool/build/build-p2p.sh android
    // into the app's build folder in the same way: taken in where it is there; without it the app has no direct route
    // and is otherwise the same.
    sourceSets {
        getByName("main") {
            jniLibs.srcDir("../../build/p2p/android")
            assets.srcDir("../../build/gmsidecar/android/assets")
        }
    }

    // voicefx (native/voicefx): RNNoise and the microphone's gain, for calls (VoiceFx.kt).
    externalNativeBuild {
        cmake { path = file("src/main/cpp/CMakeLists.txt") }
    }

    signingConfigs {
        if (signing.getProperty("storeFile") != null) {
            create("release") {
                storeFile = file(signing.getProperty("storeFile"))
                storePassword = signing.getProperty("storePassword")
                keyAlias = signing.getProperty("keyAlias")
                keyPassword = signing.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // The messages live in Android's own SMS database, not the app's, so reinstalling over a differently
            // signed build (a debug-key build from a machine without the release key) loses nothing.
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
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

// The tests run on this computer's Java, so they need the core (native/core, Core.kt) built for it.
val coreTargetDir = file("../../native/core/target")
val coreForTests = tasks.register<Exec>("coreForTests") {
    workingDir = file("../../native/core")
    commandLine(
        "cargo", "build", "--quiet", "--profile", "quick", "--locked",
        "--no-default-features", "--features", "jni",
        "--target-dir", coreTargetDir.path,
    )
}
tasks.withType<Test>().configureEach {
    dependsOn(coreForTests)
    val built = coreTargetDir.resolve("quick").path
    // A new Rust library can change test results even when the Kotlin classes are identical.
    inputs.file(file(built).resolve(System.mapLibraryName("uplink_core")))
    inputs.property("testHub", providers.environmentVariable("GHOST_TEST_HUB").orElse(""))
    systemProperty("java.library.path", built)
    systemProperty("uplink.core", built)
}

dependencies {
    implementation("androidx.webkit:webkit:1.14.0")
    // WebRTC's classes, for VoiceFx.kt's hook into flutter_webrtc's capture processing: compiled against only, since
    // flutter_webrtc brings the library itself. The same version flutter_webrtc 1.6.3 uses.
    compileOnly("io.github.webrtc-sdk:android:150.7871.04")
    // Reads the QR code a computer shows to pair with (ScanActivity.kt): on the phone, with nothing from Google Play.
    implementation("com.google.zxing:core:3.5.3")
    // Google OAuth for optional plugin connections. Devices without Play services can still use a personal API key.
    implementation("com.google.android.gms:play-services-auth:22.0.0")
    // Summaries of unread conversations on the phone itself (Summaries.kt): Android's own on-device model (Gemini
    // Nano, through AICore) by ML Kit's GenAI Summarization API, in beta. Nothing is sent anywhere; a phone without
    // it says so.
    implementation("com.google.mlkit:genai-summarization:1.0.0-beta1")
    // Texts in another language translated on the phone itself (Translate.kt): ML Kit's on-device Translation, a
    // model of about 30 MB per language fetched once, and its Language Identification with the model inside the app (not
    // Play's), so nothing of a text leaves the phone.
    // Replies to choose from that read the conversation (SmartReplies.kt): ML Kit's Smart Reply, its small model
    // inside the app, on every phone.
    implementation("com.google.mlkit:smart-reply:17.0.4")
    implementation("com.google.mlkit:translate:17.0.3")
    implementation("com.google.mlkit:language-id:17.0.6")
    // A security key as the app lock's second step (SecurityKey.kt): Yubico's yubikit-android, FIDO2's
    // CTAP2 to the key itself over NFC and USB (any FIDO2 key, not only a YubiKey). Apache-2.0, about 430 KB of classes.
    // 3.1.0, the last that builds against compileSdk 36 (3.2 and later ask for 37).
    implementation("com.yubico.yubikit:android:3.1.0")
    implementation("com.yubico.yubikit:fido:3.1.0")
    testImplementation("junit:junit:4.13.2")
    // The 0.16.6 upgrade fixtures use Android's own SharedPreferences and SQLite on the JVM.
    testImplementation("org.robolectric:robolectric:4.14.1")
    // Android's own org.json is a stub on the JVM: the desktop link's tests (DeskSessionTest) need a real one.
    testImplementation("org.json:json:20240303")
}

tasks.withType<Test>().configureEach {
    systemProperty("robolectric.dependency.repo.url", "https://repo.maven.apache.org/maven2")
}
