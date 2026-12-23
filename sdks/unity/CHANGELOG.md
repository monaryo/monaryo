# Değişiklik günlüğü

Monaryo Unity SDK'sındaki (`com.monaryo.unity`) önemli değişiklikler bu dosyada tutulur.
Biçim [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/) kurallarını izler; sürümler
[Semantic Versioning](https://semver.org/spec/v2.0.0.html) ile numaralandırılır.

## [1.5.0] - 2026-12-23

### Added

- Uygulamadan web ödemesi (sözleşme 3.11.7): `IsWebPurchaseAvailableAsync(package)`, `PurchaseOnWebAsync(package)`. Paket mağaza yerine ödeme sağlayıcısının sayfasında, uygulama içinde
  satılır; konsoldaki ayar ve ülke listesine uyulur. Yeni hata kodları: `web_checkout_not_allowed`,
  `web_checkout_country_not_allowed`, `checkout_failed`.
- Kupon (1.5.0, sözleşme 3.11.2): `PurchaseOnWebAsync(package, couponCode)` kodu yerel SDK'ya iletir; Editor, masaüstü ve WebGL'deki web ödemesinde
  `PurchaseOptions.CouponCode` ödeme oturumu isteğine eklenir. Boşluklar kırpılır, boşsa gönderilmez. Uygulanamayan kupon ödeme sayfasını açmaz;
  `MonaryoErrorCode` kupon kodlarını içerir (`CouponInvalid`, `CouponExpired`, `CouponLimitReached`, `CouponCustomerLimit`,
  `CouponNotApplicable`, `CouponCurrencyMismatch`, `CouponAmountTooHigh`, `CouponProviderUnsupported`, `CouponDurationUnsupported`,
  `CouponTrialUnsupported`, `CouponProviderPermission`).
- Çıkış anketi (1.5.0, sözleşme 7.1): `PresentPaywallAsync` iOS ve Android'de yerel paywall'u açtığı için belgede `exitSurvey` varsa anket kendiliğinden
  sorulur ve `paywall_survey_response` olayı yerel SDK'dan gönderilir; ek kod gerekmez. Sonuç anket kapanınca bir kez döner.

## [1.4.2] - 2026-12-19

### Added

- `Monaryo.GetFlowAsync(flowId)`: yayındaki akışı `MonaryoFlow` (`Id`, `Version`, `DocumentJson`) olarak indirir (sözleşme 3.13.1); Editor, masaüstü ve WebGL'de de çalışır.
- `Monaryo.DeferStoreMessages()`: iOS 16+'da App Store iletilerini bekletir; `ShowInAppMessages()` iOS'ta bekleyenleri gösterir.

### Changed

- `ShowInAppMessages()` iOS'ta artık bekletilen App Store iletilerini gösterir (önceden yalnız Android'de iş yapıyordu).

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

## [1.4.0] - 2026-12-17

### Added

- Sunucuya ulaşılamazken geçici hak (sözleşme 7.7): satın alma ağ hatası ya da `5xx` yüzünden bildirilemezse, mağazanın cihazda doğruladığı
  işlem hakkı en çok 3 gün geçici olarak açar. `EntitlementInfo.IsProvisional` ve `CustomerInfo.HasProvisionalEntitlements` bunu bildirir;
  sunucu dönünce işlem gönderilir ve sunucunun yanıtı geçerli olur. `OfflinePurchaseAccess` ile açılır ya da kapatılır.
- Apple Ads kaynağı (sözleşme 3.15): `CollectAppleAdsAttributionAsync()` AdServices jetonunu gönderir, sunucu kampanya kimliklerini müşterinin özniteliklerine
  yazar. Yalnız çağrılınca toplanır. Jeton alınamazsa `apple_ads_unavailable` döner.
- Web satın alma bağlantısı (sözleşme 3.16): `RedeemWebPurchaseAsync(…)`, kimliksiz ödeyen alıcının kodunu ya da uygulamayı açan adresi alıp satın almayı
  o anki kullanıcıya bağlar. Yeni hata kodları: `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`.
- `insufficient_funds` hata nedeni (sözleşme 7.5): Google Play'in satın alma ayrıntı kodu okunur. Yetersiz bakiye `insufficient_funds`,
  teklife uygun olmayan kullanıcı `offer_not_eligible` olur; ayrıntı `storeCode` içinde eğik çizgiyle yazılır. `code` değişmez.
- Customer Center iptal ve iade akışı (sözleşme 3.14): konsolda açıldığında "Aboneliği iptal et" ve "İade iste" eylemleri isteğe
  bağlı neden anketi, nedene uygun bir teklif ve ardından mağazanın ekranını gösterir. Her adımda doğrudan mağazaya geçilebilir;
  ayar 3 saniyede okunamazsa mağaza beklemeden açılır. Akış kapalıysa ekran değişmez.
  `PresentCustomerCenterAsync()` akışı yerel ekrandan alır; ek kod gerekmez.
