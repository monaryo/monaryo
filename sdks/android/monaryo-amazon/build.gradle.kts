plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
    id("maven-publish")
    id("signing")
}

group = "com.monaryo"
version = "1.4.0"

android {
    namespace = "com.monaryo.amazon"
    compileSdk = 35

    defaultConfig {
        minSdk = 24
        consumerProguardFiles("consumer-rules.pro")
    }

    buildTypes {
        release {
            isMinifyEnabled = false
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    // Yayınlanan tek varyant sürüm derlemesidir; kaynak paketini Maven Central zorunlu tutar. Belge paketi aşağıda üretilir.
    publishing {
        singleVariant("release") {
            withSourcesJar()
        }
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
        // Amazon'un karartılmış sınıflarında JVM'in istediği yığın haritaları yok (Android'i etkilemez); yalnız JVM testinde kapatılır.
        unitTests.all { it.jvmArgs("-XX:+UnlockDiagnosticVMOptions", "-XX:-BytecodeVerificationRemote") }
    }

    lint {
        abortOnError = true
        warningsAsErrors = false
    }
}

// Genel API yüzeyinde görünürlük ve dönüş tipleri açıkça belirtilmelidir (yalnız ana kaynak kümesi).
kotlin {
    explicitApi()
}

dependencies {
    api(project(":monaryo"))
    // Amazon Appstore SDK; kendi ProGuard kurallarını taşımadığından gerekenler consumer-rules.pro içindedir.
    implementation("com.amazon.device:amazon-appstore-sdk:3.0.9")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}

// Maven koordinatı: com.monaryo:monaryo-android-amazon:1.4.0. Yerel paket: ./gradlew :monaryo-amazon:publishToMavenLocal
// Yayın adımları: docs/sdk-release.md
/** Maven Central'ın istediği ortak POM alanları. */
fun MavenPom.monaryoMetadata() {
    developers {
        developer {
            id.set("monaryo")
            name.set("Monaryo")
            url.set("https://monaryo.com")
        }
    }
    // Lisans gradle.properties'ten gelir; kaynak deposu sahibin kararıdır (docs/sdk-release.md), verilmezse POM'a yazılmaz.
    val licenseName = providers.gradleProperty("monaryo.pom.licenseName").orNull
    if (licenseName != null) {
        licenses {
            license {
                name.set(licenseName)
                url.set(providers.gradleProperty("monaryo.pom.licenseUrl"))
            }
        }
    }
    val scmUrl = providers.gradleProperty("monaryo.pom.scmUrl").orNull
    if (scmUrl != null) {
        scm {
            url.set(scmUrl)
            connection.set("scm:git:$scmUrl.git")
            developerConnection.set("scm:git:$scmUrl.git")
        }
    }
}

// Android eklentisinin içindeki Dokka, ana SDK'nın sealed sınıflarını (Java 17) okuyamıyor; Maven Central'ın zorunlu
// tuttuğu belge paketi bu yüzden README, sürüm notları ve lisansla hazırlanır.
val javadocJar = tasks.register<Jar>("javadocJar") {
    archiveClassifier.set("javadoc")
    from(rootProject.layout.projectDirectory) {
        include("README.md", "README.en.md", "CHANGELOG.md", "CHANGELOG.en.md", "LICENSE")
    }
}

publishing {
    // Maven Central'a (central.sonatype.com) yüklenecek paketin hazırlandığı yerel klasör; uzak depo tanımlı değildir.
    repositories {
        maven {
            name = "centralBundle"
            url = uri(layout.buildDirectory.dir("central-bundle"))
        }
    }
    publications {
        register<MavenPublication>("release") {
            artifactId = "monaryo-android-amazon"
            artifact(javadocJar)
            afterEvaluate { from(components["release"]) }
            pom {
                name.set("Monaryo Android SDK – Amazon Appstore")
                description.set("Monaryo Android SDK'sı için isteğe bağlı Amazon Appstore desteği.")
                url.set("https://monaryo.com")
                monaryoMetadata()
            }
        }
    }
}

// İmza anahtarı yalnız ortamdan/`~/.gradle/gradle.properties` dosyasından okunur; yoksa yerel paket imzasız üretilir.
val signingKey = providers.gradleProperty("signingInMemoryKey").orNull
if (signingKey != null) {
    signing {
        useInMemoryPgpKeys(signingKey, providers.gradleProperty("signingInMemoryKeyPassword").orNull)
        sign(publishing.publications)
    }
}
