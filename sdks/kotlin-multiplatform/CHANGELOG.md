# Değişiklik günlüğü

`com.monaryo:monaryo-kmp` paketindeki önemli değişiklikler bu dosyada tutulur.
Biçim [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/) kurallarını izler; sürümler
[Semantic Versioning](https://semver.org/spec/v2.0.0.html) ile numaralandırılır.

## [1.5.0] - 2026-12-23

### Added

- Uygulamadan web ödemesi (sözleşme 3.11.7): `isWebPurchaseAvailable(pkg)`, `purchaseOnWeb(pkg)`. Paket mağaza yerine ödeme sağlayıcısının sayfasında, uygulama içinde
  satılır; konsoldaki ayar ve ülke listesine uyulur. Yeni hata kodları: `web_checkout_not_allowed`,
  `web_checkout_country_not_allowed`, `checkout_failed`.
- Web ödemesinde kupon (1.5.0, sözleşme 3.11.2): `purchaseOnWeb(pkg, couponCode = "YAZ25")`; Android'de Kotlin SDK'sına, iOS'ta
  köprü üzerinden MonaryoSwift'e iletilir. Kod kırpılarak gönderilir, boşsa gönderilmez. Kupon hataları `MonaryoErrorCode.COUPON_…`
  koduyla döner (`coupon_invalid`, `coupon_expired`, `coupon_provider_unsupported` vb.; önceden tanınmayan kod `unknown_error` olurdu).
- Çıkış anketi (1.5.0): Android'de `presentPaywall` ile açılan yerel paywall (Kotlin SDK), belgede `exitSurvey` varsa satın almadan
  kapatınca "neden?" sorusunu sorar ve yanıtı `paywall_survey_response` olayıyla gönderir; ek kod gerekmez. iOS'ta paywall'u
  MonaryoSwift 1.5.0 çizer ve anketi aynı kurallarla sorar.

## [1.4.2] - 2026-12-19

### Added

- `getFlow(flowId)`: yayındaki akışı `MonaryoFlow(id, version, documentJson)` olarak indirir (sözleşme 3.13.1).
- `deferStoreMessages()`: iOS 16+'da App Store iletilerini bekletir; `showInAppMessages()` iOS'ta bekleyenleri gösterir. Android'de bir şey yapmaz.

### Changed

- `showInAppMessages()` iOS'ta artık bekletilen App Store iletilerini gösterir (önceden yalnız Android'de iş yapıyordu).

### Fixed

- Konsolda "tüketilebilir" türüyle tanımlanan Google Play ürünleri artık tekliflerle birlikte sunucudan gelir
  (`consumableProducts`, sözleşme 3.4.5) ve satın almadan sonra tüketilir. Önceden yalnız `consumableProductIds` ile
  verilen ürünler tüketiliyordu; listede olmayan ürünün ikinci alımı `ITEM_ALREADY_OWNED` ile düşüyordu.
- Sunucunun kesin olarak reddettiği satın alma (408 ve 429 dışındaki 4xx) artık her açılışta yeniden gönderilmez; işlem cihazda
  7 gün reddedildi olarak tutulur, sonra bir kez daha denenir. Kullanıcının ödemesi mağazada kalır.

## [1.4.1] - 2026-12-19

### Added

- Customer Center metinleri 30 dilde: tr, en, de, fr, es, pt, it, ar, ru, ja, he, nl, pl, uk, ro, cs, hu, el, bg, sv, da, nb, fi, zh, ko, hi, id, vi, th, az. Daha önce yalnız Türkçe ve İngilizceydi.
  Bölge eki atılır, SDK'da olmayan dil İngilizceye düşer; metin geçersiz kılmaları aynen çalışır.
- iOS'ta hazır paywall ve Customer Center'ın hata iletileri cihaz dilindedir; daha önce yalnız Türkçeydi.

### Fixed

- Customer Center Arapça ve İbranicede uygulamanın yönünden bağımsız olarak sağdan sola çizilir.

### Documentation

- Kurulum Maven Central'e göre yazıldı; iOS köprü paketi depo kopyasından eklenmeye devam eder.

## [1.4.0] - 2026-12-17

Yerel SDK'ların 1.4.0 sürümünü (MonaryoSwift ve `monaryo-android`) ister.

### Added

