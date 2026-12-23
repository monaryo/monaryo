# Monaryo Kotlin Multiplatform SDK

English: [README.en.md](README.en.md)

`com.monaryo:monaryo-kmp`, Monaryo abonelik ve hak (entitlement) yönetiminin **Kotlin Multiplatform** istemcisidir.
Ortak (`commonMain`) koddan tek bir API ile Android ve iOS'ta çalışır. Bir sarmalayıcıdır: Android'de Monaryo'nun
Kotlin SDK'sına (`com.monaryo`, Google Play Billing 8.3.0), iOS'ta **MonaryoSwift**'e (StoreKit 2) köprü kurar. Ağ
istekleri, önbellek, imza doğrulama ve mağaza akışları yerel SDK'larda yapılır (`X-Monaryo-SDK` başlığını da yerel
katman gönderir); bu paket doğrulama, model çevirisi ve tek tip hata kodları ekler.

- Sürüm: 1.5.0 (değişiklikler: [CHANGELOG.md](./CHANGELOG.md), English: [CHANGELOG.en.md](./CHANGELOG.en.md))
- Sözleşme: `contracts/sdk-v1.md` (3.1–3.10, 3.6.1, 7, 7.2, 7.5, 7.6)

## Sürüm uyumluluğu

| Bileşen | Sürüm |
|---|---|
| Kotlin | 2.0.21 (tüketici proje 2.0.21 ya da daha yenisi olmalı) |
| Gradle / AGP / JDK | Gradle 8.11.1, AGP 8.7.3, JDK 17 |
| Hedefler | `androidTarget()` (minSdk 24, compileSdk 35, JVM 17), `iosArm64()`, `iosSimulatorArm64()`, `iosX64()` |
| Android yerel SDK | `com.monaryo:monaryo-android` 1.5.0 (Play Billing 8.3.0) |
| iOS yerel SDK | MonaryoSwift 1.5.0 (iOS 15+, Swift 6) + bu klasördeki `MonaryoKMPBridge` Swift paketi |
| Kütüphaneler | kotlinx-coroutines 1.9.0 (`api`), kotlinx-serialization-json 1.7.3, atomicfu 0.25.0 |

## Kurulum

### 1. Gradle (ortak modül)

Paket Maven Central'dedir. `settings.gradle.kts` içinde `google()` ve `mavenCentral()` depoları tanımlı olmalıdır:

```kotlin
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}
```

Ortak modülün `build.gradle.kts` dosyası:

```kotlin
kotlin {
    androidTarget()
    listOf(iosArm64(), iosSimulatorArm64(), iosX64()).forEach { target ->
        target.binaries.framework {
            baseName = "Shared"
            isStatic = true // zorunlu: köprü simgeleri uygulamanın bağlama aşamasında çözülür
        }
    }
    sourceSets {
        commonMain.dependencies {
            implementation("com.monaryo:monaryo-kmp:1.5.0")
        }
    }
}
```

Yerel Android SDK'sı (`com.monaryo:monaryo-android`) geçişli bağımlılık olarak gelir. Android'de ek ayar gerekmez: `INTERNET` izni, Play Billing izni, modal sunum etkinliği ve bağlamı yakalayan `MonaryoKmpInitProvider`
kütüphane manifestlerinden birleştirilir.

### 2. iOS köprü paketi (Xcode)

Kotlin iOS kodu, `ios-bridge/` klasöründeki `MonaryoKMPBridge` Swift paketinin iki C simgesini
(`monaryo_kmp_set_callbacks`, `monaryo_kmp_invoke`) çağırır. Paket uygulama hedefine eklenmezse uygulama
"Undefined symbols: _monaryo_kmp_invoke" hatasıyla bağlanamaz. Bu paket Maven'da yoktur; Monaryo deposunun bir kopyasından
eklenir. Deponun, kullandığınız `monaryo-kmp` sürümüyle aynı sürümde olması gerekir.

1. Xcode'da **File → Add Package Dependencies… → Add Local…** ile `sdks/kotlin-multiplatform/ios-bridge` klasörünü
   seçin.
2. `MonaryoKMPBridge` ürününü **uygulama hedefine** ekleyin (General → Frameworks, Libraries, and Embedded Content).
   MonaryoSwift geçişli bağımlılık olarak gelir (`../../swift`); ayrıca eklemeniz gerekmez.
3. Ortak modülün framework'ünü `isStatic = true` ile üretin (yukarıdaki Gradle örneği). Dinamik framework Gradle
   bağlama adımında aynı "Undefined symbols" hatasını verir.
4. Framework'ü uygulama hedefine bağlayın: Kotlin'in `embedAndSignAppleFrameworkForXcode` görevini derleme aşaması
   olarak ekleyin ya da `./gradlew :shared:linkDebugFrameworkIosSimulatorArm64` çıktısını (`shared/build/bin/<hedef>/
   debugFramework`) `FRAMEWORK_SEARCH_PATHS`'e yazıp `OTHER_LDFLAGS`'e `-framework Shared` ekleyin. Statik framework
   uygulamaya gömülmez (Embed gerekmez).

Swift tarafında kod yazmanız gerekmez; köprü Kotlin'den çağrıldığında kendiliğinden devreye girer. Swift
Package Manager ile `Package.swift` kullanan projelerde:

```swift
dependencies: [
    .package(path: "<monaryo deposu>/sdks/kotlin-multiplatform/ios-bridge"),
],
targets: [
    .target(name: "Uygulamam", dependencies: [.product(name: "MonaryoKMPBridge", package: "ios-bridge")]),
]
```

## Hızlı başlangıç

```kotlin
import com.monaryo.kmp.Monaryo

suspend fun setupMonaryo(publicKey: String) {
    Monaryo.configure(apiKey = publicKey)
}
```

`configure` ortak kodda `suspend`'dir ve Android `Context` istemez: uygulama bağlamı ve etkin `Activity`, süreç
açılırken çalışan `MonaryoKmpInitProvider` (manifestteki `ContentProvider`) ile yakalanır. Yalnız herkese açık
anahtar (`mpk_`) kullanılır; gizli anahtar (`msk_`) `secret_key_not_allowed` ile reddedilir ve yerel katmana hiç
iletilmez.

