# Değişiklik günlüğü

`@monaryo/react-native` paketindeki önemli değişiklikler bu dosyada tutulur.
Biçim [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/) kurallarını izler; sürümler
[Semantic Versioning](https://semver.org/spec/v2.0.0.html) ile numaralandırılır. Yerel katmandaki değişiklikler
için ayrıca `sdks/swift/CHANGELOG.md` ve `sdks/android/CHANGELOG.md` dosyalarına bakın.

## [1.5.0] - 2026-12-23

### Added

- Uygulamadan web ödemesi (sözleşme 3.11.7): `isWebPurchaseAvailable(pkg)`, `purchaseOnWeb(pkg)`. Paket mağaza yerine ödeme sağlayıcısının sayfasında, uygulama içinde
  satılır; konsoldaki ayar ve ülke listesine uyulur. Yeni hata kodları: `web_checkout_not_allowed`,
  `web_checkout_country_not_allowed`, `checkout_failed`.
- Kupon (1.5.0, sözleşme 3.11.2): `purchaseOnWeb(pkg, couponCode?)` kodu yerel SDK'ya iletir (boşluklar kırpılır, boşsa gönderilmez). Uygulanamayan
  kupon ödeme sayfasını açmaz; `MonaryoErrorCode` kupon kodlarını içerir (`coupon_invalid`, `coupon_expired`, `coupon_limit_reached`,
  `coupon_customer_limit`, `coupon_not_applicable`, `coupon_currency_mismatch`, `coupon_amount_too_high`, `coupon_provider_unsupported`,
  `coupon_duration_unsupported`, `coupon_trial_unsupported`, `coupon_provider_permission`).
- Çıkış anketi (1.5.0, sözleşme 7.1): `presentPaywall` yerel paywall'u açtığı için belgede `exitSurvey` varsa anket iOS ve Android'de kendiliğinden
  sorulur ve `paywall_survey_response` olayı yerel SDK'dan gönderilir; ek kod gerekmez. Sonuç anket kapanınca bir kez döner.

## [1.4.2] - 2026-12-19

### Added

- `getFlow(flowId)`: yayındaki akışı `{ id, version, document }` olarak indirir (sözleşme 3.13.1); belge sunucunun gönderdiği haliyle gelir.
- `deferStoreMessages()`: iOS 16+'da App Store iletilerini bekletir; `showInAppMessages()` iOS'ta bekleyenleri gösterir. Android'de bir şey yapmaz.

### Changed

- `showInAppMessages()` iOS'ta artık bekletilen App Store iletilerini gösterir (önceden iOS'ta bir şey yapmıyordu).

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
- `MonaryoError.failureReason` ve `MonaryoError.storeCode`: mağaza kaynaklı satın alma hatasının platformdan bağımsız nedeni
  (sözleşme 7.5) ve mağazanın ham kodu; iOS ve Android köprüleri yerel hatadan doldurur. `PurchaseFailureReason` sabitleri.
  `code` değerleri değişmedi.
- `setLogLevel(level)`: `'none' | 'error' | 'warn' | 'info' | 'debug'`; yerel SDK'nın `Monaryo.logLevel` değerine iletilir,
  `configure` çağrısından önce de kullanılabilir.
- `restorePurchases({ syncWithAppStore })`: yalnız iOS'ta önce `AppStore.sync()` çağrılır; Android'de yok sayılır.
- `showInAppMessages()`: Android'de Play'in uygulama içi iletilerini etkin Activity'de gösterir; iOS'ta bir şey yapmadan çözülür.
- App Store'dan başlatılan satın alma (yalnız iOS 16.4+): `configure({ onPurchaseIntent })` dinleyicisi
  `{ productIdentifier, winBackOfferIdentifier }` alır ve `'purchaseNow'` ya da `'defer'` döndürür (köprü kararı bekler);
  ertelenen satın alma `purchaseIntent(productIdentifier)` ile başlatılır. Dinleyici verilmezse yerel varsayılan (hemen satın al)
  korunur. `PurchaseIntent`, `PurchaseIntentDecision`, `PurchaseIntentListener` tipleri.
- `appAccountToken(appUserId)` ve `obfuscatedAccountId(appUserId)` (sözleşme 7.6): gözlemci kipinde kendi satın alma kodunu
  kullanan uygulamalar için; eşzamanlıdır, yeni bağımlılık getirmez.
- `LogLevel` ve `RestorePurchasesOptions` tipleri.
- `setPaywallVariables(variables)`: paywall metinlerindeki `{{custom.ad}}` değerleri (`PaywallVariables`).
- Hazır paywall yeni bileşenleri çizer: geri sayım, video, karusel, plan sekmeleri, koşullu görünürlük ve çıkış teklifi.

### Changed

