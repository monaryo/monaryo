# Monaryo Android SDK

English: [README.en.md](README.en.md)

`com.monaryo:monaryo-android`, Monaryo abonelik ve uygulama içi satın alma altyapısının Android (Kotlin) istemcisidir.
Google Play Billing Library 8 üzerinde çalışır, satın almaları Monaryo sunucusunda doğrulatır ve kullanıcının haklarını (entitlements) sunar.

- En düşük Android sürümü: API 24 (Android 7.0)
- Play Billing Library: 8.3.0
- Kotlin coroutines ve `Flow`
- Yerel paywall ve Customer Center için Jetpack Compose (BOM 2025.06.01: ui/foundation 1.8.3, material3 1.3.2) ve `androidx.activity:activity-compose` 1.8.2
- İmzalı yanıt doğrulaması (Ed25519) için Google Tink `com.google.crypto.tink:tink-android` 1.24.0
- Sürüm geçmişi: [CHANGELOG.md](CHANGELOG.md)

## Kurulum (Gradle)

`settings.gradle.kts` içinde `google()` ve `mavenCentral()` depolarının tanımlı olduğundan emin olun, ardından uygulama modülüne bağımlılığı ekleyin:

```kotlin
dependencies {
    implementation("com.monaryo:monaryo-android:1.5.0")
}
```

SDK, `INTERNET` iznini ve Play Billing'in `BILLING` iznini kendi manifestiyle getirir; ek izin gerekmez.

## Yapılandırma

`Application.onCreate` içinde bir kez yapılandırın. Yalnız **herkese açık anahtar** (`mpk_`) kullanılabilir; gizli anahtar (`msk_`) verilirse `MonaryoException` (`invalid_api_key`) fırlatılır.

```kotlin
class App : Application() {
    override fun onCreate() {
        super.onCreate()
        Monaryo.configure(
            context = this,
            apiKey = "mpk_live_xxxxxxxx",
            appUserId = null,                       // verilmezse kalıcı anonim kimlik ($anon:<uuid>) kullanılır
            baseUrl = null,                         // varsayılan https://api.monaryo.com; yerelde "http://10.0.2.2:8080"
            consumableProductIds = setOf("coins_100"), // satın alındıktan sonra tüketilecek tek seferlik ürünler
            entitlementVerification = EntitlementVerificationMode.INFORMATIONAL, // DISABLED | INFORMATIONAL | ENFORCED
            signingPublicKeys = emptyList(),        // isteğe bağlı gömülü Ed25519 açık anahtarları (base64)
            useTestStore = false,                   // true: satın almalar Test Store'a gider, Play çağrılmaz
        )
    }
}
```

Sonrasında örneğe her yerden `Monaryo.shared` ile erişilir.

> Yerel geliştirmede `http://` adresi kullanacaksanız uygulamanızın ağ güvenliği yapılandırmasında açık metin trafiğine izin vermeniz gerekir.

## Kullanım

### Haklar (CustomerInfo)

```kotlin
lifecycleScope.launch {
    val info = Monaryo.shared.getCustomerInfo()
    if (info.isEntitlementActive("premium")) showPremium()
}
```

- Son başarılı yanıt cihazda saklanır ve **5 dakika** boyunca ağa gidilmeden döndürülür. `getCustomerInfo(forceRefresh = true)` önbelleği atlar.
- Ağ yoksa ya da sunucu geçici olarak yanıt vermiyorsa (ağ hatası, `429`, `5xx`) önbellekteki son değer döner.

Değişiklikleri dinlemek için:

```kotlin
lifecycleScope.launch {
    Monaryo.shared.customerInfoFlow.filterNotNull().collect { info ->
        premiumBadge.isVisible = info.isEntitlementActive("premium")
    }
}
```

### Teklifler ve fiyatlar

```kotlin
val offerings = Monaryo.shared.getOfferings()
val annual = offerings.current?.annual            // $annual paketi
annual?.let { priceLabel.text = it.formattedPrice } // Play'den gelen yerel fiyat
```

- Abonelikte Monaryo'daki Google ürün kimliği `productId:basePlanId` biçimindedir (örn. `premium_annual:annual-base`). SDK ilgili temel planı bulur; `Package.productDetails`, `basePlanId`, `offerToken`, `formattedPrice`, `priceMicros`, `currencyCode` ve `billingPeriod` alanlarını doldurur.
- Varsayılan teklif: Play'in aboneye sunduğu (uygun olduğu) temel plan teklifleri arasından önce **en uzun ücretsiz denemeli** teklif, yoksa **en düşük giriş fiyatlı** teklif, o da yoksa temel planın kendisi seçilir. Seçilen teklif `Package.offerId`, deneme süresi `freeTrialPeriod` (ISO 8601, ör. `P7D`), ücretli giriş fazı `introductoryPrice` ile verilir; satın almada aynı `offerToken` kullanılır. Play Console'da `monaryo-ignore-offer` etiketi verilen teklifler varsayılan olarak seçilmez (örn. yalnız `purchase(activity, package, offer)` ile kullanılacak geliştirici teklifleri).
- Tek seferlik ürünlerde yalnız `productId` kullanılır.
- Play'de bulunamayan paketler listeye alınmaz.

- İstekte deney hedef kitlesi için cihaz bölgesi (`country`, ör. `TR`) ve uygulama sürümü (`appVersion`, `versionName`) gönderilir.
- Son başarılı yanıt (paywall belgesiyle) cihazda saklanır; ağ yoksa ya da sunucu geçici olarak yanıt vermiyorsa saklanan yanıt kullanılır.
- Konsolda teklife bir paywall yayınlandıysa `Offering.paywall` doludur (`id`, `version`, `experimentId`, `variant`, `document`); abone bir deneye atandıysa `Offerings.experiment` döner. Alanlar yoksa davranış eskisiyle aynıdır.