```kotlin
import com.monaryo.kmp.EntitlementVerificationMode
import com.monaryo.kmp.Monaryo
import com.monaryo.kmp.MonaryoException
import com.monaryo.kmp.PaywallResult

// ÖRNEK anahtar: gerçek değildir. Konsoldaki herkese açık (mpk_) anahtarınızı kullanın.
Monaryo.configure(
    apiKey = "mpk_ornek_anahtar",
    appUserId = "user_42",                 // isteğe bağlı; verilmezse kalıcı anonim kimlik ($anon:<uuid>)
    baseUrl = null,                        // isteğe bağlı; varsayılan https://api.monaryo.com
    entitlementVerification = EntitlementVerificationMode.INFORMATIONAL, // DISABLED | INFORMATIONAL | ENFORCED
    signingPublicKeys = emptyList(),       // isteğe bağlı: gömülü Ed25519 açık anahtarları (32 bayt, base64)
    useTestStore = false,                  // true: gerçek mağaza yerine Monaryo Test Store (geliştirme/test)
)

val info = Monaryo.getCustomerInfo()                    // 5 dk önbellek; ağ yoksa son değer
val isPremium = info.isEntitlementActive("premium")

// Değişiklikleri dinleme (satın alma, yenileme, geri yükleme, kimlik değişikliği)
scope.launch {
    Monaryo.customerInfoFlow.collect { next -> println(next.activeEntitlements.keys) }
}

val offerings = Monaryo.getOfferings()
val annual = offerings.current?.annual
if (annual != null) {
    try {
        val result = Monaryo.purchase(annual)
        println(result.customerInfo.isEntitlementActive("premium"))
    } catch (error: MonaryoException) {
        if (!error.userCancelled) println("${error.code}: ${error.message}")
    }
}

// Konsolda tasarlanan paywall'u yerel modal olarak gösterme
when (val result = Monaryo.presentPaywall()) {
    is PaywallResult.Purchased -> println("Satın alındı")
    is PaywallResult.Restored -> println("Geri yüklendi")
    PaywallResult.Cancelled -> println("Kapatıldı")
    is PaywallResult.Error -> println(result.error.code)
}
```

## API

Bütün işlevler `com.monaryo.kmp.Monaryo` nesnesindedir; aksi belirtilmedikçe `suspend`'dir ve hata durumunda
`MonaryoException` fırlatır.

