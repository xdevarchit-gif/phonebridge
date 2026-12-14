plugins { id("com.android.application") }

android {
    namespace = "com.phonebridge.app"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.phonebridge.app"
        minSdk = 29
        targetSdk = 34
        versionCode = 2
        versionName = "1.1"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    lint { abortOnError = false }
}

dependencies {
    implementation("com.google.zxing:core:3.5.3")
}