### Yerel paywall (Jetpack Compose)

```kotlin
@Composable
fun PremiumScreen(offering: Offering, onClose: () -> Unit) {
    Paywall(
        offering = offering,
        onPurchaseCompleted = { result -> if (result.customerInfo.isEntitlementActive("premium")) onClose() },
        onRestoreCompleted = { info -> if (info.isEntitlementActive("premium")) onClose() },
        onDismiss = onClose,
        onError = { e -> Log.w("Paywall", "Paywall: ${e.code}") },
    )
}
```

- Paywall bir `Activity` içinde çizilmelidir; CTA `Monaryo.purchase`, "Satın alımları geri yükle" `restorePurchases` akışını çağırır. Koşullar ve Gizlilik bağlantıları sistem tarayıcısında açılır.
- Geri tuşu: `onDismiss` verildiyse sistem geri tuşu/hareketi kapatma düğmesiyle aynıdır (`paywall_close` olayı + `onDismiss`). `onDismiss` verilmezse geri tuşu uygulamanın gezinmesine bırakılır (paywall kaldırılınca yine `paywall_close` gider). Satın alma ya da geri yükleme sürerken geri tuşu yok sayılır.
- Fiyat, dönem, aylık karşılık, deneme süresi ve ürün adı Play `ProductDetails`'ten yerelleştirilerek `{{price}}`, `{{period}}`, `{{pricePerMonth}}`, `{{trialDays}}`, `{{productName}}` yer tutucularına yerleşir. Deneme süresi paketin seçili **teklifinin** fiyatı sıfır olan fazından okunur; seçili pakette ücretsiz deneme varsa CTA `trialTextKey` metnini kullanır ve satın alma aynı teklif jetonuyla yapılır.
- Yerel ayar: cihazın tam etiketi (`pt-BR`) → dil (`pt`) → `defaultLocale`; eksik anahtar `defaultLocale`'den alınır. `ar`, `fa`, `he`, `ur`, `ps`, `sd`, `yi`, `dv`, `ug` sağdan sola çizilir. Açık/koyu palet cihaz temasını izler.
- Olaylar (`POST /sdk/v1/events`): görününce `paywall_impression`, satın almadan kapanınca `paywall_close`, CTA'da `purchase_started`. Olaylar cihazda kalıcı kuyruğa alınır (en çok 100), ağ gelince aynı `id` ile yeniden gönderilir.
- Paywall çizilemezse hiçbir şey çizilmez ve `onError` çağrılır: teklifte paywall yok (`paywall_not_available`), belge SDK'nın tanımadığı şema sürümünde (`MonaryoException.UnsupportedPaywallSchema`, `unsupported_paywall_schema`), belge bozuk (`invalid_paywall`) ya da paketlerin hiçbiri Play'de yok (`paywall_no_packages`). Play'de bulunamayan paketler tek tek atlanır.
- Erişilebilirlik: yazılar `sp` ile sistem yazı boyutunu izler; paket seçenekleri ekran okuyucuya radyo düğmesi ve seçili durumuyla bildirilir; `altKey` olmayan görseller dekoratif sayılır.
- Geri sayım, video, karusel ve plan sekmeleri (1.4.0): süreli sayaç ilk gösterimde başlar, cihazda saklanır ve bitince yeniden başlamaz; belge öyle isterse paketler, satın alma ve olaylar başka bir teklife geçer. Sessiz video kendiliğinden başlar; sesli video, kapatılmış sistem animasyonları ve Veri Tasarrufu kullanıcının dokunmasını bekler. Karusel, kullanıcı dokununca, animasyonlar kapalıyken ve TalkBack açıkken kendiliğinden ilerlemez. Video için sistemin `MediaPlayer`'ı kullanılır.
- Görünürlük koşulları (1.4.0): bileşenler denemeye, pakete, sekmeye, platforma (`android`), dile, ülkeye (teklif isteğinde gönderilen), geri sayıma ve özel değişkenlere göre gizlenebilir. Tanınmayan bileşen atlanır, tanınmayan koşul sağlanmamış sayılır.
- Çıkış teklifi (1.4.0): konsolda tanımlandıysa kullanıcı satın almadan kapatınca (düğme ya da geri tuşu) paywall yerinde ikinci ekranla değişir; `onDismiss` o ekran kapanınca çağrılır. Sıklık sınırı cihazda tutulur, ikinci ekranın olayları `exitOffer: true` taşır. Satın alma ya da hak açan geri yüklemeden sonra gösterilmez.
- Çıkış anketi (1.5.0): belgede `exitSurvey` varsa kullanıcı satın almadan kapatınca (varsa çıkış teklifi de satın alınmadan kapandıktan sonra) "neden?" sorusu alt sayfada (`ModalBottomSheet`) sorulur. Sıklık (`session`: uygulama açıldığından beri bir kez; `days`: bu cihazda o kadar günde bir kez, paywall kimliğiyle saklanır) ve `sampleRate` (uygun kapatmaların yüzdesi, her kapatmada rastgele) cihazda uygulanır. Seçilen yanıt `paywall_survey_response` olayıyla (`surveyOption` = seçeneğin kimliği, ana paywall'un alanlarıyla) gönderilir; "Geç", dışına dokunma ya da geri tuşu olay üretmez. `onDismiss` anket kapanınca bir kez çağrılır. Soru ve seçenekler belgeden, "Geç" SDK'nın 30 dilinden gelir; seçenekler düğmedir, odak soruya gelir, sağdan sola dillerde aynalanır. `presentPaywall` de aynı davranışı izler.

Metinlerdeki `{{custom.ad}}` yer tutucularının değerlerini paywall'u göstermeden önce verin; verilmeyende belgenin varsayılan metni yazılır. Değerler düz metindir (en çok 200 karakter), yalnız bellekte tutulur, sunucuya gönderilmez ve `logOut()` ile silinir:

```kotlin
Monaryo.shared.setPaywallVariables(mapOf("firstName" to "Ada", "plan" to "pro"))
```

Kendi satış ekranınızı çiziyorsanız paywall olaylarını siz bildirin (teklifte paywall yoksa olay üretilmez):

```kotlin
Monaryo.shared.trackPaywallEvent(PaywallEventType.PAYWALL_IMPRESSION, offering)
Monaryo.shared.trackPaywallEvent(PaywallEventType.PURCHASE_STARTED, offering, packageId = annual.identifier)
Monaryo.shared.trackPaywallEvent(PaywallEventType.PAYWALL_CLOSE, offering)
```

### Satın alma

```kotlin
try {
    val result = Monaryo.shared.purchase(activity, annual)
    if (result.customerInfo.isEntitlementActive("premium")) showPremium()
} catch (e: MonaryoException.PurchaseCancelled) {
    // kullanıcı vazgeçti
} catch (e: MonaryoException.PurchasePending) {
    // ödeme beklemede; tamamlanınca SDK otomatik bildirir, customerInfoFlow güncellenir
} catch (e: MonaryoException) {
    Log.w("Paywall", "Satın alma başarısız: ${e.code} (trace ${e.traceId})")
}
```

Akış:
1. Play satın alma ekranı açılır.
2. Başarılıysa işlem `POST /sdk/v1/purchases` ile Monaryo'ya gönderilir (`isSubscription` paket tipine göre ayarlanır).
3. **Onaylama (acknowledge) Monaryo sunucusunda yapılır**; SDK istemci tarafında onaylamaz.
4. `consumableProductIds` içindeki tek seferlik ürünler, Monaryo `200` döndükten **sonra** `consumeAsync` ile tüketilir.

Uygulama açıkken akış dışında tamamlanan işlemler (örneğin beklemedeki ödemeler) ve önceki oturumdan kalan onaylanmamış işlemler otomatik olarak Monaryo'ya bildirilir.

- **Öne gelince tarama:** uygulama her öne geldiğinde (en sık dakikada bir) Play satın almaları `queryPurchasesAsync` ile yeniden
  taranır; arka plandayken tamamlanan ödeme ya da kullanılan promosyon kodu uygulama yeniden başlatılmadan bildirilir.
- **Bekleyen ödemeler:** tek seferlik ürünlerde ve ön ödemeli (prepaid) abonelik planlarında etkindir. Ödeme tamamlanana kadar
  `purchase_pending` alırsınız; hak, ödeme tamamlanınca açılır.
- **Bildirilemeyen satın almalar:** Monaryo'ya ağ ya da sunucu hatası yüzünden gönderilemeyen satın alma cihazda saklanır (en çok
  50 kayıt, 30 gün) ve sonraki açılışta ya da öne gelişte yeniden gönderilir; sunucu kabul edince ya da kalıcı olarak reddedince silinir.