| Üye | Açıklama |
|---|---|
| `configure(apiKey, appUserId?, baseUrl?, entitlementVerification?, signingPublicKeys?, useTestStore?, androidConsumableProductIds?, observerMode?, androidStore?, purchaseIntentListener?)` | SDK'yı yapılandırır; yerel SDK başlatılana kadar bekler. Geçersiz değer köprüye gitmeden reddedilir. `androidConsumableProductIds`: satın alındıktan sonra tüketilecek tek seferlik Play ürünleri (iOS'ta yok sayılır). `purchaseIntentListener` (1.4.0): App Store'dan başlatılan satın almalar |
| `isConfigured`, `cachedCustomerInfo` | Yapılandırma durumu ve son bilinen abone bilgisi (ağ çağrısı yapmaz) |
| `customerInfoFlow: Flow<CustomerInfo>` | Abone bilgisi değiştikçe yayar; aynı içerik (yalnız `requestedAt` farkı) tekrar yayılmaz; yeni toplayıcı bilinen değeri hemen alır |
| `getAppUserId(): String`, `isAnonymous(): Boolean` | Geçerli kimlik |
| `getCustomerInfo(forceRefresh = false): CustomerInfo` | Haklar, abonelikler, tek seferlik satın almalar, `verification` |
| `getOfferings(): Offerings` | Teklifler ve mağaza fiyatlı paketler (`current`, `all`, `annual`, `monthly` …) |
| `purchase(pkg, offer = null): PurchaseResult` | Satın alma ve Monaryo doğrulaması. `offer`: iOS'ta Apple promosyon / win-back, Android'de Google `developer_offer` |
| `restorePurchases(): CustomerInfo`, `syncPurchases(): CustomerInfo` | Cihazdaki işlemleri Monaryo'ya gönderir |
| `restorePurchases(syncWithAppStore: Boolean): CustomerInfo` | 1.4.0: iOS'ta önce `AppStore.sync()` (parola isteyebilir); Android'de yok sayılır |
| `purchase(intent: StorePurchaseIntent): PurchaseResult` | 1.4.0, iOS: ertelenen App Store satın almasını başlatır; Android'de `unsupported_platform` |
| `logLevel: LogLevel` (özellik) | 1.4.0: yerel SDK'nın günlük düzeyi (`NONE`, `ERROR`, `WARN` varsayılan, `INFO`, `DEBUG`) |
| `showInAppMessages()` (`suspend` değil) | 1.4.0, Android: Play'in uygulama içi iletileri; 1.4.2, iOS: bekletilen App Store iletileri. Hata fırlatmaz |
| `deferStoreMessages()` (`suspend` değil) | 1.4.2, iOS 16+: App Store iletilerini `showInAppMessages()` çağrılana kadar bekletir; Android'de bir şey yapmaz |
| `appAccountToken(appUserId): String`, `obfuscatedAccountId(appUserId): String` (`suspend` değil) | 1.4.0: satın almayı aboneye bağlayan mağaza kimlikleri (sözleşme 7.6); saf işlevler |
| `logIn(appUserId): LogInResult`, `logOut(): CustomerInfo` | Kimlik bağlama ve yeni anonim kimlik |
| `redeemWebPurchase(codeOrUrl): CustomerInfo` | Satın alma bağlantısından kimliksiz yapılan satın almayı geçerli kullanıcıya bağlar (sözleşme 3.16) |
| `isWebPurchaseAvailable(pkg): Boolean`, `purchaseOnWeb(pkg, couponCode = null): CustomerInfo` | 1.5.0: uygulamadan web ödemesi (sözleşme 3.11.7). Konsolda açılır ve ülke seçilir; sayfa uygulama içinde açılır. `couponCode` konsolda tanımlı kupondur (3.11.2): kırpılır, boşsa gönderilmez; Android'de Kotlin SDK'sına, iOS'ta MonaryoSwift'e iletilir. Hatalar: `purchase_cancelled`, `web_checkout_not_allowed`, `web_checkout_country_not_allowed`, `checkout_failed`, kupon uygulanamazsa ödeme sayfası açılmadan `MonaryoErrorCode.COUPON_…` (`coupon_invalid`, `coupon_expired`, `coupon_provider_unsupported` vb.) |
| `setAttributes(map): SetAttributesResult` | Abone öznitelikleri (sözleşme 3.5); `null` değer siler. Rezerve `$refundDataConsent` anahtarı (1.3.0) Apple iade incelemesi için bilgi paylaşma iznini taşır |
| `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`, `setAdvertisingId`, `setAttConsentStatus` | Kısayollar. `setPushToken`: iOS `$apnsTokens`, Android `$fcmTokens`; `setAdvertisingId`: iOS `$idfa`, Android `$gpsAdId`; `setAttConsentStatus` yalnız iOS (Android'de `unsupported_platform`) |
| `getOffers(productId = null): List<StoreOffer>` | Konsoldaki etkin teklifler ve abonenin uygunluğu (sözleşme 3.8) |
| `presentOfferCodeRedemption(offer = null)` | iOS: App Store kod kullanım ekranı. Android: teklifin `redemptionUrl` adresi (`offer_code` türünde teklif zorunlu) |
| `getWallet(): Wallet`, `getWalletTransactions(currency, limit, cursor): WalletTransactionPage` | Sanal para bakiyeleri ve hareketleri (sözleşme 3.10) |
| `spendCurrency(currency, amount, reference, idempotencyKey): WalletOperation` | Cüzdandan harcama |
| `presentPaywall(offeringId = null): PaywallResult` | Yerel paywall'u modal gösterir: `Purchased`, `Restored`, `Cancelled`, `Error`. Gösterim hatası istisna değil `Error` sonucudur; paketlerin hiçbiri mağazada yoksa ekran açılmadan `paywall_no_packages` döner. 1.5.0: belgede `exitSurvey` varsa satın almadan kapatınca "neden?" sorusu sorulur (Android'de Kotlin SDK, iOS'ta MonaryoSwift çizer); sonuç anket kapanınca bir kez döner |
| `setPaywallVariables(map)` | 1.4.0: paywall metinlerindeki `{{custom.ad}}` değerleri; yalnız bellekte tutulur, `logOut` ile silinir |
| `getOfferings(placement): Offerings` | Yerleşime atanmış teklifler |
| `changeSubscription(pkg, replacementMode = AUTOMATIC, oldProductId = null): PurchaseResult` | Plan değişimi; iOS'ta değişimi App Store yönetir |
| `recordPurchase(productId, transactionId?, purchaseToken?, isSubscription?, presentedOfferingId?): CustomerInfo` | Gözlemci kipinde kendi satın almanızı bildirir |
| `presentPaywallForPlacement(placement): PaywallResult` | Yerleşime atanmış paywall'u gösterir |
| `getFlow(flowId): MonaryoFlow` | 1.4.2: yayındaki akışı `id`, `version`, `documentJson` (sunucunun gönderdiği belge) olarak indirir; önbelleğe alınmaz |
| `presentFlow(flowId, options = FlowOptions()): FlowResult` | Karşılama akışını tam ekran gösterir: `Completed`, `Dismissed`, `Error` (bkz. [Karşılama akışları](#karşılama-akışları-onboarding-flows)) |
| `presentCustomerCenter(options = CustomerCenterOptions()): CustomerCenterResult` | Hazır abonelik yönetim ekranı: `Dismissed`, `Restored`, `Error`. 1.4.0 ile konsolda (Satın Alma Kurulumu → Müşteri merkezi) açılan iptal ve iade akışı da bu ekranda çalışır: neden anketi, uygun teklif, mağazanın ekranı. Ek kod gerekmez. Seçenekler: `supportEmail`, `supportUrl`, `locale`, `strings` |

Modeller (`CustomerInfo`, `EntitlementInfo`, `SubscriptionInfo`, `Offerings`, `Offering`, `Package`, `StoreProduct`,
`StoreOffer`, `PurchaseResult` …) düz Kotlin veri sınıflarıdır. Zaman alanları Unix epoch milisaniyesidir
(`expiresAtMillis: Long?`); ortak kodda ek bir tarih kütüphanesi dayatılmaz.

### Plan değişimi (yükseltme ve düşürme)

```kotlin
Monaryo.changeSubscription(annual)
// Kipi kendiniz seçin; birden fazla etkin abonelik varsa eskisini de bildirin:
Monaryo.changeSubscription(annual, SubscriptionReplacementMode.DEFERRED, oldProductId = "premium_monthly")
```

- **Google Play:** eski satın alma jetonu cihazdan otomatik bulunur. Sunucu eski aboneliği kapatır, haklar çakışmaz. Dönem
  sonuna ertelenen değişimde dönen `CustomerInfo` o ana dek eski ürünü gösterir. Değiştirilecek abonelik yoksa
  `no_active_subscription`, birden fazlaysa ve eski ürün verilmediyse `validation_failed` döner.
- **App Store:** değişimi abonelik grubu yönetir: yükseltme hemen, düşürme dönem sonunda geçerli olur; farklı gruplarda iki
  abonelik birlikte sürer. Değişim kipi ve eski ürün yok sayılır.
- **Test Store:** olağan test satın alması yapılır.

| Kip | Ne olur |
|---|---|
| `AUTOMATIC` (varsayılan) | Birim zamandaki fiyat artıyorsa `CHARGE_PRORATED_PRICE`, düşüyorsa `DEFERRED`, karşılaştırılamıyorsa `WITH_TIME_PRORATION`, ön ödemeli plana geçişte `CHARGE_FULL_PRICE`. Aynı aboneliğin temel planları arasında Play Console'daki ayar geçerlidir |
| `WITH_TIME_PRORATION` | Hemen geçer; kalan değer yeni planın süresine eklenir |
| `CHARGE_PRORATED_PRICE` | Hemen geçer; fiyat farkı alınır, yenileme tarihi değişmez (yalnız yükseltme) |
| `WITHOUT_PRORATION` | Hemen geçer; yeni fiyat sonraki yenilemede alınır |
| `CHARGE_FULL_PRICE` | Hemen geçer ve tam fiyat alınır; kalan değer süre olarak eklenir |
| `DEFERRED` | Yeni plan dönem sonunda başlar |

### Gözlemci kipi

Kendi satın alma kodunuzu koruyup Monaryo'yu yalnız kayıt, hak ve raporlama için kullanmak isterseniz:

```kotlin
Monaryo.configure(apiKey = "mpk_…", observerMode = true)

// Kendi satın alma kodunuz tamamlanınca, işlemi bitirmeden önce:
Monaryo.recordPurchase(
    productId = "com.acme.premium.annual",
    transactionId = transactionId, // iOS
    purchaseToken = purchaseToken, // Android
)
```

- SDK işlemi bitirmez, onaylamaz (acknowledge) ve tüketmez; sunucu da Play onayını size bırakır. Play, üç gün içinde
  onaylanmayan satın almayı iade eder.
- Tüketilebilir ürünü `recordPurchase` başarıyla döndükten **sonra** bitirin ya da tüketin; bitirilen ürün cihazda bulunamaz.
- Bu sürümün ilk açılışında bir kez `syncPurchases()` çağırarak var olan aboneleri aktarın.
- Satın alma, plan değişimi ve hazır paywall `observer_mode_enabled` verir. `recordPurchase` kip kapalıyken `observer_mode_required`
  verir. `observerMode`, `useTestStore` ile birlikte kullanılamaz.

### Yerleşimler (placement)

Aynı uygulamanın farklı yerlerinde (ör. ilk açılış, ayarlar) hangi teklifin ve paywall'un gösterileceğini konsoldan seçin:

```kotlin
val offerings = Monaryo.getOfferings("onboarding")
Monaryo.presentPaywallForPlacement("onboarding")
```

Geçerli teklif, konsolda bu yerleşime atanmış tekliftir. Son başarılı yanıt yerleşim başına saklanır (en çok 20) ve ağ yoksa
kullanılır; önbelleği olmayan yerleşim genel teklife düşmez. Paywall olayları yerleşimle birlikte raporlanır. Yerleşimsiz
çağrılar eskisi gibi çalışır.

### Karşılama akışları (onboarding flows)

Konsolda yayınlanan karşılama akışını tam ekran gösterir (1.3.0; iOS MonaryoSwift `presentFlow`, Android `Monaryo.presentFlow`):

```kotlin
val options = FlowOptions(onRequestNotifications = { requestNotificationPermission() }) // kendi izin isteğiniz; Boolean döndürür
when (val result = Monaryo.presentFlow("onboarding", options)) {
    is FlowResult.Completed -> save(result.answers)        // {goal=[fitness]}
    is FlowResult.Dismissed -> Unit
    is FlowResult.Error -> println(result.error.code)      // ör. flow_not_found; uygulama kendi ilk ekranıyla sürer
}
```

Ekran ve yanıt olaylarını (`flow_viewed`, `flow_screen_viewed`, `flow_answer`, `flow_completed`, `flow_dismissed`) SDK gönderir.
Bir soru öznitelik anahtarı tanımlıyorsa yanıtı sunucu abone özniteliği olarak yazar; ayrı `setAttributes` çağrısı gerekmez.
SDK bildirim izni istemez: akıştaki `requestNotifications` eyleminde `FlowOptions.onRequestNotifications` çağrılır, verilmezse akış hemen sürer.
SDK'nın tanımadığı bileşen türleri atlanır; `showPaywall` eylemi yerleşimin paywall'unu açar.
İndirme ve gösterim hataları fırlatılmaz, `FlowResult.Error` sonucu olur; bir akış açıkken ikinci çağrı
`presentation_unavailable` hatası taşıyan `Error` döndürür. Geçersiz `flowId` `validation_failed` fırlatır. Bağlantılar sistem
tarayıcısında açılır.

Akışı kendi arayüzünüzle çizmek ya da göstermeden önce yayında olduğunu denetlemek için yalnız belgeyi indirin (1.4.2):

```kotlin
val flow = Monaryo.getFlow("onboarding") // flow.documentJson: sunucunun gönderdiği belge
```

`getFlow` önbelleğe almaz; akış yayında değilse `flow_not_found`, ağ yoksa `network_error` ile `MonaryoException` fırlatır.

### Web satın alma bağlantısı (kullanma kodu)

Satın alma bağlantısından kimliksiz ödeyen alıcı, ödeme sonuç sayfasında tek kullanımlık bir kod ve uygulamanızı açan bir düğme görür.
Düğmenin adresi kodu `monaryo_code` parametresiyle taşır. Adresi ya da kodu `redeemWebPurchase` ile verin; satın alma o anki kullanıcıya bağlanır:

```kotlin
// `link`: uygulamayı açan adres ya da alıcının elle yazdığı kod
val info = Monaryo.redeemWebPurchase(link)
```

- Kod 60 dakika geçerlidir; süresi dolarsa (`redemption_code_expired`) alıcı ödeme sonuç sayfasını yenileyip yeni kod alır.
- Yanlış kod `redemption_code_invalid`, başka bir kullanıcıya bağlanmış satın alma `redemption_code_used`, art arda deneme `rate_limited`
  verir. Kod içermeyen değer istek gönderilmeden `validation_failed` ile reddedilir.
- Aynı kodu aynı kullanıcıyla yeniden göndermek zararsızdır. Giriş yaptırıyorsanız önce `logIn`, sonra `redeemWebPurchase` çağırın.

Ayrıntı: [sözleşme 3.16](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

### Oyun cüzdanı (sanal para)

```kotlin
val wallet = Monaryo.getWallet()
wallet.balances.forEach { println("${it.name}: ${it.balance}") }

try {
    val result = Monaryo.spendCurrency(currency = "gems", amount = 50, reference = "sword_of_dawn")
    println(result.balance) // harcamadan sonraki bakiye
} catch (error: MonaryoException) {
    if (error.code == MonaryoErrorCode.INSUFFICIENT_BALANCE) openGemStore()
    else pendingKey = error.idempotencyKey // sonuç belirsizse aynı anahtarla yineleyin
}

var page = Monaryo.getWalletTransactions(currency = "gems", limit = 50)
page.nextCursor?.let { page = Monaryo.getWalletTransactions(currency = "gems", limit = 50, cursor = it) }
```

- Bakiyeler önbelleğe alınmaz; ağ yoksa hata döner. Satın almadan sonra `getWallet()` çağrısını satın alma sonucunda ya da `customerInfoFlow` toplayıcısında yineleyin.
- `spendCurrency` her çağrıda bir `Idempotency-Key` üretir ve `429`/`502`/`503`/`504` ile ağ hatalarındaki otomatik denemelerde aynısını gönderir. Harcama çevrimdışı kuyruğa alınmaz; gösterilecek bakiye yalnız sunucu yanıtıdır.
- Sonuç belirsiz kalırsa aynı girdiyi `MonaryoException.idempotencyKey` ile ve **kimlik değişmeden** yineleyin (anahtar sunucuda abone kimliğine bağlıdır); harcama en çok bir kez uygulanır.
- Tutar 1–1.000.000.000 arası tamsayıdır; geçersiz girdi istek gönderilmeden `validation_failed` ile reddedilir. Sunucu kodları: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`, `balance_limit_exceeded`.
- `reason` açık bir kümedir: `purchase`, `grant`, `spend`, `refund`, `adjustment`, `expire`; bilinmeyen değer ham haliyle korunur. Yanıt imzasının sonucu `verification` alanındadır.

### Satın alma hataları, günlük düzeyi ve mağaza ek özellikleri (1.4.0)

Bu bölümdeki özellikler yerel SDK'ların 1.4.0 sürümünü (MonaryoSwift ve `monaryo-android`) ister.

**Hata nedenleri (sözleşme 7.5).** Mağaza kaynaklı hatalar iki ek alan taşır: `MonaryoException.failureReason` (bütün
platformlarda aynı neden; sabitler `PurchaseFailureReason` altında) ve `MonaryoException.storeCode` (mağazanın ham kodu,
ör. Play `SERVICE_UNAVAILABLE(2)`, StoreKit `StoreKitError.networkError`). `code` ve var olan kod eşlemesi değişmez; mağaza
dışı hatalarda iki alan da `null` olur. `storeCode` kişisel veri içermez; destek kaydına ekleyebilirsiniz.

```kotlin
try {
    Monaryo.purchase(annual)
} catch (error: MonaryoException) {
    when (error.failureReason) {
        PurchaseFailureReason.CANCELLED -> Unit                                   // hata göstermeyin
        PurchaseFailureReason.PENDING -> showPendingNotice()                      // hak sonra açılır
        PurchaseFailureReason.NETWORK_ERROR, PurchaseFailureReason.STORE_UNAVAILABLE -> showRetry()
        PurchaseFailureReason.BILLING_UNAVAILABLE -> showPaymentsDisabledHelp()
        PurchaseFailureReason.PRODUCT_ALREADY_OWNED -> Monaryo.restorePurchases()
        else -> report("${error.code} / ${error.failureReason} / ${error.storeCode}")
    }
}
```

Nedenler: `cancelled`, `pending`, `network_error`, `store_unavailable`, `billing_unavailable`, `insufficient_funds`, `feature_not_supported`,
`product_not_available`, `product_already_owned`, `product_not_owned`, `offer_not_eligible`, `offer_invalid`, `not_entitled`,
`developer_error`, `store_problem`. Hangi mağaza kodunun hangi nedene düştüğü ve "uygulama ne yapmalı" sütunu sözleşmenin 7.5
bölümündedir.

**Satın alma denemesi olayları (sözleşme 3.6.1).** `purchase`, teklifli satın alma, `changeSubscription`, hazır paywall ve
`restorePurchases` sonuçlarını (`purchase_completed`, `purchase_cancelled`, `purchase_pending`, `purchase_failed`,
`restore_completed`, `restore_failed`) yerel SDK kendisi gönderir; bu paket ayrıca olay göndermez ve sizin bir şey çağırmanız
gerekmez. Gözlemci kipinde gönderilmez.

**Günlük düzeyi.** `Monaryo.logLevel` yerel SDK'nın sistem günlüğüne (iOS `os.Logger`, alt sistem `com.monaryo.sdk`; Android
Logcat, `Monaryo` etiketi) yazacağı en ayrıntılı düzeyi belirler: `LogLevel.NONE`, `ERROR`, `WARN` (varsayılan), `INFO`, `DEBUG`.
`configure` çağrısından önce de sonra da ayarlanabilir. Günlüğe anahtar, jeton, kullanıcı kimliği ya da e-posta yazılmaz.

```kotlin
Monaryo.logLevel = LogLevel.DEBUG   // geliştirme sırasında
```

**Geri yükleme ve App Store eşitlemesi.** `restorePurchases(syncWithAppStore = true)` iOS'ta önce `AppStore.sync()` çağırır.
Kullanıcıdan App Store hesabının parolası istenebildiği için yalnız kullanıcı "geri yükle" düğmesine bastığında ve beklenen
satın alma görünmüyorsa kullanın; kullanıcı parola ekranını kapatırsa `purchase_cancelled` fırlatılır. Android'de değer yok
sayılır. `restorePurchases()` ve `syncPurchases()` eşitleme istemez.

**App Store'dan başlatılan satın alma (iOS 16.4+).** Kullanıcı App Store ürün sayfasındaki tanıtılan bir uygulama içi ürüne ya
da win-back teklifine dokunduğunda StoreKit bir `PurchaseIntent` iletir. `configure` çağrısına dinleyici vermezseniz yerel SDK
satın almayı hemen tamamlar, Monaryo'da doğrular ve `customerInfoFlow` ile bildirir (varsayılan davranış; kod gerekmez).
Dinleyici verirseniz model "ertele ve bildir"dir: iOS köprüsü niyeti ürün kimliğiyle saklar, satın almayı erteler ve
`purchaseIntentListener` ile bildirir; siz hazır olduğunuzda `Monaryo.purchase(intent)` ile başlatırsınız.

```kotlin
Monaryo.configure(
    apiKey = "mpk_ornek_anahtar",
    purchaseIntentListener = { intent ->          // StorePurchaseIntent: productIdentifier, winBackOfferIdentifier
        appState.holdPurchaseIntent(intent)       // ör. oturum açılana ya da karşılama bitene dek bekletin
    },
)

// Uygun anda (hemen satın almak için dinleyicinin içinde bir eşyordam başlatıp aynı çağrıyı yapın):
val result = Monaryo.purchase(intent)
```

Karar yerel işleyiciye geri döndürülmez: işleyicinin ortak kodun yanıtını beklerken askıda kalmaması için satın alma her zaman
ertelenir ve tamamlamak uygulamaya bırakılır. Niyet başarılı satın almaya dek saklanır (kullanıcı iptal ederse aynı `intent`
ile yeniden deneyebilirsiniz) ve yeniden yapılandırmada silinir; saklı niyet yoksa `product_not_available` fırlatılır. Dinleyici
herhangi bir iş parçacığında çağrılabilir. Gözlemci kipinde ve Test Store'da yerel SDK bu satın almaları dinlemez. Android'de
dinleyici hiç çağrılmaz ve `purchase(intent)` `unsupported_platform` fırlatır.

**Play uygulama içi iletileri (Android).** `Monaryo.showInAppMessages()` Play'in işlemle ilgili iletilerini gösterir: aboneliğin
ödemesi reddedildiğinde kullanıcı ödeme yöntemini uygulamadan çıkmadan düzeltebilir; düzeltirse satın almalar yeniden bildirilir
ve `customerInfoFlow` güncellenir. Ana ekran öne geldiğinde (`onResume`) çağırın; öndeki `Activity` otomatik kullanılır. Askıya
alınan bir işlev değildir ve hata fırlatmaz; yapılandırmadan önce, Test Store ve Amazon kipinde bir şey yapmaz.

**App Store iletileri (iOS 16+, 1.4.2).** StoreKit ödeme sorunu, fiyat artışı onayı ve win-back iletilerini uygulama öne gelince
kendisi gösterir. İletinin uygunsuz bir anda açılmasını önlemek için `configure` sonrasında bir kez `Monaryo.deferStoreMessages()`
çağırın; iletiler bekletilir ve iOS'ta `Monaryo.showInAppMessages()` bekleyenleri gösterir. Android'de `deferStoreMessages()` bir şey yapmaz.

**Satın almanın aboneye bağlanması (sözleşme 7.6).** Yerel SDK her satın almada iOS'ta `appAccountToken`, Android'de
`obfuscatedAccountId` gönderir; uygulama dışında tamamlanan satın almalar (teklif kodu, onay bekleyen ödeme) mağaza bildirimiyle
doğru aboneye yazılır. Gözlemci kipinde satın almayı kendi kodunuzla yapıyorsanız aynı değerleri ortak koddaki saf yardımcılarla
üretin:

```kotlin
Monaryo.appAccountToken("user_42")      // "573baabb-5ca4-5a23-b3a1-18d027eadd8d" (StoreKit appAccountToken)
Monaryo.obfuscatedAccountId("user_42")  // "573baabb5ca42a23f3a118d027eadd8dc9bed70e40708a1b1ed9410b00feed0e" (Play)
```

İkisi de `appUserId`'nin (UTF-8) SHA-256 özetinden türetilir, yapılandırma gerektirmez ve yerel SDK'larla aynı sonucu verir.
Android'de açılışta ve uygulama öne geldiğinde Play satın almalarının yeniden taranması ve bildirilemeyen satın almaların
yeniden gönderilmesi yerel SDK'da otomatiktir.

### Sunucuya ulaşılamazken geçici hak

Satın alma tamamlandığında Monaryo sunucusuna ulaşılamıyorsa (ağ hatası ya da `5xx`) SDK, App Store ya da Google Play işlemini cihazda doğrulayıp hakkı
geçici olarak açar. `purchase` hata vermez ve dönen hakta `isProvisional` `true` olur: cihazda doğrulandı, sunucu henüz onaylamadı.

```kotlin
Monaryo.configure(apiKey = "mpk_ornek_anahtar", offlinePurchaseAccess = true) // false: kapalı

if (info.hasProvisionalEntitlements) showPendingNote() // "satın almanız onaylanıyor" notu
```

- **Süre:** en çok 3 gün; ürünün süresi ya da mağazadaki bitiş daha erkense o an. `expiresAt` bu anı gösterir.
- **Sunucu dönünce** işlem kendiliğinden gönderilir ve sunucunun yanıtı geçerli olur. Sunucu reddederse ya da mağaza iade bildirirse
  hak hemen kapanır.
- **Açılmadığı durumlar:** sunucunun açık reddi (`4xx`), bekleyen ödeme, iade, tüketilebilir ürün, başka kullanıcının işlemi, test/canlı
  ortam karışması ve ürün-hak eşlemesi cihaza hiç inmemiş uygulama. Eşleme teklifler okununca imzalı olarak gelir.
- **Varsayılan:** `informational` kipinde açık, `enforced` kipinde kapalı. `enforced` yalnız sunucunun imzaladığı hakka güvenir; geçici hakkı
  isterseniz `true` verin. `disabled` kipinde, gözlemci kipinde ve Test Store'da her zaman kapalıdır.
- Geçici hak varken `verification` `verified` olmaz. Sunucunuzda açtığınız içerik için hakkı sunucudan doğrulayın: geçici hak sunucuda görünmez.
- Geri yükleme ve cüzdan bakiyesi kapsam dışıdır; ikisi de sunucu yanıtı ister.
- Amazon Appstore'da yoktur: cihazda doğrulanabilen mağaza işlemi bulunmaz.

Kuralların tamamı: [sözleşme 7.7](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

### Apple Ads kaynağı

İndirmenin hangi Apple Ads kampanyasından geldiğini müşteri kaydına yazar. Yalnız siz çağırınca çalışır; SDK kendiliğinden jeton toplamaz.

```kotlin
val status = Monaryo.collectAppleAdsAttribution() // PENDING, ATTRIBUTED, NOT_ATTRIBUTED, UNKNOWN
```

- İlk açılışta bir kez çağırın. Sonuç genellikle birkaç saniyede sunucuda yazılır; sonucu bilinen müşteride yeni istek Apple'a gitmez.
- Müşterinin `$appleAds…` özniteliklerinde kampanya, reklam grubu, anahtar kelime ve reklam **kimlikleri** görünür; kitlelerde ve kaynak
  kırılımında kullanılır. Adlar Apple Ads hesabının bağlanmasını ister ve bu sürümde yoktur.
- App Tracking Transparency izni gerekmez; izin verilmişse Apple etkileşim tarihini de gönderir. Verinin kullanımını App Privacy
  yanıtlarınızda siz bildirirsiniz.
- iOS 14.3 ve macOS 11.1 gerekir. Jeton alınamazsa `apple_ads_unavailable` döner. iOS dışında `unsupported_platform` döner.

Ayrıntı: [sözleşme 3.15](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

### Hata kodları

`MonaryoException.code`, `MonaryoErrorCode` sabitlerinden biridir: sunucu kodları sözleşme bölüm 1 ile aynıdır
(`invalid_api_key`, `rate_limited`, `test_store_disabled`, `offer_not_eligible` …); istemci kodları Unity, React
Native ve Capacitor sarmalayıcılarıyla ortaktır (`configuration_error`, `secret_key_not_allowed`,
`invalid_app_user_id`, `not_configured`, `native_module_unavailable`, `network_error`, `unexpected_response`,
`purchase_cancelled`, `payment_pending`, `purchase_in_progress`, `product_not_available`, `store_error`,
`presentation_unavailable`, `paywall_not_available`, `signature_verification_failed` …). Yerel SDK'ların farklı
adlandırdığı kodlar tek tipe çevrilir (ör. Swift `invalid_configuration` → `configuration_error`, Kotlin
`store_problem` → `store_error`); ham kod `nativeCode` alanında kalır. `status`, `traceId`, `detail` ve `fields`
sunucu hatalarında doludur; `userCancelled` ve `isRetryable` yardımcılarıyla dallanabilirsiniz. Mağaza kaynaklı hatalarda
`failureReason` ve `storeCode` da doludur (1.4.0; bkz. yukarıdaki bölüm).

## Amazon Appstore

Fire tablet, Fire TV ve Amazon Appstore'dan dağıtılan Android yapıları için isteğe bağlı destek (Amazon Appstore SDK 3.0.9).
Varsayılan mağaza Google Play'dir. Amazon ve Google Play için ayrı yapı çıkarın; mağaza yapılandırmayla seçilir, cihazdan tahmin
edilmez. **iOS'ta ve web'de Amazon Appstore yoktur.** iOS'ta `androidStore` yok sayılır, `recordAmazonPurchase` `unsupported_platform` verir.

1. Android uygulama modülüne (ya da `androidMain`) isteğe bağlı artifact'i ekleyin:

   ```kotlin
   implementation("com.monaryo:monaryo-android-amazon:1.5.0")
   ```
2. `AppstoreAuthenticationKey.pem` dosyasını indirin (Amazon Developer Console > My Apps > uygulama > Additional information > **View public key**) ve `app/src/main/assets/` altına koyun. Dosya yoksa Amazon satın almayı başlatmaz; logcat `DATA_AUTH_KEY_LOAD_FAILURE` yazar.
3. Monaryo konsolunda Amazon SKU'larını ürün olarak ekleyip paketlere bağlayın (abonelikte dönem SKU'su) ve paylaşılan anahtarı girin: `docs/amazon-appstore.md`.
4. Mağazayı yapılandırmada seçin:

```kotlin
Monaryo.configure(apiKey = "mpk_…", androidStore = AndroidStore.AMAZON)
```

Teklifler, yerleşimler, satın alma, geri yükleme, müşteri bilgisi, paywall ve Customer Center aynı API ile çalışır. Amazon'a özgü
davranış:

- **Teslim:** `notifyFulfillment` yalnız Monaryo fişi Amazon'da doğruladıktan sonra çağrılır; `consumableProductIds` gerekmez.
  Geçici hatayla gönderilemeyen fiş açılışta ve uygulama öne her geldiğinde yeniden gönderilir.
- **Bekleyen satın alma** (Amazon Kids ebeveyn onayı, yalnız tek seferlik ürünler): `payment_pending`. Amazon onayı bildirmez; hak,
  uygulama yeniden öne geldiğinde açılır.
- **Vazgeçme:** Amazon vazgeçmeyi başarısız satın almadan ayırmaz; ikisi de `purchase_cancelled` olur.
- **Fiyat:** Amazon yalnız yerel fiyat metni verir. Sayısal fiyat ve para birimi metinden kesin çıkarılabiliyorsa dolar ve satın
  almayla gönderilir; çıkarılamıyorsa boş kalır, metin yine gösterilir.
- **Plan değişimi:** yalnız `AUTOMATIC` (hemen) ve `DEFERRED` (dönem sonunda); öteki kipler `validation_failed`. Amazon bu özelliği seçilmiş iş ortaklarına
  Amazon temsilcisi üzerinden açar; açık değilse `billing_unavailable`.
- **Teklifler:** deneme ve tanıtım fiyatı uygun kullanıcıya kendiliğinden uygulanır. Teklif seçerek satın alma ve teklif kodu
  `offer_not_supported` verir.
- **Gözlemci kipi:** Amazon SDK'sı ve dinleyicisi uygulamanındır, `monaryo-android-amazon` gerekmez. Fişi
  `Monaryo.recordAmazonPurchase(receiptId, amazonUserId, priceMicros, currency)` ile bildirin, `notifyFulfillment`'ı başarılı yanıttan sonra
  kendiniz çağırın. Geri yükleme ve `syncPurchases` bu kipte `observer_mode_enabled` verir; paketler fiyatsız gelir.
- **Yönetim:** Amazon abonelik yönetim adresi vermez. Customer Center, aboneliğin Amazon hesabından yönetildiğini yazar.

Sınama: cihaza Amazon App Tester kurun, Developer Console'dan indirdiğiniz `amazon.sdktester.json` dosyasını `/sdcard/` altına kopyalayın
ve sandbox kipini açın. App Tester fişini yalnız Monaryo'daki **sandbox** uygulaması kabul eder.

```bash
adb push amazon.sdktester.json /sdcard/amazon.sdktester.json
adb shell setprop debug.amazon.sandboxmode debug   # kapatmak için: none
```

## Mimari

```
monaryo-kmp/src/commonMain      Genel API (Monaryo), modeller, hata kodları, doğrulama, JSON çözme, NativeBridge
monaryo-kmp/src/androidMain     AndroidNativeBridge → com.monaryo; MonaryoKmpInitProvider (bağlam + etkin Activity)
monaryo-kmp/src/iosMain         IosNativeBridge → cinterop → monaryo_kmp_invoke
monaryo-kmp/src/nativeInterop   C başlığı (MonaryoKMPBridge.h) ve cinterop tanımı
ios-bridge/                     MonaryoKMPBridge Swift paketi: @_cdecl C arayüzü → MonaryoSwift
```

Köprü protokolü Unity sarmalayıcısıyla aynıdır: her çağrı `(requestId, method, argsJson)` olarak gider, sonuç
`(requestId, success, json)` olarak döner; `CustomerInfo` değişiklikleri ayrı bir olayla gelir. Günlük düzeyi ve uygulama içi
iletiler gibi sonucu beklenmeyen çağrılar aynı kanaldan `requestId = 0` ile gider. iOS'ta akışın bildirim izni istekleri ve
App Store'dan başlatılan satın almalar ayrı C geri çağrılarıyla (`monaryo_kmp_set_flow_notifications_callback`,
`monaryo_kmp_set_purchase_intent_callback`) bildirilir.

## Gizlilik bildirimi (iOS)

`PrivacyInfo.xcprivacy`, `MonaryoKMPBridge` paketinin bağımlılığı olan MonaryoSwift'in
`MonaryoSwift_MonaryoSwift.bundle` kaynak paketiyle uygulamaya girer. Bildirilen veri türleri ve sizin eklemeniz gereken isteğe
bağlı öznitelikler [MonaryoSwift README](https://github.com/monaryo/monaryo/blob/main/sdks/swift/README.md#gizlilik-bildirimi-privacy-manifest) tablosundadır.

## Sınırlar

- Web ödemesi (Stripe, Paddle, iyzico; sözleşme 3.11) bu SDK'da başlatılmaz: mobil uygulamada dijital ürünler için mağazanın satın alması gerekir. Web'de alınan haklar `CustomerInfo`'da görünür (`store`: `STRIPE`, `PADDLE`, `IYZICO`); Customer Center bu aboneliklerde mağazayı "Web" gösterir ve nereden yönetileceğini yazar. Web için `@monaryo/sdk` kullanın; gizli anahtarı (`msk_`) uygulamaya koymayın.
- Yalnız Android ve iOS hedefleri vardır; JVM (masaüstü), JS/Wasm ve macOS hedefi yoktur.
- iOS'ta ortak modülün framework'ü **statik** olmalı ve `MonaryoKMPBridge` paketi uygulama hedefine eklenmelidir.
  `ios-bridge` paketi MonaryoSwift'e depodaki göreli yolla (`../../swift`) bağlıdır; klasör yerleşimi korunmalıdır.
  Kotlin kitaplığı Maven Central'den gelir, köprü paketi ise depo kopyasından eklenir.
- Android artefaktı `com.monaryo:monaryo-android:1.5.0` bağımlılığını bildirir; iki paket de Maven Central'dedir.
- Paywall ve Customer Center yalnız modal olarak sunulur; Compose / SwiftUI bileşeni olarak gömmek için yerel SDK'lar
  doğrudan kullanılmalıdır.
- Android'de satın alma ve sunum için öndeki bir `Activity` gerekir; yoksa `store_error` / `presentation_unavailable`
  döner. `MonaryoKmpInitProvider` manifestten kaldırılırsa `configure`, `configuration_error` fırlatır.
- Zamanlar `Long` (epoch milisaniye) olarak verilir.
- Kotlin `Monaryo` nesnesi Swift'e ortak modülün framework'üyle aktarılır; aynı Swift dosyasında MonaryoSwift'in
  `Monaryo` sınıfını da kullanıyorsanız modül adıyla niteleyin.

## Geliştirme

```sh
cd sdks/kotlin-multiplatform

# Android derlemesi, lint ve birim testleri (commonTest + androidUnitTest, JVM'de)
./gradlew :monaryo-kmp:assemble :monaryo-kmp:lintDebug :monaryo-kmp:testDebugUnitTest

# iOS hedefleri (cinterop dahil) ve ortak testlerin simülatörde çalıştırılması
./gradlew :monaryo-kmp:compileKotlinIosArm64 :monaryo-kmp:compileKotlinIosSimulatorArm64 :monaryo-kmp:compileKotlinIosX64
./gradlew :monaryo-kmp:iosSimulatorArm64Test

# Swift köprü paketi: macOS'ta derleme + XCTest, ardından iOS simülatörü için derleme
cd ios-bridge
swift build && swift test
xcodebuild -scheme MonaryoKMPBridge -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/xcode build
cd ..

# Uçtan uca köprü testi: Kotlin → C → Swift köprüsü → MonaryoSwift (yukarıdaki xcodebuild çıktısıyla bağlanır)
./gradlew :monaryo-kmp:iosSimulatorArm64Test \
  -PmonaryoKmpBridgeProducts="$PWD/ios-bridge/.build/xcode/Build/Products/Debug-iphonesimulator"
```

Birim testleri sahte bir `NativeBridge` ile çalışır; iOS test ikilisinde köprü simgelerinin tanımsız kalmasına
bağlayıcı seçeneğiyle izin verilir. Android SDK konumu `local.properties` (`sdk.dir=…`) ya da `ANDROID_HOME` ile
verilir.
