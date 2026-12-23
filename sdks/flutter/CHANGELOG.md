# Değişiklik günlüğü

Bu paketteki önemli değişiklikler bu dosyada tutulur.
Biçim [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) kurallarına, sürümler
[Semantic Versioning](https://semver.org/spec/v2.0.0.html) kurallarına uyar.

## [1.5.0] - 2026-12-23

### Added

- Uygulamadan web ödemesi (sözleşme 3.11.7): `isWebPurchaseAvailable(package)`, `purchaseOnWeb(package)`. Paket mağaza yerine ödeme sağlayıcısının sayfasında, uygulama içinde
  satılır; konsoldaki ayar ve ülke listesine uyulur. Yeni hata kodları: `web_checkout_not_allowed`,
  `web_checkout_country_not_allowed`, `checkout_failed`.
- Paywall çıkış anketi (`exitSurvey`, sözleşme 7.1): satın almadan kapatınca (çıkış teklifinden sonra) "neden?" sorusu alt
  sayfada sorulur; sıklık (`session`/`days`) ve `sampleRate` cihazda uygulanır. Seçilen yanıt `paywall_survey_response` olayıyla
  (`surveyOption`) gönderilir, "Geç" olay üretmez. Yeni türler: `PaywallExitSurvey`, `PaywallExitSurveyModel`,
  `PaywallEventType.paywallSurveyResponse`, `PaywallEvent.surveyOption`, `PaywallSdkStrings.surveySkip`.
- Web ödemesinde kupon (sözleşme 3.11.2): `purchaseOnWeb(package, couponCode:)` ve `PurchaseOptions.couponCode`; kupon hatası
  sunucunun `coupon_…` koduyla `MonaryoException` olur.
- `Monaryo.beginRefundRequest(productId)` ve Customer Center iadesi iOS'ta StoreKit 2 iade ekranıyla açılır (iOS 15+); ekran
  açılamazsa Apple'ın iade sayfasına düşülür.
- `Monaryo.showInAppMessages()`: Android'de Google Play'in işlemsel uygulama içi iletilerini gösterir (eklentiye Android katmanı
  eklendi, Play Billing 8.0.0); iOS'ta bekletilen App Store iletilerini gösterir.

### Changed

- Customer Center'ın iOS'taki "İade iste" eylemi artık yalnız Apple'ın web sayfasını açmaz; önce StoreKit iade ekranını dener.

## [1.4.2] - 2026-12-19

### Added

- `Monaryo.deferStoreMessages()` ve `Monaryo.showStoreMessages()`: iOS 16+'da App Store iletilerini (ödeme sorunu, fiyat artışı onayı, win-back) bekletir ve uygun anda gösterir. iOS dışında bir şey yapmaz.

### Fixed

- Konsolda "tüketilebilir" türüyle tanımlanan Google Play ürünleri artık tekliflerle birlikte sunucudan gelir
  (`consumableProducts`, sözleşme 3.4.5) ve satın almadan sonra tüketilir. Önceden yalnız `consumableProductIds` ile
  verilen ürünler tüketiliyordu; listede olmayan ürünün ikinci alımı `ITEM_ALREADY_OWNED` ile düşüyordu.

## [1.4.1] - 2026-12-19

### Added

- Customer Center metinleri 30 dilde: tr, en, de, fr, es, pt, it, ar, ru, ja, he, nl, pl, uk, ro, cs, hu, el, bg, sv, da, nb, fi, zh, ko, hi, id, vi, th, az. Daha önce yalnız Türkçe ve İngilizceydi.
  Bölge eki atılır, SDK'da olmayan dil İngilizceye düşer; metin geçersiz kılmaları aynen çalışır.
- Paywall'un dönem adları ve hata iletileri 30 dilde; daha önce 8 dildeydi.

### Fixed

- Customer Center Arapça ve İbranicede uygulamanın yönünden bağımsız olarak sağdan sola çizilir.

## [1.4.0] - 2026-12-17

### Added

- Sunucuya ulaşılamazken geçici hak (sözleşme 7.7): satın alma ağ hatası ya da `5xx` yüzünden bildirilemezse, mağazanın cihazda doğruladığı
  işlem hakkı en çok 3 gün geçici olarak açar. `EntitlementInfo.isProvisional` ve `CustomerInfo.hasProvisionalEntitlements` bunu bildirir;
  sunucu dönünce işlem gönderilir ve sunucunun yanıtı geçerli olur. `offlinePurchaseAccess` ile açılır ya da kapatılır.
- Apple Ads kaynağı (sözleşme 3.15): `collectAppleAdsAttribution()` AdServices jetonunu gönderir, sunucu kampanya kimliklerini müşterinin özniteliklerine
  yazar. Yalnız çağrılınca toplanır. Jeton alınamazsa `apple_ads_unavailable` döner.
- Paket, Apple Ads jetonu için iOS ve macOS yerel kodu içerir (CocoaPods ve Swift Package Manager). Öteki platformlar saf Dart kalır.
- Web satın alma bağlantısı (sözleşme 3.16): `redeemWebPurchase(…)`, kimliksiz ödeyen alıcının kodunu ya da uygulamayı açan adresi alıp satın almayı
  o anki kullanıcıya bağlar. Yeni hata kodları: `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`.
- `insufficient_funds` hata nedeni sabiti (sözleşme 7.5): Android SDK'nın yetersiz bakiyede bildirdiği nedendir.
- Customer Center iptal ve iade akışı (sözleşme 3.14): konsolda açıldığında "Aboneliği iptal et" ve "İade iste" eylemleri isteğe
  bağlı neden anketi, nedene uygun bir teklif ve ardından mağazanın ekranını gösterir. Her adımda doğrudan mağazaya geçilebilir;
  ayar 3 saniyede okunamazsa mağaza beklemeden açılır. Akış kapalıysa ekran değişmez.
  Sayfalar `onOpenUrl` ile açılır; iade Apple ve Google'ın web sayfasında istenir.
- `CustomerCenterActionType` iki yeni değer aldı: `cancelSubscription`, `requestRefund`. Bu enum üzerinde `default` olmadan `switch` yazan kod
  yeni değerleri de ele almalıdır. `CustomerCenterStrings`'in yeni alanları İngilizce varsayılan metin taşır.
- Satın alma hata nedenleri (sözleşme 7.5): `MonaryoException.failureReason` ve `MonaryoException.storeCode`. Neden bütün
  platformlarda aynıdır (`MonaryoFailureReason` sabitleri: `cancelled`, `pending`, `network_error`, `store_unavailable`,
  `billing_unavailable`, `feature_not_supported`, `product_not_available`, `product_already_owned`, `product_not_owned`,
  `offer_not_eligible`, `offer_invalid`, `not_entitled`, `developer_error`, `store_problem`); `storeCode` mağazanın ham
  kodudur (ör. `SERVICE_UNAVAILABLE(2)`, `StoreKitError.networkError`). Var olan `code` değerleri değişmedi.
- Satın alma denemesi olayları (sözleşme 3.6.1): `purchase`, teklifli satın alma, `changeSubscription`, `MonaryoPaywall`,
  web/masaüstü ödemesi ve `restorePurchases` sonucu SDK tarafından kendiliğinden `purchase_completed`, `purchase_cancelled`,
  `purchase_pending`, `purchase_failed`, `restore_completed` ya da `restore_failed` olarak olay kuyruğuna yazılır. Gözlemci
  kipinde gönderilmez; olay gönderimi satın almanın sonucunu etkilemez. `PurchaseEvent`, `PurchaseEventType`,
  `PurchaseEventContext` ve `Monaryo.pendingPurchaseEvents`.
- Satın almanın aboneye bağlanması (sözleşme 7.6): her satın almada iOS'ta `appAccountToken`, Android'de
  `obfuscatedAccountId` gönderilir. `monaryoAppAccountToken(appUserId)`, `monaryoObfuscatedAccountId(appUserId)` ve özel
  mağaza katmanları için `MonaryoAccountStore`.
- Günlük düzeyi: `Monaryo.configure(logLevel: …)` ve `Monaryo.logLevel` (`MonaryoLogLevel.none`, `error`, `warn`, `info`,
  `debug`; varsayılan `warn`). SDK'nın bütün günlük satırları bu ayara bağlıdır.
- `StoreTransaction.failureReason` ve `StoreTransaction.storeCode` (özel `MonaryoStore` katmanları için, isteğe bağlı).
- Paywall'da geri sayım (biten sayaç yeniden başlamaz; bitince başka teklife geçebilir), video, yana kaydırılan sayfalar, plan
  sekmeleri ve koşullu görünürlük. Belgedeki tanınmayan bileşen atlanır.
- `Monaryo.setPaywallVariables(...)`: paywall metinlerindeki `{{custom.ad}}` değerleri. Yalnız bellekte tutulur, sunucuya
  gönderilmez, `logOut` ile silinir.
- Çıkış teklifi: kullanıcı satın almadan kapatınca ikinci ekran sıklık sınırı içinde bir kez gösterilir
  (`OfferingPaywall.exitOffer`); olayları `exitOffer: true` taşır. `trackPaywallEvent` isteğe bağlı `exitOffer` alır.
- `videoBuilder` (`MonaryoPaywall`, `MonaryoPlacementPaywall`, `MonaryoFlowView`, `presentFlow`): iOS, Android ve masaüstünde
  videoyu oynatan widget; verilmezse kapak görseli gösterilir. Flutter web'de tarayıcının oynatıcısı kullanılır.

### Changed

- `informational` doğrulama kipinde geçici hak varsayılan olarak açıktır: sunucuya ulaşılamadığı için `network_error` ya da `5xx` ile biten
  satın alma, koşullar sağlanınca artık başarılı döner. Eski davranış için `offlinePurchaseAccess` değerini `false` verin. `enforced` kipinde varsayılan kapalıdır.
- `MonaryoPurchaseCancelled` `failureReason: cancelled` taşır; isteğe bağlı `storeCode` parametresi eklendi.
- Web ödemesinde başarısız ödeme (`store_error`) `failureReason: store_problem`, sonuçlanmayan ödeme (`payment_pending`)
  `failureReason: pending` taşır.

### Fixed

- Ağa uzun süre çıkmayan cihazda süresi dolmuş hak açık kalmaz: önbellek kaydı üç günden eskiyse `expiresAt` zamanı geçmiş
  haklar etkin sayılmaz (sözleşme bölüm 7). Daha yeni kayıtta sunucunun son hesabı geçerlidir.

## [1.3.0] - 2026-12-14

### Added

- Karşılama akışları (sözleşme 3.13 ve 7.4): `presentFlow(context, flowId, ...)`, `getFlow(flowId)`, `MonaryoFlowView`, `trackFlowEvent(...)`,
  `FlowResult` ve `FlowEvent`. Bildirim iznini uygulama `onRequestNotifications` ile ister. Yanıt öznitelikleri sunucuda yazılır.
- `MonaryoErrorCode.flowNotFound` (`flow_not_found`).
- Rezerve abone özniteliği `$refundDataConsent` (Apple iade incelemesi için bilgi paylaşma izni): `SubscriberAttributeKeys.refundDataConsent`.

### Fixed

- Akış belgesi ayrıştırıcısı tanımadığı bileşen türlerini ve isteğe bağlı alanları hata vermeden atlar.
- `MonaryoFlowView` akış sürerken ağaçtan kaldırıldığında `flow_dismissed` olayı bir kez gönderilir; kaldırılan widget üzerinde
  durum güncellenmez.

## [1.2.0] - 2026-12-14

### Added

- Amazon Appstore (yalnız Android, sözleşme 3.12): isteğe bağlı `monaryo_flutter_amazon` paketi ve `configure(store: AmazonAppstore())`,
  `MonaryoAmazonStore`, `usesAmazonAppstore`, gözlemci kipi için `recordAmazonPurchase(...)` ve `Store.amazon`.
- Plan değişimi: `changeSubscription(package, replacementMode:, oldProductId:)`.
  Google Play'de eski satın alma jetonu otomatik bulunur ve `SubscriptionReplacementMode` ile kip seçilir; App Store'da değişimi
  abonelik grubu yönetir.
- Gözlemci kipi: `configure(observerMode: true)`, `recordPurchase(...)`, `syncPurchases()`. Uygulama kendi satın alma
  kodunu korur; SDK işlem bitirmez, onaylamaz ve tüketmez.
- Yerleşimler (placement): `getOfferings(placement:)`, `MonaryoPlacementPaywall` ve `OfferingPaywall.placement`; önbellek
  yerleşim başınadır, paywall olayları yerleşimi bildirir.
- Hata kodları: `observer_mode_enabled`, `observer_mode_required`, `transaction_not_found`, `no_active_subscription`.
- `cachedCustomerInfo`: cihazdaki son bilgi, ağa çıkmadan.
- Web ödemesi (sözleşme 3.11) Flutter web ve masaüstünde: `purchase` Stripe, Paddle ya da iyzico ödeme sayfasını açar,
  sonucu `GET /sdk/v1/checkouts/{id}` ile doğrular. `configure(webCheckout:, checkout:, successUrl:, cancelUrl:,
  openCheckoutUrl:, checkoutPollInterval:, checkoutPollTimeout:)`, `purchase(package, options: PurchaseOptions(...))`,
  `resumeCheckout()`, `usesWebCheckout`; `CheckoutMode`, `CheckoutCancellation`, `CheckoutBuyer`, `Checkout`,
  `CheckoutStatus`, `ResumeCheckoutResult`, `ResumeCheckoutStatus`. macOS'ta yalnız `webCheckout: true` ile açılır. iOS ve
  Android'de web ödemesi başlatılmaz; mağaza ve Test Store akışları değişmedi.
- `Package.webProduct`, `WebProduct`, `WebProductDetails`; `MonaryoPaywall` web fiyatını, aylık karşılığı ve deneme gününü
  gösterir, ödeme beklenirken vazgeçme düğmesi sunar (`purchaseOptions`).
- `Store.paddle`, `Store.iyzico`, `Store.isWeb`; `MonaryoPlatform.web`, `macos`, `windows`, `linux`.
- Customer Center: `getWebManagementUrl`, `CustomerCenterActionType.manageWebSubscription`, `webManagementNotice`.
- Hata kodları: `return_url_not_allowed`, `buyer_required`, `already_subscribed`, `web_payments_not_configured`,
  `checkout_not_found`, `checkout_in_progress`, `checkout_rejected`, `secret_key_only`, `no_web_subscription`.
- Bağımlılıklar: fiyat biçimi için `intl`, tarayıcı erişimi için `web`.

### Changed

- Flutter web, Windows ve Linux'ta `configure` artık `unsupported_platform` vermez, web ödemesini kullanır; eski davranış
  `webCheckout: false` ile sürer.
- Customer Center web aboneliği için App Store ya da Google Play yönetim sayfasını açmaz.
- `Store`, `MonaryoPlatform` ve `CustomerCenterActionType` yeni değerler aldı: `default` dalı olmayan `switch`
  ifadelerinize bu değerleri ekleyin.

## [1.1.0] - 2026-12-12

### Added

- İmzalı yanıt doğrulama (sözleşme 3.7): `configure(entitlementVerification:, signingPublicKeys:)`,
  `EntitlementVerificationMode` (`disabled`, `informational`, `enforced`), `VerificationResult` ve
  `CustomerInfo.verification`. Her istekte `X-Monaryo-Nonce`; anahtarlar gömülü ya da `GET /sdk/v1/keys` ile alınıp
  cihazda saklanır (anahtar döndürmede yeniden okunur). Ed25519 için `cryptography`, SHA-256 için `crypto` bağımlılığı.
- Teklifler (sözleşme 3.8): `getOffers({productId})`, `StoreOffer`, `StoreOfferKind`, `purchase(package, offer:)`
  (Apple promosyon teklifi `POST /sdk/v1/offers/sign` ile, Apple win-back, Google temel plan teklifi),
  `redeemOfferCode()`; `MonaryoOfferStore` mağaza arayüzü.
- Test Store (sözleşme 3.9): `configure(useTestStore:)`, `TestStoreProductDetails`, `Package.isTestStoreProduct`,
  `TestStoreOnlyStore`; satın alma `POST /sdk/v1/test-store/purchases`, geri yükleme sunucudan zorla yenileme.
- Customer Center: `MonaryoCustomerCenter`, `showMonaryoCustomerCenter`, `CustomerCenterOptions`,
  `CustomerCenterStrings` (tr, en) ve saf `CustomerCenterRenderModel`.
- Yerel paywall: `MonaryoPaywall` widget'ı (`contracts/paywall-v1.json`), saf `PaywallRenderModel` (yerel ayar, RTL,
  açık/koyu palet, yer tutucular), `Offering.paywall` ve `Offerings.experiment`.
