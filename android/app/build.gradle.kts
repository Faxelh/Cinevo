plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
    id("com.chaquo.python")
}

android {
    namespace = "com.faxel.app"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.faxel.app"
        // Android 7 et plus : téléphones simples comme tablettes.
        minSdk = 24
        targetSdk = 34
        // Numéro de version = numéro de la compilation GitHub (minutes depuis 1970) :
        // chaque APK est plus récent que le précédent, l'app sait proposer la mise à jour.
        versionCode = System.getenv("APP_BUILD")?.toInt() ?: (System.currentTimeMillis() / 60000).toInt()
        versionName = System.getenv("APP_VERSION") ?: "2026.1.0"
        // Date et heure exactes de la compilation (affichées dans Réglages › Mises à jour).
        buildConfigField("String", "BUILD_TIME", "\"" + (System.getenv("APP_BUILD_TIME") ?: "") + "\"")
        ndk {
            // Tous les processeurs courants (téléphones, tablettes, Chromebooks).
            abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64")
        }
    }

    signingConfigs {
        // Toujours la même clé : les nouvelles versions s'installent par-dessus l'ancienne.
        create("faxel") {
            storeFile = file("faxel.jks")
            storePassword = "faxelapp"
            keyAlias = "faxel"
            keyPassword = "faxelapp"
            // Les trois formats de signature : certains Samsung (Galaxy A14…) répondaient
            // « le package semble ne pas être valide » avec le seul format v2.
            enableV1Signing = true
            enableV2Signing = true
            enableV3Signing = true
        }
    }

    // Pas de bloc de données supplémentaire à côté de la signature.
    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
    }

    buildTypes {
        // Android Studio (Run) : même clé que les versions publiées, pour installer
        // par-dessus l'app déjà présente sans la désinstaller ni perdre ses données.
        debug {
            signingConfig = signingConfigs.getByName("faxel")
        }
        release {
            isMinifyEnabled = false
            signingConfig = signingConfigs.getByName("faxel")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    lint {
        abortOnError = false
        checkReleaseBuilds = false
    }
    androidResources {
        generateLocaleConfig = false
    }
    packaging {
        jniLibs {
            useLegacyPackaging = true
            // Vosk, MediaPipe et Python peuvent apporter la même bibliothèque C++.
            pickFirsts += listOf("**/libc++_shared.so", "**/libjnidispatch.so")
        }
    }
}

chaquopy {
    defaultConfig {
        version = "3.11"
        pip {
            install("yt-dlp>=2026.12.12")
            install("yt-dlp-ejs")
            install("certifi")
            install("requests")
        }
    }
}

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2024.09.03")
    implementation(composeBom)
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-graphics")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.activity:activity-compose:1.9.2")
    implementation("androidx.appcompat:appcompat:1.7.0")
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.6")
    implementation("androidx.media3:media3-exoplayer:1.4.1")
    implementation("androidx.media3:media3-session:1.4.1")
    implementation("androidx.media3:media3-ui:1.4.1")
    implementation("androidx.media3:media3-transformer:1.4.1")
    implementation("androidx.media3:media3-effect:1.4.1")
    implementation("androidx.javascriptengine:javascriptengine:1.0.0")
    implementation("io.coil-kt:coil-compose:2.7.0")
    implementation("io.coil-kt:coil-video:2.7.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")
    implementation("com.google.mlkit:translate:17.0.3")
    // Lecteur de QR code des services Google (« De téléphone à téléphone ») : sans accès à l'appareil photo.
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
    // Reconnaissance vocale embarquée (sous-titres IA hors ligne, tous les Android).
    implementation("com.alphacephei:vosk-android:0.3.47@aar")
    implementation("net.java.dev.jna:jna:5.13.0@aar")
    // Sons de la scène pour les sous-titres CC (modèle YAMNet).
    implementation("com.google.mediapipe:tasks-audio:0.10.14")
}