- Sunucuya ulaşılamazken geçici hak (sözleşme 7.7): satın alma ağ hatası ya da `5xx` yüzünden bildirilemezse, mağazanın cihazda doğruladığı
  işlem hakkı en çok 3 gün geçici olarak açar. `EntitlementInfo.isProvisional` ve `CustomerInfo.hasProvisionalEntitlements` bunu bildirir;
  sunucu dönünce işlem gönderilir ve sunucunun yanıtı geçerli olur. `offlinePurchaseAccess` ile açılır ya da kapatılır.
- Apple Ads kaynağı (sözleşme 3.15): `collectAppleAdsAttribution()` AdServices jetonunu gönderir, sunucu kampanya kimliklerini müşterinin özniteliklerine
  yazar. Yalnız çağrılınca toplanır. Jeton alınamazsa `apple_ads_unavailable` döner.
- Web satın alma bağlantısı (sözleşme 3.16): `redeemWebPurchase(…)`, kimliksiz ödeyen alıcının kodunu ya da uygulamayı açan adresi alıp satın almayı
  o anki kullanıcıya bağlar. Yeni hata kodları: `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`.
- `insufficient_funds` hata nedeni (sözleşme 7.5): Google Play'in satın alma ayrıntı kodu okunur. Yetersiz bakiye `insufficient_funds`,
  teklife uygun olmayan kullanıcı `offer_not_eligible` olur; ayrıntı `storeCode` içinde eğik çizgiyle yazılır. `code` değişmez.
- Customer Center iptal ve iade akışı (sözleşme 3.14): konsolda açıldığında "Aboneliği iptal et" ve "İade iste" eylemleri isteğe
  bağlı neden anketi, nedene uygun bir teklif ve ardından mağazanın ekranını gösterir. Her adımda doğrudan mağazaya geçilebilir;
  ayar 3 saniyede okunamazsa mağaza beklemeden açılır. Akış kapalıysa ekran değişmez.
  `presentCustomerCenter()` akışı yerel ekrandan alır; ek kod gerekmez.
- Hata nedenleri (sözleşme 7.5): `MonaryoException.failureReason` ve `MonaryoException.storeCode`; sabitler `PurchaseFailureReason`
  altında (`CANCELLED`, `PENDING`, `NETWORK_ERROR`, `STORE_UNAVAILABLE`, `BILLING_UNAVAILABLE` …). İki köprü de alanları yerel
  hatadan doldurur. `code` değerleri ve var olan kod eşlemesi değişmedi.
- Günlük düzeyi: `Monaryo.logLevel` ve `LogLevel` (`NONE`, `ERROR`, `WARN`, `INFO`, `DEBUG`; varsayılan `WARN`). Yapılandırmadan
  önce ayarlanan değer `configure` ile, sonra ayarlanan hemen yerel SDK'ya iletilir.
- `restorePurchases(syncWithAppStore: Boolean)`: iOS'ta isteğe bağlı `AppStore.sync()` (kullanıcıdan parola isteyebilir); Android'de
  yok sayılır. `restorePurchases()` değişmedi.
- `showInAppMessages()`: Android'de Play'in işlemle ilgili uygulama içi iletilerini öndeki `Activity`'de gösterir; hata fırlatmaz,
  iOS'ta bir şey yapmaz.
- App Store'dan başlatılan satın alma (iOS 16.4+): `configure(purchaseIntentListener = …)`, `StorePurchaseIntent` ve
  `purchase(intent)`. Model "ertele ve bildir"dir: dinleyici verildiyse iOS köprüsü niyeti saklar, satın almayı erteler ve bildirir;
  uygulama `purchase(intent)` ile başlatır. Dinleyici verilmezse yerel varsayılan (SDK hemen satın alır) korunur. Android'de
  `purchase(intent)` `unsupported_platform` verir.
- Hesap kimliği yardımcıları (sözleşme 7.6): `appAccountToken(appUserId)` (küçük harf UUID) ve `obfuscatedAccountId(appUserId)`
  (SHA-256, 64 onaltılık karakter). Ortak kodda saf işlevlerdir; gözlemci kipindeki uygulamalar içindir.
- Satın alma denemesi olaylarını (sözleşme 3.6.1), açılışta ve öne gelişte Play taramasını ve bildirilemeyen satın almaların
  yeniden gönderilmesini yerel SDK'lar kendisi yapar; bu paket ayrıca olay göndermez.
- Paywall belgesinin yeni özellikleri (geri sayım, video, karusel, sekmeler, koşullu görünürlük, özel değişkenler, çıkış teklifi)
  yerel SDK'larla gelir; `setPaywallVariables(map)` özel değişkenlerin değerlerini verir (köprü yöntemi `setPaywallVariables`).
