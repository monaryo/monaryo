# Changelog

Monaryo Android SDK'sındaki (`com.monaryo:monaryo-android`) tüm önemli değişiklikler bu dosyada tutulur.
Biçim [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) kurallarını, sürümler
[Semantic Versioning](https://semver.org/spec/v2.0.0.html) kurallarını izler.

## [1.5.0] - 2026-12-23

### Added

- Uygulamadan web ödemesi (sözleşme 3.11.7): `isWebPurchaseAvailable(pkg)`, `purchaseOnWeb(activity, pkg)`. Paket mağaza yerine ödeme sağlayıcısının sayfasında, uygulama içinde
  satılır; konsoldaki ayar ve ülke listesine uyulur. Yeni hata kodları: `web_checkout_not_allowed`,
  `web_checkout_country_not_allowed`, `checkout_failed`.
- Çıkış anketi (1.5.0, sözleşme 7.1): paywall belgesinde `exitSurvey` varsa kullanıcı satın almadan kapatınca (kapatma düğmesi ya da
  geri tuşu; çıkış teklifi varsa o da satın alınmadan kapandıktan sonra) "neden?" sorusu `ModalBottomSheet` olarak sorulur. Sıklık
  (`session`/`days`, paywall kimliğiyle cihazda saklanır) ve `sampleRate` cihazda uygulanır. Seçilen yanıt `paywall_survey_response`
  olayıyla (`surveyOption`) gönderilir, "Geç" olay üretmez; `onDismiss` anket kapanınca bir kez çağrılır. `presentPaywall` de aynı
  davranışı izler. Yeni API: `PaywallDocument.exitSurvey`, `PaywallExitSurvey`, `PaywallSurveyOption`,
  `PaywallEventType.PAYWALL_SURVEY_RESPONSE`, `trackPaywallEvent(..., surveyOption)`. "Geç" düğmesinin metni 30 dilde.
- Web ödemesinde kupon (1.5.0, sözleşme 3.11.2): `purchaseOnWeb(activity, pkg, couponCode = "YAZ25")`. Kod kırpılarak gönderilir,
  boşsa gönderilmez; uygulanamayan kupon ödeme sayfası açılmadan sunucunun `coupon_…` koduyla `MonaryoException` olur
  (`MonaryoException.COUPON_INVALID`, `COUPON_EXPIRED`, `COUPON_PROVIDER_UNSUPPORTED` vb.).

## [1.4.2] - 2026-12-19

### Added

- `MonaryoFlow.documentJson`: akış belgesi sunucunun gönderdiği haliyle JSON metni; tanınmayan alanlar korunur.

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
- Paywall'un SDK'dan gelen metinleri (dönem adları, hata iletileri, video düğmeleri) 30 dilde.

### Fixed

- Customer Center Arapça ve İbranicede uygulamanın yönünden bağımsız olarak sağdan sola çizilir.

## [1.4.0] - 2026-12-17

### Added

- Sunucuya ulaşılamazken geçici hak (sözleşme 7.7): satın alma ağ hatası ya da `5xx` yüzünden bildirilemezse, mağazanın cihazda doğruladığı
  işlem hakkı en çok 3 gün geçici olarak açar. `EntitlementInfo.isProvisional` ve `CustomerInfo.hasProvisionalEntitlements` bunu bildirir;
  sunucu dönünce işlem gönderilir ve sunucunun yanıtı geçerli olur. `offlinePurchaseAccess` ile açılır ya da kapatılır.
- Web satın alma bağlantısı (sözleşme 3.16): `redeemWebPurchase(…)`, kimliksiz ödeyen alıcının kodunu ya da uygulamayı açan adresi alıp satın almayı
  o anki kullanıcıya bağlar. Yeni hata kodları: `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`.
- `insufficient_funds` hata nedeni (sözleşme 7.5): Google Play'in satın alma ayrıntı kodu okunur. Yetersiz bakiye `insufficient_funds`,
  teklife uygun olmayan kullanıcı `offer_not_eligible` olur; ayrıntı `storeCode` içinde eğik çizgiyle yazılır. `code` değişmez.
- Customer Center iptal ve iade akışı (sözleşme 3.14): konsolda açıldığında "Aboneliği iptal et" ve "İade iste" eylemleri isteğe
  bağlı neden anketi, nedene uygun bir teklif ve ardından mağazanın ekranını gösterir. Her adımda doğrudan mağazaya geçilebilir;
  ayar 3 saniyede okunamazsa mağaza beklemeden açılır. Akış kapalıysa ekran değişmez.
  Teklifler: Google teklifi, plan değişikliği, duraklatma (Play ekranında), destek, ileti ve süreli erişim. İade, Google'ın iade sayfasında istenir.
- Hata nedenleri (sözleşme 7.5): `MonaryoException.failureReason` ve `MonaryoException.storeCode`. Her Play `BillingResponseCode`
  değeri ve Amazon durumu mağazadan bağımsız bir nedene (`PurchaseFailureReason` sabitleri) eşlenir; `storeCode` mağazanın ham
  kodudur (`SERVICE_UNAVAILABLE(2)`, `INVALID_SKU`). Var olan `code` değerleri değişmedi.
- Satın alma olayları (sözleşme 3.6.1): `purchase`, teklifli satın alma, `changeSubscription`, hazır paywall ve `restorePurchases`
  sonuçlarını SDK kendisi olay kuyruğuna yazar (`purchase_completed`, `purchase_cancelled`, `purchase_pending`, `purchase_failed`,
  `restore_completed`, `restore_failed`); `store` değeri `google`, `amazon` ya da Test Store'da `test` olur. Paket, paywall, deney
  ve yerleşim bilgisi varsa eklenir. Bekleyen ödeme sonradan tamamlanınca `purchase_completed` gönderilir. Gözlemci kipinde
  gönderilmez; olay gönderimi satın alma sonucunu etkilemez.
- Uygulama öne geldiğinde (en sık dakikada bir) Play satın almaları `queryPurchasesAsync` ile yeniden taranır.
- Bekleyen ödemeler ön ödemeli (prepaid) abonelik planlarında da etkin (`PendingPurchasesParams.enablePrepaidPlans()`).
- `Monaryo.showInAppMessages(activity)`: Play'in işlemle ilgili uygulama içi iletilerini gösterir; abonelik durumu değişirse
  satın almalar yeniden bildirilir.
- Monaryo'ya bildirilemeyen satın almalar cihazda saklanır (en çok 50 kayıt, 30 gün) ve sonraki açılışta ya da öne gelişte yeniden
  gönderilir; gözlemci kipinde uygulamanın onayladığı satın almalar da kapsanır.
- Günlük düzeyi: `Monaryo.logLevel` ve `LogLevel` (`NONE`, `ERROR`, `WARN`, `INFO`, `DEBUG`; varsayılan `WARN`).
- Amazon modülü sorgu hatalarında Amazon'un ham durumunu iletir (`storeCode`).
- Paywall bileşenleri: geri sayım, video, karusel ve plan sekmeleri (`PaywallComponent.Countdown`, `Video`, `Carousel`, `Tabs`) ile
  koşullu görünürlük (`PaywallComponent.visibleWhen`). Yeni bağımlılık ya da izin gelmez.
- Özel değişkenler: `Monaryo.setPaywallVariables(variables)` ve `PaywallDocument.variables`; metinlerde `{{custom.ad}}`.
- Çıkış teklifi: satın almadan kapatılan paywall yerinde ikinci ekranla değişir (`OfferingPaywall.exitOffer`); olayları
  `exitOffer: true` taşır. `OfferingPaywall.linkedOfferings`, geri sayım bitince geçilen teklifi verir.

### Changed

- `informational` doğrulama kipinde geçici hak varsayılan olarak açıktır: sunucuya ulaşılamadığı için `network_error` ya da `5xx` ile biten
  satın alma, koşullar sağlanınca artık başarılı döner. Eski davranış için `offlinePurchaseAccess` değerini `false` verin. `enforced` kipinde varsayılan kapalıdır.
- Günlük satırları artık `adb shell setprop log.tag.Monaryo` ayarına değil `Monaryo.logLevel` değerine bağlıdır.
- Bu oturumda Monaryo'nun kabul ettiği ya da kalıcı olarak reddettiği satın alma, Play yeniden bildirse de ikinci kez gönderilmez.

### Fixed

- Paywall: uzun başlık kapatma düğmesinin altına girmiyor; düğme görünürken içeriğin üstünde boşluk bırakılır.
- `onDismiss` içinde ekrandan kaldırılan paywall `paywall_close` olayını iki kez göndermez.
- Ağa uzun süre çıkmayan cihazda süresi dolmuş hak açık kalmaz: önbellek kaydı üç günden eskiyse `expiresAt` zamanı geçmiş
  haklar etkin sayılmaz (sözleşme bölüm 7). Daha yeni kayıtta sunucunun son hesabı geçerlidir.

## [1.3.0] - 2026-12-14

### Added

- Karşılama akışları (sözleşme 3.13 ve 7.4): `presentFlow(activity, flowId, options, listener)`, `getFlow(flowId)`, Compose `Flow(...)`,
  `FlowOptions`, `FlowResult` ve `FlowPresentationResult`. Bildirim iznini uygulama `FlowOptions.onRequestNotifications` ile ister;
  tanınmayan bileşen türleri atlanır. Yanıt öznitelikleri sunucuda yazılır.
- `MonaryoException.FLOW_NOT_FOUND` (`flow_not_found`).
- Rezerve abone özniteliği `$refundDataConsent` (Apple iade incelemesi için bilgi paylaşma izni): `SubscriberAttributeKeys.REFUND_DATA_CONSENT`.

## [1.2.0] - 2026-12-14

### Added

- Amazon Appstore (sözleşme 3.12): isteğe bağlı `com.monaryo:monaryo-android-amazon` artifact'i, `configure(store = Store.AMAZON)`,
  `Store.AMAZON`, `Package.amazonProduct`, `PurchaseResult.store` ve gözlemci kipi için `recordAmazonPurchase(...)`.
- Plan değişimi: `changeSubscription(activity, pkg, replacementMode, oldProductId)`.
  Google Play'de eski satın alma jetonu otomatik bulunur ve `SubscriptionReplacementMode` ile kip seçilir.
- Gözlemci kipi: `configure(observerMode = true)`, `recordPurchase(...)`, `syncPurchases()`. Uygulama kendi satın alma
  kodunu korur; SDK işlem bitirmez, onaylamaz ve tüketmez.
- Yerleşimler (placement): `getOfferings(placement)`, `PlacementPaywall`, `presentPaywallForPlacement` ve `PaywallInfo.placement`; önbellek
  yerleşim başınadır, paywall olayları yerleşimi bildirir.
- Hata kodları: `observer_mode_enabled`, `observer_mode_required`, `no_active_subscription`.
- `trackPaywallEvent(type, offering, packageId, locale)` ve `flushPaywallEvents()`: kendi paywall'unu çizen uygulamalar için.
- Maven yayını için belge paketi, geliştirici bilgisi ve isteğe bağlı imza.
- Web ödemeleri (sözleşme 3.11): `Store.PADDLE`, `Store.IYZICO`, `Store.isWeb` ve yalnız bilgi amaçlı `Package.webProduct`
  (`WebProduct`). SDK web ödemesi başlatmaz; satın alma Google Play ile yapılır.
- Customer Center: web aboneliğinde yönetim adresi yoksa aboneliğin nereden yönetileceğini anlatan metin
  (`manage.web_notice`, tr ve en).

### Changed

- `Store` yeni değerler aldı: `else` dalı olmayan `when` ifadelerinize bu değerleri ekleyin.

## [1.1.0] - 2026-12-12

### Added

- İmzalı yanıt doğrulaması (sözleşme 3.7): `configure(entitlementVerification = DISABLED | INFORMATIONAL | ENFORCED,
  signingPublicKeys = …)`, her `/sdk/v1` isteğinde `X-Monaryo-Nonce`, Ed25519 doğrulaması (Google Tink),
  `CustomerInfo.verification` (`VerificationResult`), `GET /sdk/v1/keys` anahtar önbelleği ve anahtar döndürme.
  `ENFORCED` kipinde güvenilmez yanıt `signature_verification_failed` hatası verir ve önbellek güncellenmez.
- Teklifler (sözleşme 3.8): `getOffers(productId)` → `List<StoreOffer>` (`OfferKind`), Google `developer_offer` için
  `purchase(activity, package, offer)`, teklif kodları için `redeemOfferCode(context, offer)`.
- Test Store (sözleşme 3.9): `configure(useTestStore = true)`; fiyatsız Test Store paketleri
  (`Package.isTestStoreProduct`), `POST /sdk/v1/test-store/purchases`, Test Store'da geri yükleme = sunucudan zorla
  yenileme. `Store.TEST`.
- Customer Center: Compose `CustomerCenter(...)` ve `CustomerCenterOptions` (destek e-postası/adresi, yerel ayar,
  metin geçersiz kılmaları; tr ve en metinler).
- Köprüler için modal sunum: `Monaryo.presentPaywall(activity, offering?, listener)` ve
  `Monaryo.presentCustomerCenter(activity, options, listener)`; sonuç `PresentationResult`
  (`Purchased`, `Restored`, `Cancelled`, `Error`).
- `Package.offerId`, `Package.introductoryPrice` (`IntroductoryPrice`), `Package.storeProductDetails`,
  `PurchaseResult.storePurchase`, `PurchaseResult.transactionId`, `PurchaseResult.isTestStore`.
- Yeni hata kodları: `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled`,
  `signature_verification_failed`, `offer_not_supported`.
- `maven-publish` yapılandırması: `./gradlew :monaryo:publishToMavenLocal` AAR, kaynak paketi ve POM üretir.
- Oyun cüzdanı (sözleşme 3.10): `getWallet()`, `getWalletTransactions(currency, limit, cursor)` ve
  `spendCurrency(currency, amount, reference, idempotencyKey)`; `Wallet`, `WalletBalance`, `WalletTransaction`,
  `WalletTransactionPage`, `WalletOperation`, `WalletTransactionReasons`. Harcama bütün otomatik denemelerde aynı
  `Idempotency-Key` ile gider; anahtar `MonaryoException.idempotencyKey` ile okunur.
- Hata kodu sabitleri: `INSUFFICIENT_BALANCE`, `IDEMPOTENCY_KEY_REUSED`, `CLIENT_SPEND_DISABLED`, `CURRENCY_NOT_FOUND`,
  `BALANCE_LIMIT_EXCEEDED`.
- `ENFORCED` kipte imzası doğrulanamayan `429`/`5xx` yanıtı, gövdesi okunmadan geçici sunucu hatası olur (sözleşme 3.7.3);
  diğer bütün durumlarda imza zorunludur.

### Changed

- Abonelik paketinin varsayılan teklifi artık Play'in aboneye sunduğu teklifler arasından seçilir: en uzun ücretsiz
  denemeli teklif, yoksa en düşük giriş fiyatlı teklif, o da yoksa temel plan. `monaryo-ignore-offer` etiketli
  teklifler varsayılan olarak seçilmez. Satın almada aynı teklif jetonu kullanılır.
- Paywall: `onDismiss` verildiyse sistem geri tuşu kapatma düğmesi gibi davranır (`paywall_close` + `onDismiss`);
  satın alma ya da geri yükleme sürerken geri tuşu yok sayılır.
- `X-Monaryo-SDK` başlığı `kotlin/1.1.0`.
- Yeni bağımlılıklar: `com.google.crypto.tink:tink-android:1.24.0`; `androidx.activity:activity-compose:1.8.2`
  (önceden material3 üzerinden geçişli olarak geliyordu, artık doğrudan bildirilir).

### Fixed

- Paywall'daki `{{trialDays}}` ve deneme CTA'sı, ücretsiz denemenin Play Console'da teklif olarak tanımlandığı
  (temel planda değil) aboneliklerde de dolar.
- Paywall metinlerinde değeri boş olan yer tutucu (ör. Test Store'da fiyatsız üründe `{{price}}`) artık bitişiğindeki
  ayraçla birlikte kaldırılıyor; düğmede "/ yıl ile devam et" gibi yarım metin kalmıyor. Kural JS SDK'sıyla aynı.

## [1.0.0] - 2026-12-01

### Added

- Sözleşme v1 istemcisi: `Monaryo.configure(context, apiKey, appUserId?, baseUrl?, consumableProductIds)`;
  gizli anahtar (`msk_`) reddi, kalıcı anonim kimlik (`$anon:<uuid>`).
- `getCustomerInfo(forceRefresh)` (5 dakikalık önbellek, çevrimdışında son değer) ve `customerInfoFlow` (`StateFlow`).
- `getOfferings()`: `/offerings` yanıtının Play `ProductDetails` ile eşleştirilmesi (`productId:basePlanId`), yerel
  fiyatlar, deney bilgisi, çevrimdışı önbellek.
- `purchase(activity, package)`: Play Billing 8.3.0 satın alma akışı, `POST /sdk/v1/purchases` doğrulaması, sunucuda
  onaylama, tüketilebilir ürünlerin doğrulamadan sonra tüketilmesi, bekleyen ve akış dışı işlemlerin otomatik
  bildirimi.
- `restorePurchases()`, `logIn(appUserId)` / `logOut()`.
- Öznitelikler: `setAttributes` ve `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`,
  `setAdvertisingId` kısayolları; istemci tarafı doğrulama.
- Yerel Compose paywall (`Paywall(offering = …)`, paywall-v1 şeması): yer tutucular, yerel ayar ve RTL, açık/koyu
  palet, erişilebilirlik; `paywall_impression`, `paywall_close`, `purchase_started` olayları ve kalıcı olay kuyruğu.
- Tip güvenli `MonaryoException` (sözleşme hata kodları, `traceId`, `fields`), `429/502/503/504` için üstel geri
  çekilmeli yeniden deneme.