- Paywall olayları: `paywall_impression`, `paywall_close`, `purchase_started` (`POST /sdk/v1/events`), kalıcı
  çevrimdışı kuyruk; `trackPaywallEvent`, `flushPaywallEvents`.
- Abone öznitelikleri: `setAttributes`, `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`,
  `setAttConsentStatus`, `setAdvertisingId` (`POST /sdk/v1/subscribers/{appUserId}/attributes`).
- Hata kodları: `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled`,
  `signature_verification_failed`, `offer_not_supported`.
- `Store.test` mağaza değeri.
- README: uygulamanın gizlilik bildirimine ve App Privacy yanıtlarına eklenecek veri türleri.
- Oyun cüzdanı (sözleşme 3.10): `getWallet()`, `getWalletTransactions({currency, limit, cursor})` ve
  `spendCurrency({currency, amount, reference, idempotencyKey})`; `Wallet`, `WalletBalance`, `WalletTransaction`,
  `WalletTransactionPage`, `WalletOperation`, `WalletTransactionReasons`. Harcama bütün otomatik denemelerde aynı
  `Idempotency-Key` ile gider; anahtar `MonaryoException.idempotencyKey` ile okunur.
- `MonaryoErrorCode`: `insufficientBalance`, `idempotencyKeyReused`, `clientSpendDisabled`, `currencyNotFound`,
  `balanceLimitExceeded`.