- Hata nedeni (sözleşme 7.5): `MonaryoException.FailureReason` ve `MonaryoException.StoreCode`; `PurchaseFailureReason` sabitleri
  (15 neden). iOS ve Android köprüleri alanları yerel hatadan doldurur; web ödemesinde `cancelled`, `pending` ve `store_problem`
  kullanılır. `Code` değerleri değişmedi.
- Günlük düzeyi: `Monaryo.LogLevel` (`LogLevel.None`, `Error`, `Warn`, `Info`, `Debug`; varsayılan `Warn`). iOS ve Android'de
  yerel SDK'ya iletilir; Editor, masaüstü ve WebGL'de C# istemcisinin Unity Console çıktısını süzer.
- `Monaryo.RestorePurchasesAsync(bool syncWithAppStore)`: iOS'ta geri yüklemeden önce `AppStore.sync()`; Android ve yönetilen
  istemcide yok sayılır.
- `Monaryo.ShowInAppMessages()`: Android'de Play'in uygulama içi iletileri (etkin Activity ile); başka ortamlarda hiçbir şey yapmaz
  ve hiçbir zaman hata fırlatmaz.
- App Store'dan başlatılan satın alma (iOS 16.4+): `MonaryoConfiguration.OnPurchaseIntent`, `StorePurchaseIntent` ve
  `Monaryo.PurchaseIntentAsync(intent)`. Model "ertele + olay"dır: dinleyici varsa niyet yerel tarafta ertelenir ve oyun uygun
  anda tamamlar; dinleyici yoksa yerel SDK'nın varsayılanı (hemen satın alma) korunur.
- `Monaryo.AppAccountToken(appUserId)` ve `Monaryo.ObfuscatedAccountId(appUserId)` (sözleşme 7.6): gözlemci kipi için saf
  yardımcılar.
- Satın alma denemesi olayları (sözleşme 3.6.1): Editor, masaüstü ve WebGL istemcisi Test Store (`store: test`) ve web ödemesi
  (`stripe`, `paddle`, `iyzico`) denemelerinin sonucunu kalıcı bir kuyruk üzerinden `POST /sdk/v1/events` ile gönderir. iOS ve
  Android'de olayları yerel SDK gönderir; köprü ayrıca olay üretmez. `ObserverMode` açıkken olay gönderilmez.
- Yerel katman MonaryoSwift ve Monaryo Android'in 1.4.0 kaynaklarının aynasıdır.
- `Monaryo.SetPaywallVariablesAsync(variables)`: paywall metinlerindeki `{{custom.ad}}` değerleri. Editor, masaüstü ve WebGL'de yerel
  paywall olmadığından etkisizdir.
- Yerel paywall yeni bileşenleri çizer: geri sayım, video, karusel, plan sekmeleri, koşullu görünürlük ve çıkış teklifi.

### Fixed

- Paywall: uzun başlık kapatma düğmesinin altına girmiyor; düğme görünürken içeriğin üstünde boşluk bırakılır.
- Paywall örneği telefonda ekran yoğunluğuna göre büyütülür ve güvenli alana çizilir; önceden çok küçüktü ve çentiğin altında kalıyordu.
- Ağa uzun süre çıkmayan cihazda süresi dolmuş hak açık kalmaz: önbellek kaydı üç günden eskiyse `expiresAt` zamanı geçmiş
  haklar etkin sayılmaz (sözleşme bölüm 7). Daha yeni kayıtta sunucunun son hesabı geçerlidir.

### Changed

- `informational` doğrulama kipinde geçici hak varsayılan olarak açıktır: sunucuya ulaşılamadığı için `network_error` ya da `5xx` ile biten
  satın alma, koşullar sağlanınca artık başarılı döner. Eski davranış için `OfflinePurchaseAccess` değerini `false` verin. `enforced` kipinde varsayılan kapalıdır.

## [1.3.0] - 2026-12-14

### Added

- Karşılama akışları (sözleşme 7.4): `PresentFlowAsync(flowId, options)`, `FlowOptions.OnRequestNotifications`, `FlowResult`
  (`Completed`, `Dismissed`, `Error`) ve `Monaryo.FlowClosed` olayı. Bildirim iznini oyun ister; indirme ve gösterim hataları `Error`
  sonucudur. Editor, masaüstü ve WebGL'de `presentation_unavailable` döner.
