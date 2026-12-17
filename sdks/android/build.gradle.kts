// Eklenti sürümleri buildscript sınıf yolu üzerinden verilir; böylece eklenti işaretçisi
// (plugin marker) artefaktlarına ihtiyaç duyulmadan çevrimdışı derleme yapılabilir.
buildscript {
    repositories {
        google()
        mavenCentral()
    }
    dependencies {
        classpath("com.android.tools.build:gradle:8.7.3")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:2.0.21")
        // Kotlin 2.x'te Compose derleyicisi Kotlin ile aynı sürümde dağıtılır.
        classpath("org.jetbrains.kotlin:compose-compiler-gradle-plugin:2.0.21")
    }
}