- `informational` doğrulama kipinde geçici hak varsayılan olarak açıktır: sunucuya ulaşılamadığı için `network_error` ya da `5xx` ile biten
  satın alma, koşullar sağlanınca artık başarılı döner. Eski davranış için `offlinePurchaseAccess` değerini `false` verin. `enforced` kipinde varsayılan kapalıdır.
- Yerel katman MonaryoSwift 1.4.0 ve Monaryo Android 1.4.0 aynasıdır. Satın alma ve geri yükleme denemesi
  olaylarını (sözleşme 3.6.1) yerel SDK kendisi gönderir; bu paket ayrıca olay göndermez.

### Fixed

- Paywall: uzun başlık kapatma düğmesinin altına girmiyor; düğme görünürken içeriğin üstünde boşluk bırakılır.
- iOS: `MonaryoReactNative.mm`, Codegen'in ürettiği arayüzle çelişen bir `_Nullable` yüzünden derlenmiyordu (`offlinePurchaseAccess`).
- Ağa uzun süre çıkmayan cihazda süresi dolmuş hak açık kalmaz: önbellek kaydı üç günden eskiyse `expiresAt` zamanı geçmiş
  haklar etkin sayılmaz (sözleşme bölüm 7). Daha yeni kayıtta sunucunun son hesabı geçerlidir.

## [1.3.0] - 2026-12-14

### Added

- Karşılama akışları (sözleşme 7.4): `presentFlow(flowId, { onRequestNotifications })` ve `FlowResult`
  (`completed`, `dismissed`, `error`). Bildirim iznini uygulama ister; indirme ve gösterim hataları `error` sonucudur.
- `MonaryoErrorCode.FlowNotFound` (`flow_not_found`).
- Rezerve abone özniteliği `$refundDataConsent` (Apple iade incelemesi için bilgi paylaşma izni).
- Yerel katman MonaryoSwift 1.3.0 ve Monaryo Android 1.3.0 aynasıdır.

## [1.2.0] - 2026-12-14

### Added

- Amazon Appstore (yalnız Android, sözleşme 3.12): `configure({ android: { store: 'amazon' } })`, `monaryoAmazon=true` Gradle ayarı, Expo
  eklentisinin `amazon.publicKeyPath` seçeneği, gözlemci kipi için `recordAmazonPurchase(...)` ve `'amazon'` mağaza değeri.
- Plan değişimi: `changeSubscription(pkg, { replacementMode, oldProductId })`.
  Google Play'de eski satın alma jetonu otomatik bulunur ve `SubscriptionReplacementMode` ile kip seçilir; App Store'da değişimi
  abonelik grubu yönetir.
- Gözlemci kipi: `configure({ observerMode: true })`, `recordPurchase(...)`, `syncPurchases()`. Uygulama kendi satın alma
  kodunu korur; SDK işlem bitirmez, onaylamaz ve tüketmez.
- Yerleşimler (placement): `getOfferings({ placement })`, `useOfferings({ placement })`, `presentPaywall({ placement })`; önbellek
  yerleşim başınadır, paywall olayları yerleşimi bildirir.
- Hata kodları: `observer_mode_enabled`, `observer_mode_required`, `transaction_not_found`, `no_active_subscription`.
- `Store` değerleri `paddle` ve `iyzico` (web ödemeleri, sözleşme 3.11); web'de alınan haklar uygulamada da görünür.
  Uygulama içinde web ödemesi başlatılmaz.
- Customer Center'da web aboneliği için yönetim açıklaması (tr, en).
- Hata kodları: `return_url_not_allowed`, `buyer_required`, `already_subscribed`,
  `web_payments_not_configured`, `checkout_not_found`,
  `checkout_in_progress`, `checkout_rejected`.

### Fixed

- Android: yerel SDK kaynakları AGP 9'un yerleşik Kotlin desteğiyle derlenmiyordu; kaynak klasörü artık Kotlin kaynaklarına eklenir.

## [1.1.0] - 2026-12-12

### Added

- İmzalı yanıt doğrulama (trusted entitlements, sözleşme 3.7): `configure` seçenekleri `entitlementVerification`
  (`'disabled' | 'informational' | 'enforced'`, varsayılan `informational`) ve `signingPublicKeys` (gömülü Ed25519
  açık anahtarları); `CustomerInfo.verification` (`'notRequested' | 'verified' | 'failed'`).
- Teklifler (sözleşme 3.8): `getOffers(productId?)` → `StoreOffer[]`, `purchasePackage(pkg, { offer })` (iOS: Apple
  `promotional` ve `win_back`; Android: Google `developer_offer`) ve `presentOfferCodeRedemption(offer?)` (iOS: App
  Store teklif kodu ekranı; Android: teklifin `redemptionUrl` adresi). `useOffers(productId?)` hook'u.