- `MonaryoErrorCode.FlowNotFound` (`flow_not_found`).
- Rezerve abone özniteliği `$refundDataConsent` (Apple iade incelemesi için bilgi paylaşma izni).
- Yerel katman MonaryoSwift 1.3.0 ve Monaryo Android 1.3.0 aynasıdır.

## [1.2.0] - 2026-12-14

### Added

- Amazon Appstore (yalnız Android, sözleşme 3.12): `MonaryoConfiguration.AndroidStore`, `monaryoAmazon=true` Gradle ayarı, gözlemci kipi için
  `RecordAmazonPurchaseAsync(...)` ve `Store.Amazon`.
- Plan değişimi: `ChangeSubscriptionAsync(package, replacementMode, oldProductId)`.
  Google Play'de eski satın alma jetonu otomatik bulunur ve `SubscriptionReplacementMode` ile kip seçilir; App Store'da değişimi
  abonelik grubu yönetir.
- Gözlemci kipi: `MonaryoConfiguration.ObserverMode`, `RecordPurchaseAsync(...)`, `SyncPurchasesAsync()`. Uygulama kendi satın alma
  kodunu korur; SDK işlem bitirmez, onaylamaz ve tüketmez.
- Yerleşimler (placement): `GetOfferingsAsync(placement)`, `PresentPaywallForPlacementAsync(placement)`; önbellek
  yerleşim başınadır, paywall olayları yerleşimi bildirir.
- Hata kodları: `observer_mode_enabled`, `observer_mode_required`, `transaction_not_found`, `no_active_subscription`.
- Web ödemesi (sözleşme 3.11): Editor, masaüstü ve WebGL'de Test Store kapalıyken paketler Stripe, Paddle ya da iyzico ile satın
  alınır. Masaüstü ve Editor sistem tarayıcısını açıp sonucu sunucudan sorarak bekler; WebGL aynı sekmede ya da yeni pencerede
  (`Plugins/WebGL/MonaryoBrowser.jslib`) öder. iOS ve Android oyuncularında web ödemesi başlatılmaz.
- `Package.WebProduct` (`WebProduct`); web fiyatı olan paketler gerçek fiyatla listelenir.
- `Monaryo.PurchasePackageAsync(Package, PurchaseOptions, CancellationToken)`, `PurchaseOptions`, `CheckoutBuyer`,
  `CheckoutMode`; `MonaryoConfiguration.CheckoutMode`, `SuccessUrl`, `CancelUrl`.
- `Monaryo.ResumeCheckoutAsync()` → `ResumeCheckoutResult` (`Completed`, `Pending`, `Cancelled`, `Expired`, `Failed`); `Configure`
  sırasında kendiliğinden başlar. `Checkout`, `CheckoutStatus`.
- Açık ödeme oturumu ve `Idempotency-Key` istekten önce cihaza yazılır; ağ kesintisinde ve yeniden açılışta aynı ödeme için ikinci
  oturum açılmaz. Alıcı bilgisi saklanmaz.
- `Store.Paddle`, `Store.Iyzico`; hata kodları `return_url_not_allowed`, `buyer_required`, `already_subscribed`,
  `web_payments_not_configured`, `checkout_not_found`,
  `checkout_in_progress`, `checkout_rejected`, `secret_key_only`, `no_web_subscription`.
- Paywall örneği web fiyatını gösterir; vazgeçme, bekleyen ödeme ve alıcı bilgisi formunu işler.

### Fixed

- WebGL'de `429`/`502`/`503`/`504` sonrası yeniden deneme beklemesi hiç tamamlanmıyordu (`Task.Delay` iş parçacığı ister); bekleme
  artık oyuncu döngüsünde yürür.
- Satın alma tamamlanmadan önce yola çıkan eski `CustomerInfo` yanıtı, sonra gelen güncel hakları ezmez (Editor, masaüstü, WebGL).
- `PlayerPrefs`'ten silinen kayıtlar hemen diske yazılır.

## [1.1.0] - 2026-12-12

### Added

- Yerel paywall: `Monaryo.PresentPaywallAsync(offeringId = null)` → `PaywallResult` (`Purchased`, `Restored`,
  `Cancelled`, `Error`). iOS'ta MonaryoSwift `PaywallViewController` (tam ekran), Android'de `Monaryo.presentPaywall`
  kullanılır. Sunum hataları fırlatılmaz, `Error` sonucu olur.
- Customer Center: `Monaryo.PresentCustomerCenterAsync(CustomerCenterOptions = null)` → `CustomerCenterResult`
  (`Dismissed`, `Restored`, `Error`); `CustomerCenterOptions` (destek e-postası/adresi, dil, metin geçersiz kılmaları).