- iOS köprüsü: `monaryo_kmp_set_purchase_intent_callback`; köprü yöntemleri `setLogLevel`, `showInAppMessages`, `purchaseIntent`;
  hata yükünde `failureReason` ve `storeCode`; `configure` argümanlarında `logLevel` ve `handlesPurchaseIntents`.

### Changed

- `informational` doğrulama kipinde geçici hak varsayılan olarak açıktır: sunucuya ulaşılamadığı için `network_error` ya da `5xx` ile biten
  satın alma, koşullar sağlanınca artık başarılı döner. Eski davranış için `offlinePurchaseAccess` değerini `false` verin. `enforced` kipinde varsayılan kapalıdır.
- iOS köprüsünde `syncPurchases` artık `restorePurchases` ile aynı dalı paylaşmaz: sessiz eşitleme `AppStore.sync()` çağırmaz.

### Fixed

- Paywall: uzun başlık kapatma düğmesinin altına girmiyor; düğme görünürken içeriğin üstünde boşluk bırakılır.
- Ağa uzun süre çıkmayan cihazda süresi dolmuş hak açık kalmaz: önbellek kaydı üç günden eskiyse `expiresAt` zamanı geçmiş
  haklar etkin sayılmaz (sözleşme bölüm 7). Daha yeni kayıtta sunucunun son hesabı geçerlidir.

## [1.3.0] - 2026-12-14

### Added

- Karşılama akışları (sözleşme 7.4): `presentFlow(flowId, options = FlowOptions())`, `FlowOptions(onRequestNotifications)` ve
  `FlowResult` (`Completed`, `Dismissed`, `Error`). Bildirim iznini uygulama ister; indirme ve gösterim hataları `Error` sonucudur.
- `MonaryoErrorCode.FLOW_NOT_FOUND` (`flow_not_found`).
- Rezerve abone özniteliği `$refundDataConsent` (Apple iade incelemesi için bilgi paylaşma izni).
- iOS köprüsü: `monaryo_kmp_set_flow_notifications_callback`. Yerel SDK'lar MonaryoSwift 1.3.0 ve `monaryo-android` 1.3.0'dır.

## [1.2.0] - 2026-12-14

### Added

- Amazon Appstore (yalnız Android, sözleşme 3.12): `configure(androidStore = AndroidStore.AMAZON)`, gözlemci kipi için `recordAmazonPurchase(...)`
  ve `Store.AMAZON`. Uygulama `com.monaryo:monaryo-android-amazon` artifact'ini kendisi ekler.
- Plan değişimi: `changeSubscription(pkg, replacementMode, oldProductId)`.
  Google Play'de eski satın alma jetonu otomatik bulunur ve `SubscriptionReplacementMode` ile kip seçilir; App Store'da değişimi
  abonelik grubu yönetir.
- Gözlemci kipi: `configure(observerMode = true)`, `recordPurchase(...)`, `syncPurchases()`. Uygulama kendi satın alma
  kodunu korur; SDK işlem bitirmez, onaylamaz ve tüketmez.
- Yerleşimler (placement): `getOfferings(placement)`, `presentPaywallForPlacement(placement)`; önbellek
  yerleşim başınadır, paywall olayları yerleşimi bildirir.
- Hata kodları: `observer_mode_enabled`, `observer_mode_required`, `transaction_not_found`, `no_active_subscription`.
- Maven yayını için belge paketi, geliştirici bilgisi ve isteğe bağlı imza.
- `Store.PADDLE`, `Store.IYZICO` ve `Store.isWeb` (web ödemeleri, sözleşme 3.11). Uygulama içinde web ödemesi başlatılmaz.
- Customer Center'da web aboneliği için yönetim açıklaması (tr, en; yerel SDK'lardan).

### Changed

- `Store` yeni değerler aldı: `else` dalı olmayan `when` ifadelerinize bu değerleri ekleyin.

## [1.1.0] - 2026-12-13

İlk sürüm. Sürüm numarası, köprü kurduğu yerel SDK'larla (MonaryoSwift 1.1.0, com.monaryo 1.1.0) aynıdır.

### Added

- Kotlin Multiplatform hedefleri: `androidTarget()` (minSdk 24, compileSdk 35, JVM 17), `iosArm64()`,
  `iosSimulatorArm64()`, `iosX64()`. Kotlin 2.0.21, Gradle 8.11.1, AGP 8.7.3.
