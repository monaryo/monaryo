# Changelog

`@monaryo/sdk` paketindeki önemli değişiklikler bu dosyada tutulur.
Biçim [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) kurallarına, sürümleme
[Semantic Versioning](https://semver.org/spec/v2.0.0.html) kurallarına uyar.

## [1.5.0] - 2026-12-23

### Added

- Çıkış anketi (sözleşme 7.1, 1.5.0): paywall belgesinde `exitSurvey` varsa kullanıcı satın almadan kapatınca (kapatma düğmesi ya da Escape)
  "neden?" sorusu sayfanın üstünde `role="dialog"` iletişim kutusu olarak açılır. Çıkış teklifi varsa ve sırası geldiyse önce o gösterilir;
  anket o da satın alınmadan kapanınca sorulur. Sıklık `session` (sayfa oturumunda bir kez) ya da `days` (bu tarayıcıda o kadar günde bir kez,
  `localStorage`'da paywall kimliğiyle) ve `sampleRate` (yüzde, verilmezse 100) cihazda uygulanır. Seçenek `paywall_survey_response` olayını ana
  paywall'un alanlarıyla gönderir; "Geç" ve Escape olay göndermez; `onClose` anket kapanınca bir kez çağrılır. Odak soruya gelir, Tab iletişim
  kutusunun içinde döner, sağdan sola dillerde aynalanır. "Geç" metni SDK içinde 30 dildedir.
- Olaylar: `paywall_survey_response` türü ve `surveyOption` alanı (`PaywallEventInput`, `PaywallEvent`); `surveyOption` yalnız bu türde gönderilir.
- `PaywallDocument.exitSurvey` ve `PaywallExitSurvey`, `PaywallExitSurveyOption` tipleri.
- Web ödemesinde kupon: `purchase(package, { couponCode })` kodu `POST /sdk/v1/checkouts` gövdesinde gönderir (kırpılır, boşsa gönderilmez).
  Uygulanamayan kupon oturum açmaz ve `coupon_…` kodlu `MonaryoError` fırlatır (`coupon_invalid`, `coupon_expired`, `coupon_not_applicable` …).

### Changed

- `exitSurvey` taşıyan belgede `closeButton: false` geçersizdir (`invalid_paywall_document`).

## [1.4.2] - 2026-12-19

### Changed

- Sürüm diğer SDK'larla 1.4.2'ye eşitlendi; API değişmedi.

## [1.4.1] - 2026-12-19

### Added

- Customer Center metinleri 30 dilde: tr, en, de, fr, es, pt, it, ar, ru, ja, he, nl, pl, uk, ro, cs, hu, el, bg, sv, da, nb, fi, zh, ko, hi, id, vi, th, az. Daha önce yalnız Türkçe ve İngilizceydi.
  Bölge eki atılır, SDK'da olmayan dil İngilizceye düşer; metin geçersiz kılmaları aynen çalışır.
- `CustomerCenterLocale` türü 30 dile genişledi; `CustomerCenterModel.dir` Arapça ve İbranicede `rtl` olur.

## [1.4.0] - 2026-12-17

### Added

- Web satın alma bağlantısı (sözleşme 3.16): `redeemWebPurchase(…)`, kimliksiz ödeyen alıcının kodunu ya da uygulamayı açan adresi alıp satın almayı
  o anki kullanıcıya bağlar. Yeni hata kodları: `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`.
- `@monaryo/sdk/server`: `createWebLinkUrl` kimlikli satın alma bağlantısının kullanıcıya özel adresini üretir (sözleşme 4.7); `redeemWebPurchase`
  anonim web satın almasını kod ya da ödeme oturumu kimliğiyle kullanıcıya bağlar.
- Webhook (`@monaryo/sdk/server`): `subscriber.cancellation_scheduled` ve `subscriber.consent_rescinded` türleri; `data.transaction` içinde iade nedeni
  ve kısmi iade tutarı (`refundReason`, `refundSource`, `refundedMicros`, `refundPercentage`), taahhüt (`commitment`, `cancellationScheduled`),
  `offerPeriod`, `purchaseType` ve `addOnProductIds`.
- `insufficient_funds` hata nedeni sabiti (sözleşme 7.5): Android SDK'nın yetersiz bakiyede bildirdiği nedendir.
- Customer Center iptal ve iade akışı (sözleşme 3.14): konsolda açıldığında "Aboneliği iptal et" ve "İade iste" eylemleri isteğe
  bağlı neden anketi, nedene uygun bir teklif ve ardından mağazanın ekranını gösterir. Her adımda doğrudan mağazaya geçilebilir;
  ayar 3 saniyede okunamazsa mağaza beklemeden açılır. Akış kapalıysa ekran değişmez.
  Web'de yalnız satın alma gerektirmeyen teklifler (duraklatma, destek, ileti, süreli erişim) gösterilir.
- Kendi ekranını kuran uygulamalar için `getCustomerCenterConfig`, `trackCustomerCenterEvent`, `claimCustomerCenterAccess` ve
  `CustomerCenterFlowSession`.
- `CustomerCenterWebhookEventType` ve `CustomerCenterEventData` tipleri. `verifyWebhook`, `customer_center.*` olaylarını `unknown` türüyle ve
  ham veriyle döndürür.
- Satın alma denemesi olayları (sözleşme 3.6.1): web ödemesinin (`stripe`, `paddle`, `iyzico`) ve Test Store satın almasının sonucu
  `purchase_completed`, `purchase_cancelled`, `purchase_pending` ya da `purchase_failed` olarak olay kuyruğuna kendiliğinden yazılır;
  `redirect` kipinde sonucu dönüşte `resumeCheckout()` bir kez bildirir. Test Store'da `restorePurchases` `restore_completed` /
  `restore_failed` gönderir. Olay gönderimi satın almanın sonucunu değiştirmez ve geciktirmez.
- `trackPaywallEvent` satın alma denemesi olaylarını da kabul eder (kendi satın alma akışını yürüten uygulamalar için); `store`,
  `productId`, `errorCode` ve `storeCode` sözleşmedeki kurallarla doğrulanır. Yeni tipler: `PurchaseEventInput`, `PurchaseEvent`,
  `PurchaseEventType`, `PurchaseEventStore`.
- Satın alma hata nedenleri (sözleşme 7.5): `MonaryoError.failureReason` ve `MonaryoError.storeCode` (ikisi de isteğe bağlı; verilmezse
  `null`), `PurchaseFailureReason` tipi. Web ödemesinde `cancelled`, `pending` ve `store_problem`; Test Store'da ürünü olmayan pakette
  `product_not_available` üretilir. Var olan `code` değerleri değişmedi.
- Günlük düzeyi: `MonaryoConfig.logLevel` ve `Monaryo.logLevel` (`none`, `error`, `warn`, `info`, `debug`; varsayılan `warn`), `LogLevel`
  tipi. SDK'nın bütün konsol satırları (hazır çiziciler dahil) bu ayara bağlıdır.
- Webhook (`@monaryo/sdk/server`): `subscriber.paused`, `subscriber.price_change`, `subscriber.product_change_scheduled` türleri; `paused`,
  `price_change`, `product_change_scheduled` nedenleri; `data.transaction` özeti (`WebhookTransaction`, `WebhookPriceChange`; bütün
  alanlar isteğe bağlı). Tanınmayan alan, değer ve tür olayı reddettirmez.
- Paywall bileşenleri: geri sayım, video, karusel, plan sekmeleri ve koşullu görünürlük (`PaywallCountdownComponent`,
  `PaywallVideoComponent`, `PaywallCarouselComponent`, `PaywallTabsComponent`, `visibleWhen`). Yeni bağımlılık gelmez.
- Özel değişkenler: `monaryo.setPaywallVariables(variables)` ve `renderPaywall` `variables` seçeneği; metinlerde `{{custom.ad}}`.
- Çıkış teklifi: satın almadan kapatılan paywall yerinde ikinci ekranla değişir (`OfferingPaywall.exitOffer`); olayları
  `exitOffer: true` taşır ve `onClose` ikinci ekran kapanınca çağrılır. `renderPaywall` `offeringPrices` seçeneği, geri sayım ya da
  çıkış teklifiyle geçilen tekliflerin fiyat metinlerini verir.

### Fixed

- Paywall: uzun başlık kapatma düğmesinin altına girmiyor; düğme görünürken içeriğin üstünde boşluk bırakılır.
- Ağa uzun süre çıkmayan cihazda süresi dolmuş hak açık kalmaz: önbellek kaydı üç günden eskiyse `expiresAt` zamanı geçmiş
  haklar etkin sayılmaz (sözleşme bölüm 7). Daha yeni kayıtta sunucunun son hesabı geçerlidir.

## [1.3.0] - 2026-12-14

### Added

- Karşılama akışları (sözleşme 3.13 ve 7.4): `presentFlow(flowId, options)`, `renderFlow(container, flow, options)`, `getFlow(flowId)`,
  `trackFlowEvent(...)`, `FlowSession`, `parseFlowDocument` ve `FlowResult`. Bildirim iznini uygulama `onRequestNotifications` ile ister;
  tanınmayan bileşen türleri atlanır. Yanıt öznitelikleri sunucuda yazılır.
- `flow_not_found` hata kodu.
- Rezerve abone özniteliği `$refundDataConsent` (Apple iade incelemesi için bilgi paylaşma izni).

## [1.2.0] - 2026-12-14

### Added

- `'amazon'` mağaza değeri ve Customer Center `storeAmazon` metni: Android'de Amazon Appstore'dan alınan abonelik doğru adla görünür. Web'de
  Amazon'dan satın alınamaz.
- Yerleşimler (placement): `getOfferings({ placement })`, `renderPlacementPaywall(container, placement, options)` ve
  `OfferingPaywall.placement`; önbellek yerleşim başınadır, paywall olayları yerleşimi bildirir.
- `getCachedCustomerInfo()`: cihazdaki son bilgi, ağa çıkmadan.
- Web ödemesi (sözleşme 3.11): `purchase(package, options?)` Stripe, Paddle ya da iyzico ödeme sayfasını açar (`redirect`,
  `popup` ya da `openCheckoutUrl`); `resumeCheckout()` dönüşte sonucu sunucudan okur ve `configure` sırasında kendiliğinden
  başlar. `Idempotency-Key` istekten önce saklanır; ağ hatası ya da sekme kapanması ikinci ödeme oturumu açmaz.
- Yapılandırma: `checkout`, `successUrl`, `cancelUrl`, `openCheckoutUrl`, `checkoutPollIntervalMs`, `checkoutPollTimeoutMs`.
- `Package.webProduct` (`products.web`) ve web fiyatıyla dolan `Package.product`; `Store` değerleri `paddle`, `iyzico`.
- `renderPaywall`: web fiyatı, aylık karşılık ve deneme günü kendiliğinden gösterilir, CTA ödemeyi başlatır
  (`purchaseOptions`).
- Customer Center: web aboneliği metinleri, `getWebManagementUrl` ve "Web aboneliğini yönet" eylemi (tr, en).
- `@monaryo/sdk/server`: `createManagementSession(appUserId, { returnUrl })`.
- Hata kodları: `purchase_cancelled`, `purchase_in_progress`, `payment_pending`, `store_error` ve sunucu kodları
  `return_url_not_allowed`, `buyer_required`,
  `already_subscribed`, `web_payments_not_configured`, `checkout_not_found`,
  `checkout_in_progress`, `checkout_rejected`, `secret_key_only`, `no_web_subscription`.

### Changed

- Önceden yola çıkmış eski bir abone yanıtı, daha yeni `requestedAt` taşıyan önbelleği artık ezmez.

## [1.1.0] - 2026-12-12

### Added

- İmzalı yanıt doğrulama (trusted entitlements, sözleşme 3.7): `configure({ entitlementVerification, signingPublicKeys })`.
  Varsayılan `informational`; her `/sdk/v1` isteğinde (`/sdk/v1/keys` hariç) 18 baytlık rastgele `X-Monaryo-Nonce`
  gönderilir, Ed25519 imzası Web Crypto ile doğrulanır. `CustomerInfo.verification`
  (`notRequested | verified | failed`) eklendi; önbellekteki değer kaydedildiği andaki sonucu taşır.
- `enforced` kipte güvenilmez yanıt `signature_verification_failed` (status 0, `detail` = neden) fırlatır ve önbellek
  güncellenmez; müşteri bilgisi, teklifler (offerings), teklif uygunluğu ve Test Store yanıtları dahil.
- İmza anahtarları: gömülü anahtar (`signingPublicKeys`) ya da ilk kullanımda `GET /sdk/v1/keys` ile alınıp depolamada
  saklanan anahtar (TOFU); bilinmeyen anahtar kimliğinde uç yeniden okunur (aynı kimlik için en çok dakikada bir).
- Düşük seviyeli yardımcılar: `verifyResponseSignature`, `buildSignatureMessage`, `computeSigningKeyId`,
  `isEd25519Supported`, `SIGNATURE_VERSION`, `SIGNATURE_MAX_CLOCK_SKEW_MS`.
- Teklifler (sözleşme 3.8): `getOffers(productId?)` → `StoreOffer[]`, teklif kodları için
  `openOfferCodeRedemption(offer)` ve `offerRedemptionUrl(offer)`.
- Test Store (sözleşme 3.9): `configure({ useTestStore: true })` iken paketler fiyatsız Test Store ürünüyle
  (`Package.product`, `StoreProduct.isTestStoreProduct`) döner; `purchase(package)` →
  `POST /sdk/v1/test-store/purchases` (paket kimliğinden dönem eşlemesi), `PurchaseResult` ve `StoreTransaction`.
- `restorePurchases()`: `CustomerInfo` değerini sunucudan zorla yeniler.
- `renderPaywall` için `purchaseWithTestStore`, `onPurchaseCompleted`, `onRestoreCompleted`, `onError` seçenekleri.
- Customer Center: çerçeveden bağımsız `renderCustomerCenter(container, options)` DOM çizicisi ve saf görüntü modeli
  `buildCustomerCenterModel` (tr/en metinler, açık/koyu tema, erişilebilirlik).
- Bilinen hata kodları: `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled`,
  `transaction_not_found`, `entitlement_not_found`, `signature_verification_failed`,
  `signature_verification_unavailable`, `store_not_available`, `product_not_available`.
- `CHANGELOG.md`.
- Oyun cüzdanı (sözleşme 3.10): `getWallet()`, `getWalletTransactions({ currency?, limit?, cursor? })` ve
  `spendCurrency({ currency, amount, reference?, idempotencyKey? })`. Harcama bütün otomatik denemelerde (ağ hatası
  dahil) aynı `Idempotency-Key` ile gider; anahtar `MonaryoError.idempotencyKey` alanındadır.
- Sunucu (`@monaryo/sdk/server`, sözleşme 4.5): `getWallet`, `getWalletTransactions`, `spendCurrency`, `grantCurrency`,
  `revokeCurrency`.
- Webhook türleri: `wallet.credited`, `wallet.debited`, `wallet.refunded` (`WalletWebhookEvent`).
- Bilinen hata kodları: `insufficient_balance`, `idempotency_key_reused`, `client_spend_disabled`, `currency_not_found`,
  `balance_limit_exceeded`.
- `enforced` kipte imzası doğrulanamayan `429`/`5xx` yanıtı, gövdesi okunmadan geçici sunucu hatası olur (sözleşme 3.7.3);
  diğer bütün durumlarda imza zorunludur.

### Changed

- `X-Monaryo-SDK` başlığı `js/1.1.0`.
- `Store` tipine Test Store işlemleri için `test` eklendi.
- Sunucu SDK'sının döndürdüğü `CustomerInfo` değerinde `verification` her zaman `notRequested` olur (`msk_` yanıtları
  imzalanmaz; sunucu istemcisi doğrulama yapmaz).
- `verifyWebhook` tanımadığı olay türlerini artık `invalid_payload` ile reddetmez; `type: 'unknown'`, `rawType` ve ham
  `data` ile döndürür (`UnknownWebhookEvent`). `WebhookEvent` birliği genişledi: abone alanlarını okuyan TypeScript kodu
  `event.type` değerini `subscriber.*` türüne göre daraltmalıdır.

## [1.0.0] - 2026-12-01

### Added

- Sözleşme v1 tarayıcı istemcisi: `Monaryo.configure` (`msk_` reddedilir), `getCustomerInfo`, `getOfferings`
  (deney hedef kitlesi için `country`/`appVersion`), `logIn` / `logOut`, anonim kimlik, `subscribe` dinleyicisi.
- 5 dakikalık önbellek, çevrimdışı önbelleğe dönüş, `429/502/503/504` için üstel geri çekilmeli yeniden deneme.
- Öznitelikler: `setAttributes`, `setEmail`, `setDisplayName`, `setPhoneNumber` ve istemci doğrulaması.
- Paywall: `parsePaywallDocument`, `buildPaywallModel`, `renderPaywall` (web önizleme, RTL, tema, erişilebilirlik)
  ve paywall olayları (`trackPaywallEvent`, çevrimdışı kuyruk, `flushPaywallEvents`).
- Özel depolama soyutlaması (`MemoryStorage`, `LocalStorageAdapter`).
- Node sunucu SDK'sı (`@monaryo/sdk/server`): `MonaryoServer.getSubscriber`, `setAttributes` ve `verifyWebhook`.
- ESM ve CommonJS çıktıları, TypeScript tipleri.