- `Monaryo.PaywallClosed` ve `Monaryo.CustomerCenterClosed` olayları (ana iş parçacığında).
- Mağaza teklifleri (sözleşme 3.8): `GetOffersAsync(productId)` → `StoreOffer` listesi (`StoreOfferKind`:
  `Promotional`, `WinBack`, `OfferCode`, `DeveloperOffer`, `Unknown`), `PurchasePackageAsync(package, offer)` ve
  `PresentOfferCodeRedemptionAsync(offer)` (iOS'ta App Store kod ekranı; Android ve Editor'de kullanım adresi).
- İmzalı yanıt doğrulama (sözleşme 3.7): `MonaryoConfiguration.EntitlementVerification` (`Disabled`,
  `Informational` (varsayılan), `Enforced`), `MonaryoConfiguration.SigningPublicKeys` ve `CustomerInfo.Verification`
  (`NotRequested`, `Verified`, `Failed`). Editor, masaüstü ve WebGL istemcisi her denemede yeni `X-Monaryo-Nonce`
  gönderir, yanıtı saf C# Ed25519 (RFC 8032) doğrulamasıyla denetler, anahtarları `GET /sdk/v1/keys` ile alıp
  `PlayerPrefs`'te saklar; `Enforced` kipinde güvenilmez yanıt önbelleğe yazılmaz.
- Yeni hata kodları: `signature_verification_failed`, `offer_not_supported`, `offer_not_found`, `offer_not_eligible`,
  `invalid_nonce`, `presentation_unavailable`, `paywall_not_available` (Swift `paywall_unavailable` da bu koda
  çevrilir), `paywall_no_packages`, `unsupported_paywall_schema`, `invalid_paywall`.
- Android `.androidlib`: Tink 1.24.0 (Ed25519) ve activity-compose 1.8.2 bağımlılıkları; com.monaryo manifesti
  (`MonaryoPresentationActivity`) ve kaynakları (`monaryo_themes.xml`) `vendor/manifest` ve `vendor/res` altına aynalanır.
- Apple gizlilik bildirimi `PrivacyInfo.xcprivacy`; Unity, iOS dışa aktarımında UnityFramework bildirimiyle birleştirir.
- Oyun cüzdanı (sözleşme 3.10): `Monaryo.GetWalletAsync()`, `GetWalletTransactionsAsync(currency, limit, cursor)` ve
  `SpendCurrencyAsync(currency, amount, reference, idempotencyKey)`; `Wallet`, `WalletBalance`, `WalletTransaction`,
  `WalletTransactionPage`, `WalletOperation`, `WalletTransactionReasons`. Harcama bütün otomatik denemelerde aynı
  `Idempotency-Key` ile gider; anahtar `MonaryoException.IdempotencyKey` ile okunur.
- `MonaryoErrorCode`: `InsufficientBalance`, `IdempotencyKeyReused`, `ClientSpendDisabled`, `CurrencyNotFound`, `BalanceLimitExceeded`.
- `Enforced` kipte imzası doğrulanamayan `429`/`5xx` yanıtı, gövdesi okunmadan geçici sunucu hatası olur (sözleşme 3.7.3);
  diğer bütün durumlarda imza zorunludur.

### Changed

- iOS ve Android cihazda `UseTestStore = true` artık yerel SDK'yı Test Store kipinde kullanır (önceden C# istemcisi
  kullanılıyordu); böylece yerel paywall ve Customer Center QA derlemelerinde de çalışır. Editor varsayılanı değişmedi.
- Yerel MonaryoSwift ve com.monaryo aynaları 1.1.0 sürümüne güncellendi.

### Fixed

- Android köprüsü Test Store paketlerinde ve satın almalarında Play nesnelerine erişip istisna fırlatmaz
  (`storeProductDetails`, `storePurchase` / `transactionId` kullanılır); paket JSON'unda `isTestStoreProduct` taşınır.

## [1.0.0] - 2026-12-01

### Added

- İlk sürüm: Task tabanlı C# API (`Configure`, `GetCustomerInfoAsync`, `CachedCustomerInfo`, `CustomerInfoUpdated`,
  `GetOfferingsAsync`, `PurchasePackageAsync`, `RestorePurchasesAsync`, `SyncPurchasesAsync`, `LogInAsync`,
  `LogOutAsync`, `GetAppUserIdAsync`, `IsAnonymousAsync`, abone öznitelikleri).
- iOS'ta MonaryoSwift (StoreKit 2), Android'de com.monaryo (Play Billing 8.3.0) köprüleri; Unity Editor'de Monaryo
  Test Store istemcisi.
- Tek tip `MonaryoException` hata kodları, derleme denetimi (`MonaryoBuildValidator`) ve iOS Xcode sonrası işlemi.