- **Satın alma olayları:** her satın alma ve geri yükleme denemesinin sonucunu (`purchase_completed`, `purchase_cancelled`,
  `purchase_pending`, `purchase_failed`, `restore_completed`, `restore_failed`) SDK kendisi bildirir; sizin bir şey çağırmanız
  gerekmez. Olaylar paywall olaylarıyla aynı kuyruğu kullanır, çevrimdışıyken saklanır ve satın alma sonucunu etkilemez. Gözlemci
  kipinde gönderilmez.

### Uygulama içi iletiler (Play)

```kotlin
override fun onResume() {
    super.onResume()
    Monaryo.shared.showInAppMessages(this)
}
```

Aboneliğin ödemesi reddedildiğinde Play, kullanıcıya ödeme yöntemini uygulamadan çıkmadan düzeltebileceği bir ileti gösterir.
Gösterilecek ileti yoksa hiçbir şey olmaz. Kullanıcı ödemeyi düzeltirse abonelik yeniden Monaryo'ya bildirilir ve
`customerInfoFlow` güncellenir. Yöntem hata fırlatmaz; Test Store ve Amazon kipinde bir şey yapmaz.

### Satın alımları geri yükleme

```kotlin
val info = Monaryo.shared.restorePurchases()
```

Cihazdaki tüm geçerli abonelik ve tek seferlik işlemler tek tek Monaryo'ya gönderilir, son `CustomerInfo` döndürülür. Test Store kipinde `CustomerInfo` sunucudan zorla yenilenir.

### Plan değişimi (yükseltme ve düşürme)

```kotlin
Monaryo.shared.changeSubscription(activity, annual)
// Kipi kendiniz seçin; birden fazla etkin abonelik varsa eskisini de bildirin:
Monaryo.shared.changeSubscription(activity, annual, SubscriptionReplacementMode.DEFERRED, oldProductId = "premium_monthly")
```

- **Google Play:** eski satın alma jetonu cihazdan otomatik bulunur. Sunucu eski aboneliği kapatır, haklar çakışmaz. Dönem
  sonuna ertelenen değişimde dönen `CustomerInfo` o ana dek eski ürünü gösterir. Değiştirilecek abonelik yoksa
  `no_active_subscription`, birden fazlaysa ve eski ürün verilmediyse `validation_failed` döner.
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
Monaryo.configure(this, apiKey = "mpk_…", observerMode = true)