- `enforced` kipte imzası doğrulanamayan `429`/`5xx` yanıtı, gövdesi okunmadan geçici sunucu hatası olur (sözleşme 3.7.3);
  diğer bütün durumlarda imza zorunludur.

### Changed

- `getOfferings`: `country` ve `appVersion` (yeni `configure(appVersion:)`) sorgu parametreleri; son başarılı yanıt
  önbelleğe alınır, ağ hatasında önbellekten döner.
- SDK başlığı `X-Monaryo-SDK: flutter/1.1.0`.
- `MonaryoException.isRetryable` artık bütün `5xx` yanıtlarında `true` döner (önceden yalnız `502`, `503`, `504`).

### Fixed

- Paywall metinlerinde değeri boş olan yer tutucu (ör. Test Store'da fiyatsız üründe `{{price}}`) artık bitişiğindeki
  ayraçla birlikte kaldırılıyor; düğmede "/ yıl ile devam et" gibi yarım metin kalmıyor. Kural JS SDK'sıyla aynı.

## [1.0.0] - 2026-12-01

### Added

- İlk sürüm: Monaryo SDK sözleşmesi v1 (`/sdk/v1/*`) desteği.
- `configure`, `getCustomerInfo`, `getOfferings`, `purchase`, `restorePurchases`, `logIn`, `logOut`,
  `customerInfoStream`.
- iOS StoreKit 2 JWS, Android Play Billing `purchaseToken` doğrulaması.
