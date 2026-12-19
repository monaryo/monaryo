plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
    id("maven-publish")
    id("signing")
}

group = "com.monaryo"
version = "1.4.1"

android {
    namespace = "com.monaryo"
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

    // Yerel paywall çizimi (Paywall composable) için.
    buildFeatures {
        compose = true
    }

    // Yayınlanan tek varyant sürüm derlemesidir; kaynak ve belge paketlerini Maven Central zorunlu tutar.
    publishing {
        singleVariant("release") {
            withSourcesJar()
            withJavadocJar()
        }
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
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
    api("com.android.billingclient:billing:8.3.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    // İmzalı yanıt doğrulaması (Ed25519): yerleşik "Ed25519" Signature Android'de yalnız API 33+ (Conscrypt) olduğundan
    // minSdk 24 için Google Tink'in saf Java doğrulayıcısı (subtle.Ed25519Verify) kullanılır.
    implementation("com.google.crypto.tink:tink-android:1.24.0")

    // Compose BOM 2025.06.01 → ui/foundation 1.8.3, material3 1.3.2 (minCompileSdk 35, AGP 8.7 ile uyumlu).
    // Genel API'de Modifier göründüğü için ui `api`; diğerleri tüketiciye sızmaz.
    val composeBom = platform("androidx.compose:compose-bom:2025.06.01")
    api(composeBom)
    api("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    // Paywall geri tuşu (BackHandler) ve köprüler için modal sunum etkinliği (ComponentActivity.setContent).
    // material3 üzerinden zaten 1.8.2 olarak geliyordu; doğrudan kullanıldığı için açıkça bildirilir. Daha yeni
    // sürümler (1.11+) compileSdk 36 ister; tüketicilere yeni sürüm dayatmamak için çözümlenen sürümde kalınır.
    //noinspection GradleDependency
    implementation("androidx.activity:activity-compose:1.8.2")

    testImplementation("junit:junit:4.13.2")
    // Android'in org.json sınıfları JVM birim testlerinde boş gövdelidir; gerçek uygulama eklenir.
    testImplementation("org.json:json:20240303")
}

// Maven koordinatı: com.monaryo:monaryo-android:1.4.1. Yerel paket: ./gradlew :monaryo:publishToMavenLocal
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
            artifactId = "monaryo-android"
            afterEvaluate { from(components["release"]) }
            pom {
                name.set("Monaryo Android SDK")
                description.set("Monaryo abonelik ve hak (entitlement) yönetimi için Android SDK'sı (Play Billing 8).")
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
