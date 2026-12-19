import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.plugin.mpp.KotlinNativeTarget
import org.jetbrains.kotlin.gradle.plugin.mpp.TestExecutable

plugins {
    id("org.jetbrains.kotlin.multiplatform")
    id("com.android.library")
    id("maven-publish")
    id("signing")
}

// Maven koordinatı: com.monaryo:monaryo-kmp:1.4.2 (artefakt adı proje adından gelir).
group = "com.monaryo"
version = "1.4.2"

// İsteğe bağlı uçtan uca iOS köprü testi. `xcodebuild` ile simülatör için derlenen Swift köprüsünün ürün klasörü
// (…/Build/Products/Debug-iphonesimulator) verilirse iosSimulatorArm64Test gerçek Swift koduna bağlanır:
//   ./gradlew :monaryo-kmp:iosSimulatorArm64Test -PmonaryoKmpBridgeProducts=<klasör>
val bridgeProducts: String? = providers.gradleProperty("monaryoKmpBridgeProducts").orNull?.let { file(it).absolutePath }
val xcodeDeveloperDir: String by lazy {
    providers.exec { commandLine("xcode-select", "-p") }.standardOutput.asText.get().trim()
}

kotlin {
    // Genel API yüzeyinde görünürlük ve dönüş tipleri açıkça belirtilmelidir.
    explicitApi()

    androidTarget {
        compilerOptions {
            jvmTarget.set(JvmTarget.JVM_17)
        }
        publishLibraryVariants("release")
    }

    val iosTargets: List<KotlinNativeTarget> = listOf(iosArm64(), iosSimulatorArm64(), iosX64())
    iosTargets.forEach { target ->
        // Yayımlanan kitaplığa derleyen bilgisayarın klasör yolu yazılmasın; kaynak yolları depoya göre göreli tutulur.
        target.compilations.configureEach {
            compileTaskProvider.configure {
                compilerOptions.freeCompilerArgs.add("-Xklib-relative-path-base=${rootDir.absolutePath}")
            }
        }
        // Swift köprüsünün (ios-bridge, MonaryoKMPBridge) `@_cdecl` ile dışa açtığı C arayüzü.
        target.compilations.getByName("main").cinterops.create("MonaryoKMPBridge") {
            defFile(project.file("src/nativeInterop/cinterop/MonaryoKMPBridge.def"))
            includeDirs(project.file("src/nativeInterop/cinterop"))
        }
        // Köprü simgeleri tüketici uygulamanın bağlama aşamasında MonaryoKMPBridge paketinden gelir. Birim testleri
        // sahte köprüyle çalıştığı için test ikilisinde bu simgelerin tanımsız kalmasına izin verilir.
        target.binaries.withType(TestExecutable::class.java).configureEach {
            if (bridgeProducts == null || target.name != "iosSimulatorArm64") {
                linkerOpts(
                    "-Wl,-U,_monaryo_kmp_set_callbacks",
                    "-Wl,-U,_monaryo_kmp_set_flow_notifications_callback",
                    "-Wl,-U,_monaryo_kmp_set_purchase_intent_callback",
                    "-Wl,-U,_monaryo_kmp_invoke",
                )
            } else {
                // Uçtan uca test: gerçek Swift köprüsü ve MonaryoSwift nesne dosyaları test ikilisine bağlanır.
                linkerOpts(
                    "$bridgeProducts/MonaryoKMPBridge.o",
                    "$bridgeProducts/MonaryoSwift.o",
                    "-L$xcodeDeveloperDir/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk/usr/lib/swift",
                    "-L$xcodeDeveloperDir/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/iphonesimulator",
                    // Swift çalışma zamanı kitaplıkları simülatörün sistem klasöründen yüklenir.
                    "-rpath", "/usr/lib/swift",
                )
            }
        }
    }

    sourceSets {
        commonMain.dependencies {
            // Genel API'de Flow göründüğü için `api`.
            api("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.9.0")
            implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.7.3")
            // Bekleyen çağrı tablosu için platformdan bağımsız kilit (coroutines'in de kullandığı sürüm).
            implementation("org.jetbrains.kotlinx:atomicfu:0.25.0")
        }
        commonTest.dependencies {
            implementation(kotlin("test"))
            implementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.9.0")
        }
        if (bridgeProducts != null) {
            getByName("iosSimulatorArm64Test").kotlin.srcDir("src/iosBridgeIntegrationTest/kotlin")
        }
        androidMain.dependencies {
            // Yerel Android SDK'sı; settings.gradle.kts'teki bileşik derlemeyle sdks/android projesine çözümlenir.
            implementation("com.monaryo:monaryo-android:1.4.2")
            implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
        }
    }
}

android {
    namespace = "com.monaryo.kmp"
    compileSdk = 35

    defaultConfig {
        minSdk = 24
        consumerProguardFiles("consumer-rules.pro")
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
    }

    lint {
        abortOnError = true
        warningsAsErrors = false
    }
}

// Maven Central her yayında belge paketi ister; KMP eklentisi üretmediğinden README'ye yönlendiren paket eklenir.
val javadocJar = tasks.register<Jar>("javadocJar") {
    archiveClassifier.set("javadoc")
    from(rootProject.file("README.md"), rootProject.file("README.en.md"))
}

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

// Yayın adımları: docs/sdk-release.md
publishing {
    // Maven Central'a (central.sonatype.com) yüklenecek paketin hazırlandığı yerel klasör; uzak depo tanımlı değildir.
    repositories {
        maven {
            name = "centralBundle"
            url = uri(layout.buildDirectory.dir("central-bundle"))
        }
    }
    publications.withType<MavenPublication>().configureEach {
        artifact(javadocJar)
        pom {
            name.set("Monaryo Kotlin Multiplatform SDK")
            description.set("Monaryo abonelik ve hak (entitlement) yönetimi için Kotlin Multiplatform SDK'sı (Android, iOS).")
            url.set("https://monaryo.com")
            monaryoMetadata()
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

// Bütün hedefler aynı belge paketini yayımladığından imza görevleri yayın görevlerinden önce bitmelidir.
tasks.withType<AbstractPublishToMaven>().configureEach {
    mustRunAfter(tasks.withType<Sign>())
}