// PurchasesUpdatedListener içinde; onaylama (acknowledge) ve tüketme sizde kalır.
Monaryo.shared.recordPurchase(purchase, presentedOfferingId = "default")
```

- SDK işlemi bitirmez, onaylamaz (acknowledge) ve tüketmez; sunucu da Play onayını size bırakır. Play, üç gün içinde
  onaylanmayan satın almayı iade eder.
- Tüketilebilir ürünü `recordPurchase` başarıyla döndükten **sonra** bitirin ya da tüketin; bitirilen ürün cihazda bulunamaz.
- `recordPurchase` ağ ya da sunucu hatasıyla başarısız olursa SDK kaydı saklar ve sonraki açılışta ya da öne gelişte kendisi yeniden
  gönderir; satın almayı o sırada onaylamış olmanız bildirimi engellemez.
- Bu sürümün ilk açılışında bir kez `syncPurchases()` çağırarak var olan aboneleri aktarın.
- Satın alma, plan değişimi ve hazır paywall `observer_mode_enabled` verir. `recordPurchase` kip kapalıyken `observer_mode_required`
  verir. `observerMode`, `useTestStore` ile birlikte kullanılamaz.

### Yerleşimler (placement)

Aynı uygulamanın farklı yerlerinde (ör. ilk açılış, ayarlar) hangi teklifin ve paywall'un gösterileceğini konsoldan seçin:

```kotlin
val offerings = Monaryo.shared.getOfferings("onboarding")

PlacementPaywall(placement = "onboarding", onDismiss = onClose) // Compose
Monaryo.shared.presentPaywallForPlacement(activity, "onboarding") // modal
```

Geçerli teklif, konsolda bu yerleşime atanmış tekliftir. Son başarılı yanıt yerleşim başına saklanır (en çok 20) ve ağ yoksa
kullanılır; önbelleği olmayan yerleşim genel teklife düşmez. Paywall olayları yerleşimle birlikte raporlanır. Yerleşimsiz
çağrılar eskisi gibi çalışır.

### Karşılama akışları (onboarding flows)

Konsolda yayınlanan karşılama akışını (`contracts/flow-v1.json`) tam ekran gösterir (1.3.0):

```kotlin
Monaryo.shared.presentFlow(
    activity,
    "onboarding",
    FlowOptions(onRequestNotifications = { activity, completion ->
        // İzni uygulama ister (ör. POST_NOTIFICATIONS) ve sonucu bildirir.
        requestNotificationPermission(activity) { granted -> completion.complete(granted) }
    }),
) { result ->
    when (result) {
        is FlowPresentationResult.Finished ->
            if (result.result.status == FlowStatus.COMPLETED) save(result.result.answers) // {goal=[fitness]}
        is FlowPresentationResult.Error -> Log.w("Monaryo", result.error.code) // uygulama kendi ilk ekranıyla sürer
    }
}

