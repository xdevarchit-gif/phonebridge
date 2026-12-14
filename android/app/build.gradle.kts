plugins { id("com.android.application") }

android {
    namespace = "com.phonebridge.app"
    compileSdk = 36
    defaultConfig {
        applicationId = "com.phonebridge.app"
        minSdk = 29
        targetSdk = 34
        versionCode = 1
        versionName = "1.0"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    lint { abortOnError = false }
}
