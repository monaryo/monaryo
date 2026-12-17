// Eklenti sürümleri yerel Android SDK'sıyla (sdks/android) aynıdır: AGP 8.7.3, Kotlin 2.0.21.
buildscript {
    repositories {
        google()
        mavenCentral()
    }
    dependencies {
        classpath("com.android.tools.build:gradle:8.7.3")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:2.0.21")
    }
}