- Test Store (sözleşme 3.9): `configure({ useTestStore: true })`; fiyatsız Test Store ürünleri
  (`StoreProduct.isTestStoreProduct`, `StoreProduct.hasPrice`), `Store` tipinde `test` değeri.
- Hazır ekranlar: `presentPaywall({ offeringId? })` (iOS `PaywallViewController`, Android `Monaryo.presentPaywall`) ve
  `presentCustomerCenter({ supportEmail?, supportUrl?, locale?, strings? })` (iOS `CustomerCenterViewController`,
  Android `Monaryo.presentCustomerCenter`). İkisi de ekran kapanınca `{ result, customerInfo, error }` ile çözülür
  (`'purchased' | 'restored' | 'cancelled' | 'error'`).
- Yeni hata kodları: `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled`,
  `signature_verification_failed`, `offer_not_supported`, `presentation_unavailable`, `paywall_unavailable`
  (Kotlin `paywall_not_available` / `paywall_no_packages`), `invalid_paywall` (`unsupported_paywall_schema` dahil).
- Apple gizlilik bildirimi `PrivacyInfo.xcprivacy`, pod'un `MonaryoReactNative_Privacy` kaynak paketiyle uygulamaya girer.
- Oyun cüzdanı (sözleşme 3.10): `getWallet()`, `getWalletTransactions({ currency, limit, cursor })` ve
  `spendCurrency({ currency, amount, reference, idempotencyKey })`; `Wallet`, `WalletBalance`, `WalletTransaction`,
  `WalletTransactionPage`, `WalletOperation`, `WalletTransactionReason`. Harcama bütün otomatik denemelerde aynı
  `Idempotency-Key` ile gider; anahtar `MonaryoError.idempotencyKey` ile okunur.
- `MonaryoErrorCode`: `InsufficientBalance`, `IdempotencyKeyReused`, `ClientSpendDisabled`, `CurrencyNotFound`, `BalanceLimitExceeded`.

### Changed

- Yerel katman MonaryoSwift 1.1.0 ve com.monaryo 1.1.0'a yükseltildi (istek başlığı `swift/1.1.0` /
  `kotlin/1.1.0`).
- Android: yerel paywall ve Customer Center Jetpack Compose ile çizildiği için modülde Compose derleyici eklentisi
  uygulanır. Yeni bağımlılıklar: `com.google.crypto.tink:tink-android:1.24.0`, Compose BOM `2025.06.01` (ui,
  foundation, material3) ve `androidx.activity:activity-compose:1.8.2`. Sürümler kök projede `tinkVersion`,
  `composeBomVersion` ve `activityComposeVersion` ile geçersiz kılınabilir.
- Android: `npm run sync-native` artık yerel SDK'nın `AndroidManifest.xml` ve `res/` kaynaklarını da aynalar;
  modülün bildirimi doğrudan yerel SDK'dan gelir (modal sunum etkinliği `MonaryoPresentationActivity`).
- iOS: podspec SwiftUI, UIKit ve CryptoKit çerçevelerini bağlar.
- Yerel köprü sözleşmesi (`src/specs/NativeMonaryoReactNative.ts`) genişletildi; `configure` ve
  `purchasePackage` yeni parametreler alır. Genel JS API'si geriye dönük uyumludur.

### Fixed

- Android: Test Store paketlerinde (Play `ProductDetails` olmadan) teklif ve satın alma sonucu JSON'a çevrilirken
  oluşan `IllegalStateException` önlendi.

## [1.0.0] - 2026-12-01

### Added

- Monaryo SDK sözleşmesi v1 ile uyumlu ilk sürüm: React Native New Architecture Turbo Module; yerel katmanda
  MonaryoSwift (StoreKit 2) ve com.monaryo (Play Billing 8.3.0). Expo config plugin (development build).
- `configure({ apiKey, appUserId?, baseUrl?, android?: { consumableProductIds } })`: gizli anahtar (`msk_`) reddi,
  kalıcı anonim kimlik.
- `getCustomerInfo({ forceRefresh? })`, `getCachedCustomerInfo()`, `addCustomerInfoUpdateListener` /
  `removeCustomerInfoUpdateListener`.
- `getOfferings()`, `purchasePackage(pkg)` (paket yerel tarafta teklif ve paket kimliğiyle yeniden bulunur),
  `restorePurchases()` ve `syncPurchases()`.
- `logIn(appUserId)`, `logOut()`, `getAppUserId()`, `isAnonymous()`.
- Öznitelikler: `setAttributes` ve `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`,
  `setAdvertisingId`, `setAttConsentStatus` kısayolları; istemci tarafı doğrulama.
- React hook'ları: `useCustomerInfo`, `useOfferings`, `useEntitlement`.
- Tek tip `MonaryoError` (`code`, `status`, `traceId`, `detail`, `fields`, `nativeCode`, `userCancelled`,
  `isRetryable`) ve yerel hata kodlarının eşlenmesi.