- Ortak koddaki genel API (`com.monaryo.kmp.Monaryo`): `configure(apiKey, appUserId?, baseUrl?,
  entitlementVerification?, signingPublicKeys?, useTestStore?, androidConsumableProductIds?)`, `getAppUserId`,
  `isAnonymous`, `getCustomerInfo(forceRefresh)`, `getOfferings`, `purchase(pkg, offer?)`, `restorePurchases`,
  `syncPurchases`, `logIn`, `logOut`, `setAttributes` ve kısayollar (`setEmail`, `setDisplayName`, `setPhoneNumber`,
  `setPushToken`, `setAdvertisingId`, `setAttConsentStatus`), `getOffers`, `presentOfferCodeRedemption`,
  `presentPaywall(offeringId?)`, `presentCustomerCenter(options)`. Bütün işlevler `suspend`'dir.
- `Monaryo.configure` Android `Context` istemez: uygulama bağlamı ve etkin `Activity`, manifestle gelen
  `MonaryoKmpInitProvider` (`ContentProvider`) ile yakalanır.
- `customerInfoFlow` (kotlinx.coroutines `Flow`): abone bilgisi değiştikçe yayar; yalnız `requestedAt` farkı yayın
  üretmez. `cachedCustomerInfo` son bilinen değeri ağ çağrısı yapmadan verir.
- İmzalı yanıt doğrulama (sözleşme 3.7), mağaza teklifleri (3.8) ve Test Store (3.9) yerel SDK'lar üzerinden
  desteklenir; `CustomerInfo.verification` ortak modelde taşınır.
- Hazır ekranlar (sözleşme 7.2): `PaywallResult` (`Purchased | Restored | Cancelled | Error`) ve
  `CustomerCenterResult` (`Dismissed | Restored | Error`). Gösterim hatası istisna değil `Error` sonucudur.
  Paywall'daki paketlerin hiçbiri mağazada yoksa iki platformda da ekran açılmadan `paywall_no_packages` döner (iOS
  köprüsü sunumdan önce `Offering.validatePaywall()` çağırır).
- Tek tip hata modeli: `MonaryoException` (`code`, `status`, `traceId`, `detail`, `fields`, `nativeCode`,
  `userCancelled`, `isRetryable`) ve `MonaryoErrorCode`. Yerel SDK'ların farklı adlandırdığı kodlar tek tipe çevrilir.
- İstemci doğrulaması: gizli anahtar (`msk_`) `secret_key_not_allowed` ile reddedilir ve yerel katmana iletilmez;
  `appUserId`, `baseUrl`, imza anahtarları ve öznitelik anahtarları köprüye gitmeden doğrulanır.
- iOS köprüsü: `ios-bridge/` klasöründe `MonaryoKMPBridge` Swift paketi (`@_cdecl` C arayüzü, MonaryoSwift'e bağımlı)
  ve Kotlin tarafında cinterop bağlaması. Protokol Unity sarmalayıcısıyla aynıdır.
- Android köprüsü: yerel Android SDK'sı kaynak aynası yerine bileşik derlemeyle (`includeBuild("../android")`)
  kullanılır.
- Testler: sahte köprüyle ortak birim testleri (JVM ve iOS simülatörü), Android köprüsü JVM testleri, Swift köprüsü
  XCTest'leri ve isteğe bağlı uçtan uca iOS köprü testi (`-PmonaryoKmpBridgeProducts`).
- iOS köprüsü, MonaryoSwift'in Apple gizlilik bildirimini (`PrivacyInfo.xcprivacy`) uygulamaya taşır.
- Oyun cüzdanı (sözleşme 3.10): `Monaryo.getWallet()`, `getWalletTransactions(currency, limit, cursor)` ve
  `spendCurrency(currency, amount, reference, idempotencyKey)`; `Wallet`, `WalletBalance`, `WalletTransaction`,
  `WalletTransactionPage`, `WalletOperation`, `WalletTransactionReasons`. Harcama bütün otomatik denemelerde aynı
  `Idempotency-Key` ile gider; anahtar `MonaryoException.idempotencyKey` ile okunur.
- `MonaryoErrorCode`: `INSUFFICIENT_BALANCE`, `IDEMPOTENCY_KEY_REUSED`, `CLIENT_SPEND_DISABLED`, `CURRENCY_NOT_FOUND`, `BALANCE_LIMIT_EXCEEDED`.