// Jetpack Compose ağacında çizmek için:
val flow = Monaryo.shared.getFlow("onboarding")
Flow(flow = flow, onFinish = { result -> onboarded = true })
// 1.4.2: flow.documentJson, belgeyi sunucunun gönderdiği haliyle JSON metni olarak verir; kendi görünümünüz için.
```

Ekran ve yanıt olaylarını (`flow_viewed`, `flow_screen_viewed`, `flow_answer`, `flow_completed`, `flow_dismissed`) SDK gönderir.
Bir soru öznitelik anahtarı tanımlıyorsa yanıtı sunucu abone özniteliği olarak yazar; ayrı `setAttributes` çağrısı gerekmez.
SDK bildirim izni istemez: akıştaki `requestNotifications` eyleminde `FlowOptions.onRequestNotifications` çağrılır, verilmezse akış hemen sürer.
SDK'nın tanımadığı bileşen türleri atlanır; `showPaywall` eylemi yerleşimin paywall'unu açar.
`presentFlow` dinleyicisi ana iş parçacığında bir kez çağrılır; akış indirilemez ya da açılamazsa `Error` döner (ör. `flow_not_found`).
`getFlow` aynı hataları `MonaryoException` olarak fırlatır. `onOpenUrl` verilmezse bağlantılar sistem tarayıcısında açılır.

### İmzalı yanıtlar (trusted entitlements)

Monaryo `/sdk/v1/*` yanıtlarını Ed25519 ile imzalar (sözleşme 3.7). SDK her isteğe rastgele bir `X-Monaryo-Nonce` ekler ve yanıt imzasını doğrular:

```kotlin
val info = Monaryo.shared.getCustomerInfo()
when (info.verification) {
    VerificationResult.VERIFIED -> Unit                  // yanıt Monaryo'dan değiştirilmeden geldi
    VerificationResult.FAILED -> Log.w("Monaryo", "imza doğrulanamadı")
    VerificationResult.NOT_REQUESTED -> Unit             // doğrulama kapalı ya da eski önbellek
}
```

- `INFORMATIONAL` (varsayılan): sonuç `CustomerInfo.verification` alanına yazılır, haklar yine döner.
- `ENFORCED`: güvenilmez yanıtta (teklifler dahil) `MonaryoException` (`signature_verification_failed`) fırlatılır ve önbellek güncellenmez. Yalnız doğrulanamayan `429`/`5xx` yanıtları (ör. vekil sunucunun `502`'si) gövdesi okunmadan geçici sunucu hatası olur.
- `DISABLED`: nonce gönderilmez, doğrulama yapılmaz.
- Anahtar: `signingPublicKeys` verilirse yalnız bu anahtarlar kullanılır. Verilmezse `GET /sdk/v1/keys` ilk ihtiyaçta okunup cihazda saklanır; yanıttaki anahtar kimliği bilinmiyorsa (anahtar döndürme) uç yeniden okunur (aynı kimlik için en çok dakikada bir).
- Cihaz saati imza zamanından 5 dakikadan fazla saparsa yanıt güvenilmez sayılır. Önbellekten dönen değer kaydedildiği andaki sonucu taşır.
- Ed25519 doğrulaması Google Tink ile yapılır: API 33+ cihazlarda platformun Conscrypt uygulaması, daha eskilerde Tink'in saf Java uygulaması kullanılır.

### Sunucuya ulaşılamazken geçici hak

Satın alma tamamlandığında Monaryo sunucusuna ulaşılamıyorsa (ağ hatası ya da `5xx`) SDK, Google Play işlemini cihazda doğrulayıp hakkı
geçici olarak açar. `purchase` hata vermez ve dönen hakta `isProvisional` `true` olur: cihazda doğrulandı, sunucu henüz onaylamadı.

```kotlin
Monaryo.configure(context = this, apiKey = "mpk_live_xxxxxxxx", offlinePurchaseAccess = true) // false: kapalı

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
- **Amazon Appstore'da yoktur:** fişi yalnız Amazon'un sunucu servisi doğrular. Fiş saklanır ve sunucu dönünce gönderilir.
- Play lisans testini cihaz ayırt edemez; bu yüzden hata ayıklama derlemesi üretim anahtarıyla geçici hak açmaz.

Kuralların tamamı: [sözleşme 7.7](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

### Teklifler (promosyon kodu ve geliştirici teklifi)

```kotlin
val offers = Monaryo.shared.getOffers(productId = "premium_annual")   // GET /sdk/v1/offers
val developerOffer = offers.firstOrNull { it.kind == OfferKind.DEVELOPER_OFFER && it.isEligible }
if (developerOffer != null) Monaryo.shared.purchase(activity, annual, developerOffer)

val code = offers.firstOrNull { it.kind == OfferKind.OFFER_CODE && it.isEligible }
if (code != null) Monaryo.shared.redeemOfferCode(activity, code)    // Play kod kullanım sayfası açılır
```

- `developer_offer`: paketin temel planında `offerId == offerIdentifier` olan Play teklifinin jetonuyla satın alınır. Play teklifi döndürmezse (abone uygun değil) `offer_not_eligible`.
- `offer_code`: satın alma değildir; `redemptionUrl` (yoksa `https://play.google.com/redeem?code=<kod>`) `Intent.ACTION_VIEW` ile açılır. Satın alma tamamlanınca SDK onu otomatik bildirir.
- Apple türleri (`promotional`, `win_back`) Android'de kullanılamaz: `offer_not_supported`.

### Test Store

`configure(..., useTestStore = true)` iken Play Billing hiç çağrılmaz (Test Store konsoldan açılmış olmalıdır):

```kotlin
val annual = Monaryo.shared.getOfferings().current?.annual!!   // isTestStoreProduct == true, fiyat yok
val result = Monaryo.shared.purchase(activity, annual)          // POST /sdk/v1/test-store/purchases
result.isTestStore                                              // true; result.transactionId = "test_…"
```

- Paketler fiyatsızdır: `formattedPrice` boş, `priceMicros` 0, `currencyCode` boş; `storeProductDetails` ve `PurchaseResult.storePurchase` `null` döner (`productDetails` / `purchase` erişimi `IllegalStateException` fırlatır).
- Ürün kimliği Google kimliğinin `:` öncesi, yoksa Apple kimliğidir. Dönem hazır paket kimliğinden gönderilir (`$annual` → `P1Y`, `$monthly` → `P1M` …).
- Yenileme, iptal, iade gibi durumlar konsoldan simüle edilir; SDK yeni durumu `getCustomerInfo()` ile okur.

### Customer Center (Jetpack Compose)

```kotlin
@Composable
fun AccountScreen(onClose: () -> Unit) {
    CustomerCenter(
        options = CustomerCenterOptions(supportEmail = "destek@acme.com"),
        onDismiss = onClose,
    )
}
```

- Etkin abonelikler ve haklar (durum, yenilenme/bitiş tarihi cihaz yerelinde, mağaza, Sandbox/Test rozeti), etkin abonelik yoksa boş durum, yükleniyor ve hata (tekrar dene) durumları.
- Eylemler: **Aboneliği yönet** (`https://play.google.com/store/account/subscriptions?sku=<ürün>&package=<paket>`, Play dışı mağazada `managementUrl`), **Satın alımları geri yükle** (sonuç iletisiyle), **Destekle iletişime geç** (`supportEmail` → konu satırında `appUserId` bulunan `mailto:`; yoksa `supportUrl`; ikisi de yoksa gizli). **İade iste** yalnız konsolda iade akışı açıksa görünür.
- **İptal ve iade akışı** (1.4.0): konsolda (Satın Alma Kurulumu → Müşteri merkezi) açıldığında **Aboneliği iptal et** ve **İade iste** eylemleri isteğe bağlı neden anketini, nedene uygun teklifi ve mağazanın ekranını gösterir. Kullanıcı her adımda doğrudan mağazaya geçebilir; ayar 3 saniyede okunamazsa mağaza beklemeden açılır. İptal Play abonelik sayfasında, iade Google'ın iade sayfasında tamamlanır.
- Metinler 30 dildedir (tr, en, de, fr, es, pt, it, ar, ru, ja, he, nl, pl, uk, ro, cs, hu, el, bg, sv, da, nb, fi, zh, ko, hi, id, vi, th, az). Cihaz dili kullanılır, bölge eki atılır (`pt-BR` → `pt`), listede olmayan dil İngilizceye düşer; `localeOverride` ve `strings` (anahtar → metin) ile değiştirilebilir. Arapça ve İbranicede ekran sağdan sola çizilir. Açık/koyu tema cihazı izler; satırlar ekran okuyucuya tek parça okunur.

### Modal sunum (React Native, Capacitor, Unity köprüleri)

Compose kullanmayan ekranlardan ya da köprülerden paywall ve Customer Center tam ekran modal açılabilir:

```kotlin
Monaryo.shared.presentPaywall(activity, offering = null) { result ->   // null: geçerli (current) teklif
    when (result) {
        is PresentationResult.Purchased -> unlock(result.customerInfo)
        is PresentationResult.Restored -> refresh(result.customerInfo)
        PresentationResult.Cancelled -> Unit
        is PresentationResult.Error -> Log.w("Monaryo", result.error.code)
    }
}
Monaryo.shared.presentCustomerCenter(activity, CustomerCenterOptions(supportUrl = "https://acme.com/destek"))
```

Dinleyici ana iş parçacığında bir kez çağrılır. Satın alma hatası paywall açıkken gösterilir (kullanıcı yeniden deneyebilir); paywall çizilemezse `Error` döner. Customer Center kapanırken, ekranda geri yükleme yapıldıysa `Restored`, aksi halde `Cancelled` döner.

### Kimlik

```kotlin
val result = Monaryo.shared.logIn("user_42")  // anonim satın almalar yeni kimliğe taşınır
result.created                                 // yeni abone oluşturulduysa true

Monaryo.shared.logOut()                        // yeni anonim kimlik üretir, önceki önbelleği siler
```

`appUserId` 1–128 karakter olmalı ve yalnız `A-Z a-z 0-9 . _ : @ -` içermelidir.

### Uygulamadan web ödemesi (1.5.0)

Paketi mağaza yerine kendi ödeme sağlayıcınızda (Stripe, Paddle, iyzico) satarak mağaza komisyonunu ödemezsiniz. Konsolda
**Web ödemeleri → Ayarlar → Uygulamadan web ödemesi**'ni açın ve sunulacak ülkeleri seçin (boş liste: her ülke).

```kotlin
if (Monaryo.shared.isWebPurchaseAvailable(pkg)) {
    // "Web ile satın al" düğmesini gösterin
    val info = Monaryo.shared.purchaseOnWeb(activity, pkg)
    // Konsolda tanımlı kuponla (1.5.0): Monaryo.shared.purchaseOnWeb(activity, pkg, couponCode = "YAZ25")
}
```

- Kupon (`couponCode`, isteğe bağlı): boşluklar kırpılır, büyük harfe çevrilmez, boşsa gönderilmez. İndirimi sağlayıcı uygular.
  Uygulanamayan kupon ödeme sayfası açılmadan sunucunun koduyla `MonaryoException` olur: `coupon_invalid`, `coupon_expired`,
  `coupon_limit_reached`, `coupon_customer_limit`, `coupon_not_applicable`, `coupon_currency_mismatch`, `coupon_amount_too_high`,
  `coupon_provider_unsupported` (iyzico aboneliği), `coupon_duration_unsupported`, `coupon_trial_unsupported`, `coupon_provider_permission`
  (sabitler `MonaryoException.COUPON_…`).
- Sayfa uygulama içinde açılır (iOS'ta Safari görünümü, Android'de Custom Tab); ödeme tamamlanınca güncel `CustomerInfo` döner.
- Ödemeden kapatılırsa `purchase_cancelled`; ayar kapalıysa `web_checkout_not_allowed`; mağaza ülkesi seçilmemişse
  `web_checkout_country_not_allowed`; sağlayıcı ödemeyi tamamlamazsa `checkout_failed`.
- Mağaza kuralları ülkeye göre değişir (ör. ABD'de App Store dış bağlantıya izin verir). Hangi ülkelerde sunacağınız sizin
  sorumluluğunuzdadır.

### Web satın alma bağlantısı (kullanma kodu)

Satın alma bağlantısından kimliksiz ödeyen alıcı, ödeme sonuç sayfasında tek kullanımlık bir kod ve uygulamanızı açan bir düğme görür.
Düğmenin adresi kodu `monaryo_code` parametresiyle taşır. Adresi ya da kodu `redeemWebPurchase` ile verin; satın alma o anki kullanıcıya bağlanır:

```kotlin
// Uygulamayı açan adres (Activity.onCreate / onNewIntent)
intent.dataString?.takeIf { "monaryo_code=" in it }?.let { url ->
    lifecycleScope.launch { Monaryo.shared.redeemWebPurchase(url) }
}

// Alıcının elle yazdığı kod
val info = Monaryo.shared.redeemWebPurchase("ABCD-EFGH-JKMN-PQRS")
```

- Kod 60 dakika geçerlidir; süresi dolarsa (`redemption_code_expired`) alıcı ödeme sonuç sayfasını yenileyip yeni kod alır.
- Yanlış kod `redemption_code_invalid`, başka bir kullanıcıya bağlanmış satın alma `redemption_code_used`, art arda deneme `rate_limited`
  verir. Kod içermeyen değer istek gönderilmeden `validation_failed` ile reddedilir.
- Aynı kodu aynı kullanıcıyla yeniden göndermek zararsızdır. Giriş yaptırıyorsanız önce `logIn`, sonra `redeemWebPurchase` çağırın.

Ayrıntı: [sözleşme 3.16](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

### Oyun cüzdanı (sanal para)

```kotlin
val wallet = Monaryo.shared.getWallet()
wallet.balances.forEach { println("${it.name}: ${it.balance}") }

try {
    val result = Monaryo.shared.spendCurrency("gems", amount = 50, reference = "sword_of_dawn")
    println(result.balance) // harcamadan sonraki bakiye
} catch (e: MonaryoException) {
    if (e.code == MonaryoException.INSUFFICIENT_BALANCE) showGemStore()
    else pendingKey = e.idempotencyKey // sonuç belirsizse aynı anahtarla yineleyin
}

var page = Monaryo.shared.getWalletTransactions(currency = "gems", limit = 50)
page.nextCursor?.let { page = Monaryo.shared.getWalletTransactions(currency = "gems", limit = 50, cursor = it) }
```

- Bakiyeler önbelleğe alınmaz; ağ yoksa hata döner. Satın almadan sonra `getWallet()` çağrısını satın alma sonucunda ya da `CustomerInfo` dinleyicisinde yineleyin.
- `spendCurrency` her çağrıda bir `Idempotency-Key` üretir ve `429`/`502`/`503`/`504` ile ağ hatalarındaki otomatik denemelerde aynısını gönderir. Harcama çevrimdışı kuyruğa alınmaz; gösterilecek bakiye yalnız sunucu yanıtıdır.
- Sonuç belirsiz kalırsa aynı girdiyi `MonaryoException.idempotencyKey` ile ve **kimlik değişmeden** yineleyin (anahtar sunucuda abone kimliğine bağlıdır); harcama en çok bir kez uygulanır.
- Tutar 1–1.000.000.000 arası tamsayıdır; geçersiz girdi istek gönderilmeden `validation_failed` ile reddedilir. Sunucu kodları: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`, `balance_limit_exceeded`.
- `reason` açık bir kümedir: `purchase`, `grant`, `spend`, `refund`, `adjustment`, `expire`; bilinmeyen değer ham haliyle korunur. Yanıt imzasının sonucu `verification` alanındadır.
- Korutin iptali (`CancellationException`) anahtar taşımaz; iptal edilebilen akışlarda kendi `idempotencyKey` değerinizi verin.

### Öznitelikler

```kotlin
val result = Monaryo.shared.setAttributes(
    mapOf("\$email" to "ayse@example.com", "favorite_team" to "Fenerbahçe", "plan_hint" to null), // null siler
)
println("${result.updated} ${result.deleted} ${result.ignored}")

Monaryo.shared.setDisplayName("Ayşe")
Monaryo.shared.setPushToken(fcmToken)      // $fcmTokens
Monaryo.shared.setAdvertisingId(gaid)      // $gpsAdId
```

Çağrı o anki kimlik (anonim olabilir) için `POST /sdk/v1/subscribers/{id}/attributes` yapar. Kısayollar: `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`, `setAdvertisingId`; anahtar sabitleri `SubscriberAttributeKeys` içindedir (1.3.0: `REFUND_DATA_CONSENT` = `$refundDataConsent`, Apple iade incelemesi için bilgi paylaşma izni). Rezerve listede olmayan `$` anahtarları (`$ip` dahil; SDK `$ip` göndermez), `^[A-Za-z][A-Za-z0-9_.-]{0,39}$` desenine uymayan anahtarlar, 500 karakteri aşan değerler ve tek çağrıda 50'den fazla (ya da hiç) anahtar istek gönderilmeden `MonaryoException` (`code = validation_failed`, `status = null`, hatalı anahtarlar `fields` içinde) ile reddedilir.

### Hatalar

Tüm hatalar `MonaryoException` türündedir ve `code`, `status`, `traceId`, `fields` alanlarını taşır. Sunucu kodları sözleşmeyle aynıdır (`invalid_api_key`, `validation_failed`, `store_verification_failed`, `store_not_configured`, `product_not_configured`, `environment_mismatch`, `rate_limited`, `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled` …). İstemci kodları: `purchase_cancelled`, `purchase_pending`, `network_error`, `billing_unavailable`, `product_not_available`, `product_already_owned`, `store_problem`, `invalid_app_user_id`, `invalid_response`, `signature_verification_failed`, `offer_not_supported`.

Mağaza kaynaklı hatalar ayrıca iki alan taşır; `code` değerleri değişmemiştir:

- `failureReason`: mağazadan bağımsız neden (`PurchaseFailureReason` sabitleri): `cancelled`, `pending`, `network_error`,
  `store_unavailable`, `billing_unavailable`, `insufficient_funds`, `feature_not_supported`, `product_not_available`, `product_already_owned`,
  `product_not_owned`, `offer_not_eligible`, `developer_error`, `store_problem`. Mağaza dışı hatalarda `null`.
- `storeCode`: mağazanın ham kodu, yalnız tanılama için (Play: `SERVICE_UNAVAILABLE(2)`; Amazon: `INVALID_SKU`). Kişisel veri içermez.

```kotlin
catch (e: MonaryoException) {
    if (e.failureReason == PurchaseFailureReason.STORE_UNAVAILABLE) showRetry()
    Log.w("Paywall", "Satın alma başarısız: ${e.code} / ${e.failureReason} / ${e.storeCode}")
}
```

### Günlük düzeyi

```kotlin
Monaryo.logLevel = LogLevel.DEBUG   // NONE, ERROR, WARN (varsayılan), INFO, DEBUG
```

SDK, Logcat'e `Monaryo` etiketiyle yazar. `configure` çağrısından önce de ayarlanabilir. Günlüğe jeton, anahtar ya da kişisel
veri yazılmaz.

`429`, `502`, `503` ve `504` yanıtları ile ağ hataları üstel geri çekilmeyle en çok 3 deneme yapılarak tekrarlanır; diğer `4xx` yanıtları tekrarlanmaz. Her istekte `X-Monaryo-SDK: kotlin/1.4.0` ve `X-Monaryo-Platform: android` başlıkları gönderilir.

## Amazon Appstore

Fire tablet, Fire TV ve Amazon Appstore'dan dağıtılan Android yapıları için isteğe bağlı destek (Amazon Appstore SDK 3.0.9).
Varsayılan mağaza Google Play'dir. Amazon ve Google Play için ayrı yapı çıkarın; mağaza yapılandırmayla seçilir, cihazdan tahmin
edilmez. **iOS'ta ve web'de Amazon Appstore yoktur.**

1. Uygulama modülüne isteğe bağlı artifact'i ekleyin:

   ```kotlin
   implementation("com.monaryo:monaryo-android-amazon:1.5.0")
   ```
2. `AppstoreAuthenticationKey.pem` dosyasını indirin (Amazon Developer Console > My Apps > uygulama > Additional information > **View public key**) ve `app/src/main/assets/` altına koyun. Dosya yoksa Amazon satın almayı başlatmaz; logcat `DATA_AUTH_KEY_LOAD_FAILURE` yazar.
3. Monaryo konsolunda Amazon SKU'larını ürün olarak ekleyip paketlere bağlayın (abonelikte dönem SKU'su) ve paylaşılan anahtarı girin: `docs/amazon-appstore.md`.
4. Mağazayı yapılandırmada seçin:

```kotlin
Monaryo.configure(this, apiKey = "mpk_…", store = Store.AMAZON)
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
  `recordAmazonPurchase(receiptId, amazonUserId, priceMicros, currency)` ile bildirin, `notifyFulfillment`'ı başarılı yanıttan sonra
  kendiniz çağırın. Geri yükleme ve `syncPurchases` bu kipte `observer_mode_enabled` verir; paketler fiyatsız gelir.
- **Yönetim:** Amazon abonelik yönetim adresi vermez. Customer Center, aboneliğin Amazon hesabından yönetildiğini yazar.

Sınama: cihaza Amazon App Tester kurun, Developer Console'dan indirdiğiniz `amazon.sdktester.json` dosyasını `/sdcard/` altına kopyalayın
ve sandbox kipini açın. App Tester fişini yalnız Monaryo'daki **sandbox** uygulaması kabul eder.

```bash
adb push amazon.sdktester.json /sdcard/amazon.sdktester.json
adb shell setprop debug.amazon.sandboxmode debug   # kapatmak için: none
```

## Play Console'da yapılacaklar

1. **Ürünleri oluşturun.** Play Console → *Para kazanma → Ürünler*:
   - Abonelikler için ürün ve temel plan(lar) tanımlayın. Monaryo'da Google ürün kimliğini `productId:basePlanId` olarak girin.
   - Tek seferlik ürünleri *Uygulama içi ürünler* altında oluşturun; Monaryo'da yalnız `productId` girin.
2. **Servis hesabı oluşturun ve yetkilendirin.**
   - Google Cloud Console'da projede *Google Play Android Developer API*'yi etkinleştirin.
   - Bir servis hesabı oluşturup JSON anahtarını indirin.
   - Play Console → *Kullanıcılar ve izinler* bölümünde servis hesabının e-postasını davet edin. Uygulama için en az *Finansal verileri görüntüleme*, *Siparişleri ve abonelikleri yönetme* izinlerini verin.
   - JSON anahtarını Monaryo panelinde uygulamanın Google Play ayarlarına yükleyin. Monaryo bu hesapla jetonları doğrular ve satın almaları onaylar.
3. **Gerçek zamanlı geliştirici bildirimlerini (RTDN) bağlayın.**
   - Google Cloud'da bir Pub/Sub konusu oluşturun ve `google-play-developer-notifications@system.gserviceaccount.com` hesabına bu konu için *Pub/Sub Publisher* rolü verin.
   - Konuya **push** aboneliği ekleyin. Uç nokta: `https://api.monaryo.com/stores/google/{appId}/rtdn` (`{appId}` Monaryo uygulama kimliğiniz). Kimlik doğrulamayı etkinleştirip OIDC jetonu için bir servis hesabı seçin.
   - Play Console → *Para kazanma kurulumu → Gerçek zamanlı geliştirici bildirimleri* alanına konu adını (`projects/<proje>/topics/<konu>`) girin ve *Test bildirimi gönder* ile doğrulayın.
4. **Test.** Lisans test kullanıcılarını Play Console → *Ayarlar → Lisans testi* altında ekleyin. Sandbox satın almaları için `sandbox` ortamının herkese açık anahtarını kullanın.

## Geliştirme

```bash
cd sdks/android
./gradlew :monaryo:assembleRelease :monaryo:testDebugUnitTest :monaryo:lint
```

Birim testleri JVM üzerinde çalışır; cihaz ya da emülatör gerekmez. HTTP ve Play Billing katmanları arayüz arkasındadır (`HttpClient`, `BillingGateway`) ve testlerde sahte uygulamalarla değiştirilir.

## Bilinen sınırlamalar

- Web ödemesi (Stripe, Paddle, iyzico; sözleşme 3.11) bu SDK'da başlatılmaz: mobil uygulamada dijital ürünler için mağazanın satın alması gerekir. Web'de alınan haklar `CustomerInfo`'da görünür (`store`: `STRIPE`, `PADDLE`, `IYZICO`); Customer Center bu aboneliklerde mağazayı "Web" gösterir ve nereden yönetileceğini yazar. Web için `@monaryo/sdk` kullanın; gizli anahtarı (`msk_`) uygulamaya koymayın.
- Plan değişiminde Amazon Appstore yalnız `AUTOMATIC` ve `DEFERRED` kiplerini destekler ve özelliği uygulamanıza Amazon'un açması gerekir.
- Çoklu miktar (multi-quantity) satın almalarda ürünün yalnız ilk kimliği gönderilir.
- Paywall yer tutucuları sözleşmedeki beş değer ve belgede tanımlı özel değişkenlerle sınırlıdır; giriş (intro) fiyatı paywall metnine yerleşmez, `Package.introductoryPrice` ile okunur.
- Apple teklif türleri (promosyon imzası, win-back) ve iade isteği yalnız iOS SDK'sındadır.
- Paywall görselleri ek kitaplık olmadan indirilir ve yalnız bellekte önbelleğe alınır; çevrimdışında daha önce yüklenmemiş görsel yerine yüzey rengi gösterilir.
