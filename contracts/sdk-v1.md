# Monaryo SDK Sözleşmesi v1

Bu belge Monaryo API'sinin istemci SDK'larına (Swift, Kotlin, Flutter, TypeScript; Swift/Kotlin'i saran React Native,
Capacitor, Unity ve Kotlin Multiplatform) açtığı yüzeyi tanımlar.
Backend (`services/api`, alan `purchases`) ve tüm SDK'lar bu belgeye birebir uyar. Alan adları camelCase'tir.

## 1. Kimlik doğrulama ve ortak kurallar

- Temel adres: SDK yapılandırmasıyla verilir. Varsayılan `https://api.monaryo.com`; yerel geliştirme `http://localhost:8080`.
- Her istekte `Authorization: Bearer <anahtar>` başlığı bulunur.
  - **Herkese açık anahtar** `mpk_` ile başlar. Uygulamaya gömülür; yalnız `/sdk/v1/*` uçlarını kullanabilir.
  - **Gizli anahtar** `msk_` ile başlar. Yalnız sunucuda kullanılır; mobil/web SDK'ları `msk_` ile başlatılmayı reddeder.
  - Anahtar uygulamayı (application) ve ortamı (`sandbox` / `production`) belirler; istemci ayrıca ortam göndermez.
- SDK'lar her istekte şu başlıkları gönderir:
  - `X-Monaryo-SDK: <dil>/<sürüm>`. Örnek: `swift/1.5.0`, `kotlin/1.5.0`, `flutter/1.5.0`, `js/1.5.0`, `unity/1.5.0`.
    React Native, Capacitor ve Kotlin Multiplatform yerel katmanda Swift/Kotlin SDK'sının başlığını gönderir.
  - `X-Monaryo-Platform: ios | android | web | macos | windows | linux | server`. Masaüstü istemci kendi işletim sistemini
    bildirir. Sunucu bilinmeyen değeri hata vermeden boş sayar.
- `POST` isteklerinde `Idempotency-Key` başlığı isteğe bağlıdır. Aynı anahtarla gelen ikinci istek aynı sonucu döndürür.
  Bakiyeyi değiştiren cüzdan uçlarında (3.10, 4.5) ve ödeme oturumu açarken (3.11.2) başlık **zorunludur**.
- Zamanlar ISO 8601 UTC biçimindedir (`2026-12-12T09:30:00Z`). Para birimleri ISO 4217, tutarlar `priceMicros` (tamsayı, birim × 1.000.000) olarak gelir.
- Zaman aşımı önerisi 15 sn. `429`, `502`, `503` ve `504` yanıtlarında üstel geri çekilmeyle en çok 3 deneme yapılır. Diğer `4xx` yanıtları yeniden denenmez.
- Tarayıcıdan erişim (CORS): `/sdk/v1/*` uçları her kökene açıktır (`Access-Control-Allow-Origin: *`, çerez kullanılmaz). Web
  sitenizin alan adını Monaryo'da tanımlamanız gerekmez. `/server/v1/*` ve konsol uçları müşteri sitelerine açık değildir;
  gizli anahtar (`msk_`) hiçbir zaman tarayıcıda kullanılmaz.

### Hata gövdesi

```json
{ "status": 422, "code": "validation_failed", "title": "Unprocessable Entity", "detail": "", "fields": { "appUserId": "required" }, "trace_id": "6a94…" }
```

SDK'lar `code`, `status` ve `trace_id` alanlarını taşıyan tip güvenli bir hata nesnesi üretir. Bilinen `code` değerleri:

| code | status | anlamı |
|---|---|---|
| `invalid_json` | 400 | Gövde okunamadı, geçerli JSON değil ya da bilinmeyen alan içeriyor |
| `body_required` | 400 | JSON gövdesi bekleyen uca boş gövde gönderildi |
| `body_too_large` | 413 | İstek gövdesi sunucunun genel üst sınırını aşıyor |
| `invalid_api_key` | 401 | Anahtar yok, geçersiz ya da iptal edilmiş |
| `public_key_not_allowed` | 403 | Gizli anahtar gereken `/server/v1` ucuna açık anahtarla gelindi (`/sdk/v1/metrics*` bu durumda `invalid_api_key` döndürür) |
| `validation_failed` | 422 | Alan doğrulaması; `fields` dolu |
| `subscriber_not_found` | 404 | Abone yok (yalnız gizli anahtar uçlarında) |
| `store_verification_failed` | 422 | Mağaza imzası/kaydı doğrulanamadı |
| `store_not_configured` | 409 | Bu uygulama için ilgili mağaza kimliği tanımlı değil |
| `store_unavailable` | 503 | Mağaza API'si geçici olarak yanıt vermiyor; yeniden denenebilir |
| `product_not_configured` | 422 | Ürün Monaryo'da tanımlı değil |
| `environment_mismatch` | 422 | Sandbox uygulamasının anahtarıyla üretim işlemi gönderildi. Üretim uygulaması sandbox işlemlerini kabul eder (App Store incelemesi sandbox ile satın alır) ve bunları `isSandbox: true` olarak işaretler |
| `rate_limited` | 429 | Hız sınırı |
| `usage_quota_exceeded` | 429 | Çalışma alanı plan kotasını ya da ani artış kuralını aştı ve sahibi sınırlama/engelleme seçti; `Retry-After` kadar beklenir. Yalnız ertelenebilir istekler (olaylar, özellikler, cüzdan hareketleri, sunucu teklif listesi) bu yanıtı alır; hak kontrolü ve satın alma doğrulaması asla |
| `transaction_not_found` | 404 | İşlem yok ya da bu aboneye ait değil (yalnız gizli anahtar uçları) |
| `entitlement_not_found` | 404 | Hak uygulamada tanımlı değil |
| `store_action_unsupported` | 409 | Mağaza bu işlemi geliştiriciye açmıyor (ör. Apple iadesi); `detail` yönlendirmeyi içerir |
| `store_action_failed` | 422 | Mağaza iade, iptal ya da uzatma isteğini reddetti; `detail` mağazanın açıklamasını içerir (yalnız gizli anahtar uçları) |
| `subscription_not_active` | 409 | İşlem etkin bir abonelik değil (iptal / uzatma için) |
| `web_payments_not_configured` | 409 | Web ödeme sağlayıcısı bağlı değil ya da anahtarı artık geçersiz (bkz. 3.11) |
| `return_url_not_allowed` | 422 | Dönüş adresinin kökeni konsoldaki izinli listede değil; `fields` hangi adres olduğunu söyler |
| `buyer_required` | 422 | iyzico alıcı bilgisi istiyor; `fields` eksik alanları sayar |
| `already_subscribed` | 409 | Kullanıcının bu üründe etkin web aboneliği var |
| `checkout_in_progress` | 409 | Aynı `Idempotency-Key` ile gelen önceki istek sürüyor; birkaç saniye sonra **aynı anahtarla** yeniden denenir |
| `checkout_rejected` | 422 | Sağlayıcı ödeme oturumunu reddetti; `detail` sağlayıcının hata kodunu içerir, yeniden denemek sonucu değiştirmez |
| `checkout_not_found` | 404 | Ödeme oturumu yok ya da başka bir aboneye ait |
| `no_web_subscription` | 404 | Yönetilecek web aboneliği yok (yalnız gizli anahtar) |
| `checkout_not_completed` | 409 | Ödeme henüz tamamlanmadı; satın alma kullanıcıya bağlanamaz (yalnız gizli anahtar, 4.7) |
| `redemption_code_invalid` | 404 | Kullanma kodu yanlış ya da bilinmiyor (bkz. 3.16) |
| `redemption_code_expired` | 409 | Kullanma kodunun süresi doldu; ödeme sonuç sayfası yenilenince yeni kod verilir |
| `redemption_code_used` | 409 | Web satın alması başka bir kullanıcıya bağlanmış |
| `web_link_not_found`, `web_link_anonymous` | 404, 409 | Satın alma bağlantısı yok; bağlantı kimlikli kipte değil (yalnız gizli anahtar, 4.7) |
| `coupon_invalid`, `coupon_expired`, `coupon_limit_reached`, `coupon_customer_limit` | 422 | Kupon yok ya da kapalı; geçerlilik aralığı dışında; toplam ya da kişi başı sınır doldu (bkz. 3.11.2) |
| `coupon_not_applicable`, `coupon_currency_mismatch`, `coupon_amount_too_high`, `coupon_provider_unsupported`, `coupon_duration_unsupported`, `coupon_trial_unsupported` | 422 | Kupon bu ürüne, para birimine ya da sağlayıcıya uygulanamaz (bkz. 3.11.2) |
| `coupon_provider_permission` | 409 | Stripe anahtarının kupon yazma izni yok |
| `secret_key_only` | 403 | Uç yalnız gizli anahtarla çağrılır (3.11.4) |
| `invalid_nonce` | 400 | `X-Monaryo-Nonce` biçimi geçersiz (bkz. 3.7) |
| `offer_not_found` | 404 | Teklif uygulamada kayıtlı değil (bkz. 3.8) |
| `offer_not_eligible` | 403 | Abone teklif için uygun değil ya da teklif pasif/süresi dışında |
| `test_store_disabled` | 409 | Uygulamada Test Store kapalı (bkz. 3.9) |
| `currency_not_found` | 404 | Sanal para birimi oyunda tanımlı değil ya da arşivde (bkz. 3.10) |
| `insufficient_balance` | 409 | Cüzdan bakiyesi yetmiyor; bakiye değişmedi |
| `client_spend_disabled` | 403 | Para birimi uygulamadan harcanamaz; harcamayı sunucu gizli anahtarla yapar |
| `idempotency_key_reused` | 409 | Aynı `Idempotency-Key` farklı bir istekle kullanıldı |
| `balance_limit_exceeded` | 409 | İşlem cüzdanın üst sınırını aşıyor |
| `metric_not_found` | 404 | Gösterge tanımlı değil (bkz. 4.6) |
| `use_cohorts_endpoint` | 422 | Kohort göstergesi seri ya da kanıt ucuyla istendi; `GET /sdk/v1/metrics/cohorts` kullanılır (bkz. 4.6) |
| `secrets_not_configured` | 409 | Sunucuda şifreleme anahtarı tanımlı değil; kişisel öznitelik saklanamadı (bkz. 3.5) |
| `internal_error` | 500 | Beklenmeyen sunucu hatası; destek için `trace_id` değerini iletin |
| `approval_required` | 202 | Gövde değil durum: işlem dört göz onayına gönderildi; yanıt `{ "status": "pending_approval", "approvalRef": "apr_…" }` |

SDK'ların sunucuya gitmeden ürettiği **istemci** kodları (status `0` ya da boş):

| code | anlamı |
|---|---|
| `signature_verification_failed` | `enforced` kipte yanıt imzası doğrulanamadı (bkz. 3.7.3) |
| `offer_not_supported` | Teklif bu platformda / işletim sistemi sürümünde / Test Store'da kullanılamaz (ör. Apple teklifi Android'de, iOS 18 öncesi win-back) |
| `offer_not_eligible` | Sunucu kodu ayrıca istemcide de üretilir: StoreKit/Play teklifi bu kullanıcı için sunmuyor |
| `presentation_unavailable` | Hazır ekran (paywall, Customer Center, teklif kodu ekranı) bu ortamda gösterilemiyor ya da başka bir ekran açık |
| `store_not_available` | Ortamda uygulama mağazası yok, paketin web ürünü yok (3.11) ve Test Store kapalı (web, masaüstü, Unity Editor) |
| `purchase_cancelled` | Kullanıcı satın almadan ya da web ödemesinden vazgeçti |
| `payment_pending` | Web ödemesi henüz sonuçlanmadı (3.11.3); hak, ödeme kesinleşince açılır |

Paywall'un çizilemediği durumun kodu 1.x'te platforma göre farklıdır (Swift `paywall_unavailable`, Kotlin
`paywall_not_available`); sarmalayıcılar (React Native, Capacitor, Unity, Kotlin Multiplatform) ikisini aynı değerde birleştirir. Yeni
sürümlerde bu adlar korunur (geriye uyum).

## 2. Kullanıcı kimliği

- `appUserId`: geliştiricinin kendi kullanıcı kimliği. 1–128 karakter; `[A-Za-z0-9._:@-]`.
- Anonim kullanıcı: SDK ilk açılışta `$anon:<uuid-v4>` üretir ve cihazda kalıcı saklar.
- `logIn(appUserId)`, anonim kimliği gerçek kimliğe bağlar (`/identify`). `logOut()` yeni bir anonim kimlik üretir.

## 3. Uçlar (herkese açık anahtar)

### 3.1 `GET /sdk/v1/subscribers/{appUserId}`

Abonenin haklarını döndürür. Abone yoksa oluşturulur ve boş haklarla `200` döner; ilk görülme zamanı kaydedilir.
`appUserId` URL içinde yüzde-kodlanır.

Yanıt `200`:

```json
{
  "subscriber": {
    "appUserId": "user_42",
    "originalAppUserId": "$anon:3f1c…",
    "firstSeenAt": "2026-12-01T10:00:00Z",
    "requestedAt": "2026-12-12T09:30:00Z",
    "managementUrl": "https://apps.apple.com/account/subscriptions",
    "entitlements": {
      "premium": {
        "identifier": "premium",
        "isActive": true,
        "productId": "com.acme.premium.annual",
        "store": "apple",
        "periodType": "normal",
        "purchasedAt": "2026-12-01T10:05:00Z",
        "expiresAt": "2027-12-01T10:05:00Z",
        "willRenew": true,
        "isSandbox": false,
        "billingIssueDetectedAt": null,
        "unsubscribeDetectedAt": null
      }
    },
    "subscriptions": [
      {
        "productId": "com.acme.premium.annual",
        "store": "apple",
        "status": "active",
        "periodType": "normal",
        "purchasedAt": "2026-12-01T10:05:00Z",
        "originalPurchasedAt": "2026-12-01T10:05:00Z",
        "expiresAt": "2027-12-01T10:05:00Z",
        "willRenew": true,
        "isSandbox": false,
        "priceMicros": 59990000,
        "currency": "USD"
      }
    ],
    "nonSubscriptions": [
      { "productId": "com.acme.coins.100", "store": "google", "purchasedAt": "2026-12-03T08:00:00Z", "transactionId": "GPA.1234-5678", "isSandbox": false }
    ]
  }
}
```

- `entitlements` haritası, uygulamada tanımlı **her** hakkı içerir. Etkin olmayan hakların `isActive` alanı `false` olur, ama o hakkı açan son satın alma bilgisi korunur. Hiç satın alma yoksa o hak haritada yer almaz.
- Alan değerleri:
  - `periodType`: `normal`, `trial` ya da `intro`.
  - `store`: `apple`, `google`, `amazon` (bkz. 3.12; `managementUrl: null`), `stripe`, `paddle`, `iyzico` (web ödemesi, bkz. 3.11; `managementUrl: null`), `test` (Test Store, bkz. 3.9; her zaman `isSandbox: true`, `managementUrl: null`)
    ya da `promotional` (yalnız hak kayıtlarında, bkz. 4.2). SDK'lar bilinmeyen değeri `unknown` olarak çözer.
  - `status`: `active`, `in_grace_period`, `in_billing_retry`, `paused`, `expired` ya da `revoked`.
- Bir hak şu durumlarda etkindir: hakkı açan bir ürünün geçerli işlemi var, işlem iptal/iade edilmemiş ve şu koşullardan biri sağlanıyor:
  - süresi dolmamış,
  - `in_grace_period` durumunda,
  - tek seferlik ürün (`accessPeriod` tanımlıysa süresi dolana kadar).

### 3.2 `POST /sdk/v1/purchases`

Cihazdaki satın almayı Monaryo'ya bildirir. Monaryo işlemi mağazayla doğrular, kaydeder ve güncel aboneyi döndürür.
Bu çağrı satın alma sonrasında ve "Satın alımları geri yükle" işleminde her işlem için yapılır.

Apple (StoreKit 2) gövdesi:

```json
{ "appUserId": "user_42", "store": "apple", "signedTransaction": "<JWS: Transaction.jwsRepresentation>" }
```

Google (Play Billing) gövdesi:

```json
{ "appUserId": "user_42", "store": "google", "productId": "premium_annual", "purchaseToken": "<Purchase.purchaseToken>", "isSubscription": true }
```

Amazon Appstore gövdesi (`receiptId`, `amazonUserId`) bölüm 3.12'dedir.

İsteğe bağlı alanlar: `presentedOfferingId` ve `priceMicros` + `currency` (StoreKit/Billing'in yerel fiyat bilgisi; gelir raporu için).

- Yanıt `200`: 3.1 ile aynı `{ "subscriber": … }`.
- Apple tarafında Monaryo JWS imzasını Apple kök sertifika zincirine göre doğrular. Uygulamanın bundle kimliği eşleşmezse `store_verification_failed` döner.
- Google tarafında Monaryo, Play Developer API ile jetonu sorgular ve onaylanmamış (unacknowledged) satın almaları onaylar. SDK ayrıca istemci tarafında onaylamaz; tüketilebilir ürünleri tüketme (`consume`) SDK'nın işidir.
- Gözlemci kipinde (`observerMode: true`, yalnız `store: google`) Monaryo Play satın almasını **onaylamaz**; onaylama, tüketme ve
  App Store işlemini bitirme uygulamanındır. Play, üç gün içinde onaylanmayan satın almayı iade eder. Alan yalnız bu kipte gönderilir.
- Play'de plan değişimi: yeni satın almanın `linkedPurchaseToken` değeri eski aboneliği gösterir. Yeni plan etkinleşince Monaryo eski
  aboneliği kapatır, haklar çakışmaz ve gelir `subscriber.product_change` olarak raporlanır. Dönem sonuna ertelenen değişimde (`DEFERRED`) Play yeni jetonu
  yenilemeye dek **eski** ürün kimliğiyle döndürür; haklar o ana dek eski üründen gelir.
- Aynı işlem tekrar gönderilirse yeni kayıt oluşmaz; yanıt aynıdır.
- İşlem başka bir `appUserId`'ye aitse sonuç uygulamanın **aktarım davranışına** (`transferBehavior`, konsoldan uygulama başına seçilir) bağlıdır:
  - `keep_with_original`: hak işlemin ilk sahibinde kalır, yanıt yine `200` döner. Yanıtın `subscriber` alanı isteyen kullanıcıyı gösterir ve hak onda görünmez; `transferred: false` alanı eklenir. (1.0 davranışı; mevcut uygulamaların varsayılanı.)
  - `transfer_to_new`: işlem zincirinin tamamı isteyen kullanıcıya taşınır, yanıta `transferred: true` eklenir ve eski sahibe `subscriber.transfer` olayı üretilir. Yeni oluşturulan uygulamaların varsayılanıdır.
  - `transfer_if_no_active`: zincir etkin bir abonelik değilse taşınır (`transferred: true`), etkin bir abonelikse ilk sahipte kalır (`transferred: false`). Tek seferlik ürünler aktarımı engellemez.

### 3.3 `POST /sdk/v1/subscribers/{appUserId}/identify`

Gövde `{ "newAppUserId": "user_42" }`.

- `{appUserId}` anonimse (`$anon:` ile başlıyorsa) ve `newAppUserId` daha önce görülmemişse, anonim abone yeni kimliğe taşınır. `originalAppUserId` anonim kimlik olarak kalır.
- `newAppUserId` zaten varsa, anonim abonenin işlemleri ona taşınır.
- Anonim olmayan bir kimlikten başka kimliğe geçiş birleştirme yapmaz; yalnız yeni kimliğin abonesini döndürür.
- Yanıt `200`: `{ "subscriber": …, "created": true|false }`. Burada `created`, `newAppUserId` ile yeni abone oluşup oluşmadığını belirtir.

### 3.4 `GET /sdk/v1/offerings?appUserId=user_42`

Satış ekranında gösterilecek paketler. App Store ve Google Play ürünlerinde fiyat **göstermez**: fiyatı SDK, StoreKit/Play
Billing'den yerel olarak alır. Web ürünlerinde fiyat `products.web` içinde gelir (3.11.1).

```json
{
  "currentOfferingId": "default",
  "offerings": [
    {
      "identifier": "default",
      "description": "Standart teklif",
      "metadata": {},
      "packages": [
        { "identifier": "$annual", "platformProductIds": { "apple": "com.acme.premium.annual", "google": "premium_annual:annual-base" } },
        { "identifier": "$monthly", "platformProductIds": { "apple": "com.acme.premium.monthly", "google": "premium_monthly:monthly-base" } }
      ]
    }
  ]
}
```

- Her pakette ayrıca `products` nesnesi bulunur: `{ "apple": { "productId" } | null, "google": { "productId" } | null, "web": {…} | null }`.
  `platformProductIds` geriye uyum için aynen sürer ve web ürününü içermez. Yalnız web ürünü olan pakette
  `platformProductIds` boş nesnedir; web satın alması yapmayan SDK bu paketi atlar.
- Google ürün kimliği `productId:basePlanId` biçimindedir. Tek seferlik üründe yalnız `productId` bulunur.
- Paket kimlikleri:
  - Hazır olanlar: `$annual`, `$six_month`, `$three_month`, `$two_month`, `$monthly`, `$weekly`, `$lifetime`.
  - Bunların dışında serbest bir kimlik de verilebilir.

#### 3.4.1 Paywall ve deney (geriye uyumlu ek alanlar)

İsteğe bağlı sorgu parametreleri (deney hedef kitlesi ve hedefleme için): `country` (cihaz bölgesi, ISO 3166-1 alpha-2, ör. `TR`) ve
`appVersion` (uygulama sürümü, ör. `1.4.0`). Platform `X-Monaryo-Platform` başlığından okunur.

Konsolda yayınlanmış (dört göz onaylı) bir paywall'un bağlı olduğu teklifte `paywall` alanı bulunur. Paywall yoksa alan
**hiç gelmez**; eski SDK'lar bilinmeyen alanları yok sayar.

```json
{
  "currentOfferingId": "default",
  "offerings": [
    {
      "identifier": "default",
      "description": "Standart teklif",
      "metadata": {},
      "packages": [ … ],
      "paywall": {
        "id": "default",
        "version": 3,
        "experimentId": "5f0c…",
        "variant": "b",
        "document": { "schemaVersion": 1, "defaultLocale": "tr", "…": "contracts/paywall-v1.json" }
      }
    }
  ],
  "experiment": { "id": "5f0c…", "variant": "b" }
}
```

- `paywall.document` `contracts/paywall-v1.json` şemasına uyar (örnek: `contracts/examples/paywall-v1.example.json`).
  `schemaVersion` SDK'nın tanıdığından büyükse `/offerings` yine başarılıdır; SDK paywall'u çizmeye çalıştığında
  "desteklenmeyen şema" hatası döndürür (teklifler ve paketler etkilenmez).
- `experimentId` ve `variant` yalnız abone bir deneye atanmışsa bulunur; aksi halde alanlar gelmez. Üst düzey
  `experiment` alanı da yalnız bu durumda gelir.
- **Deney ataması** (`appUserId` verildiyse): abone deneyin hedef kitlesindeyse (ülke, platform, uygulama sürümü) ve
  trafik yüzdesine düşüyorsa `SHA-256("<deneyKimliği>:<tur>:<appUserId>")` karmasıyla deterministik olarak bir
  varyanta atanır ve atama kalıcı yazılır. Sonraki isteklerde (hedef kitle, trafik ya da varyant payları değişse bile) kalıcı
  atama esas alınır. Anonim kimlik `logIn` ile gerçek kimliğe bağlanırsa atama aboneyle birlikte taşınır.
- **Varyantlar:** bir deneyde 2–10 varyant olabilir; `variant` değeri `a`–`j` harflerinden biridir ve `a` kontroldür. SDK değeri yorumlamaz,
  olaylarda aynen geri gönderir. Karmanın ilk 8 baytı (büyük uçlu) 10000'e bölünür; kalan, payların varyant sırasıyla böldüğü aralığa göre
  varyantı verir.
- **Katılımı daraltan ayarlar:** deney kayıtlı bir kitleye bağlanabilir; aynı dışlama grubundaki deneylerden bir aboneye en çok biri
  uygulanır; çalışma alanının holdout grubundaki abone hiçbir deneye girmez. Var olan atama bu ayarların hepsinden önce gelir.
- Varyant farklı bir teklife bağlıysa `currentOfferingId` o abone için varyantın teklifidir.
- Gizli anahtarla yapılan istek yeni abone ya da yeni atama oluşturmaz; yalnız var olan atamayı okur. Duraklatılmış
  deneyde herkes kontrol varyantını (A) deney bilgisi olmadan alır; atamalar silinmez, deney sürdürülünce aynen geçerlidir.
- Deneye girmeyen abone kontrol varyantını (A) deney bilgisi olmadan alır. Kazanan yayınlanmış (tamamlanmış) deneyde
  herkes kazanan varyantı alır.
- SDK son başarılı `/offerings` yanıtını (paywall belgesiyle) cihazda saklar; ağ yoksa paywall önbellekten çizilir.
- **Çıkış teklifi (1.4.0):** belgede `exitOffer` tanımlıysa ve kullanılabilirse sunucu onu `paywall.exitOffer` olarak çözer:

  ```json
  "exitOffer": {
    "offeringId": "son_sans",
    "frequency": { "type": "days", "days": 7 },
    "paywall": { "id": "exit", "version": 2, "document": { "…": "contracts/paywall-v1.json" } }
  }
  ```

  `frequency.type` `session` (uygulama açılışında bir kez; `days` gelmez) ya da `days` (`days` günde bir kez) olur. `paywall` yoksa
  SDK aynı belgeyi `offeringId` teklifinin paketleriyle çizer. Hedef paywall bu ortamda yayında değilse ya da teklif yanıtta yoksa
  alan hiç gelmez. Çıkış ekranı deneye katılmaz. SDK `document.exitOffer` alanını kullanmaz, yalnız çözülmüş alana bakar.
- **1.4.0 öncesi SDK'lara uyarlama:** `X-Monaryo-SDK` sürümü 1.4.0'dan küçükse ya da başlık yoksa belge eski bileşenlere indirgenir:
  videonun kapağı ve karuselin ilk görseli `image` olur; geri sayım, sekmeler ve `visibleWhen` taşıyan bileşenler çıkarılır;
  `{{custom.ad}}` yerine varsayılan metin yazılır; `variables` ve `exitOffer` gönderilmez. `schemaVersion` `1` kalır; yeni bileşen
  içermeyen belge değişmeden gider.

#### 3.4.2 Yerleşim (placement)

`GET /sdk/v1/offerings?placement=onboarding`: geliştirici, uygulamada paywall gösterdiği her yere kısa bir anahtar verir
(`^[a-z][a-z0-9_-]{0,47}$`, ör. `onboarding`, `settings`, `feature_gate`); hangi paywall'un gösterileceği konsolda bu
anahtara eşlenir. Eşleme tüm uygulamalar için ya da tek uygulama için yapılır; uygulamaya özel eşleme önce gelir.

- Yanıtta tek `paywall` bulunur: yerleşimin paywall'u. `paywall.id` sunulan paywall'un kimliği, `paywall.placement`
  istekteki anahtardır. Yerleşim istendiğinde `currentOfferingId` paywall'u taşıyan tekliftir.
- **Düşüş kuralı:** yerleşim bilinmiyorsa ya da eşlenen paywall arşivlenmişse, uygulamanın ortamında yayında değilse
  veya bağlı olduğu teklif uygulamada yoksa varsayılan (`default`) paywall döner. Bu bir hata değildir; `paywall.id`
  `default`, `paywall.placement` yine istekteki anahtardır. Biçimi geçersiz anahtar da varsayılanı alır, ama
  `placement` alanı gelmez.
- Parametresiz istek yalnız varsayılan paywall'u döndürür ve `placement` alanı gelmez (önceki davranış).
- Deney ataması yalnız sunulan paywall'un deneyi için yapılır; her paywall'un deneyi ayrıdır.
- **Ortam:** sandbox uygulamaları paywall'un sandbox'ta yayındaki sürümünü (yoksa canlıdakini), production uygulamaları
  yalnız canlı yayındaki sürümünü alır.
- Yanıt yerleşime göre değiştiğinden SDK çevrimdışı önbelleğini yerleşim başına tutar; bir yerleşimin yanıtını başka
  yerleşim için ya da parametresiz istek için kullanmaz.

#### 3.4.3 Hedefleme kuralları

Konsolda yerleşim başına sıralı kurallar tanımlanabilir: “kitle → teklif grubu, paywall ya da deney”, isteğe bağlı başlangıç ve bitiş zamanıyla.
Kararı sunucu verir; SDK'da değişiklik gerekmez ve yanıtın biçimi aynıdır.

- Uygulamanın kendi listesi varsa o, yoksa tüm uygulamalar için olan liste kullanılır. Etkin, zamanı gelmiş, kitlesi uyan ve hedefi uygulamanın
  ortamında sunulabilen ilk kural uygulanır. Uyan kural yoksa 3.4.2'deki eşleme ve düşüş kuralı geçerlidir. `placement` verilmeyen istekler için
  konsolda ayrı bir liste (`default`) vardır.
- Teklif grubu hedefinde `currentOfferingId` kuralın teklifidir; yerleşimin paywall'u bu teklifle en az bir ortak pakete sahipse onunla gelir,
  değilse `paywall` gelmez. Paywall hedefinde deney uygulanmaz; deney hedefinde 3.4.1'deki atama kuralları geçerlidir.
- Kuralda abone başına gösterim sınırı olabilir (“son N günde en çok M gösterim”). Sunucu bunu 3.6'daki `paywall_impression` olaylarından
  değerlendirir. Sınırı dolan paywall o istekte sunulmaz; yerine sunulacak paywall yoksa `paywall` alanı gelmez. Yanıtın biçimi değişmez.
- **Kullanılan istek bilgileri:** `country` ve `appVersion` parametreleri, `X-Monaryo-Platform`, `X-Monaryo-SDK` ve `Accept-Language` başlıkları.
  Hepsi isteğe bağlıdır. Gönderilmeyen bilgi için abonenin son bilinen değeri kullanılır; o da yoksa o bilgiye dayanan koşul sağlanmaz.
- `appUserId` verilmeyen istekte abonelik, ürün, hak, harcama ve öznitelik koşulları sağlanmaz.
- Kitle adları, koşulları, kural kimlikleri ve kararın gerekçesi yanıtta **yer almaz**.

#### 3.4.4 Ürün-hak eşlemesi (`productEntitlements`)

Sunucuya ulaşılamazken yapılan satın almanın cihazda hangi hakkı açacağını söyler (7.7). Geriye uyumlu ek alandır; eski SDK'lar yok sayar.

```json
"productEntitlements": {
  "environment": "production",
  "maxAccessSeconds": 259200,
  "products": [
    { "store": "apple", "productId": "com.acme.premium.annual", "entitlements": ["premium"] },
    { "store": "google", "productId": "pass_1d", "entitlements": ["premium"], "accessSeconds": 86400 }
  ]
}
```

- Uygulamanın arşivlenmemiş ve bir hakka bağlı App Store ve Google Play ürünlerini içerir. Tüketilebilir ürün, Amazon ve web ürünü
  girmez. Böyle ürün yoksa alan gelmez.
- `environment`: anahtarın ortamı. `maxAccessSeconds`: geçici erişimin üst sınırı (3 gün). `accessSeconds`: süreli tek seferlik ürünün
  erişimi 3 günden kısaysa gelir.
- Google'da `productId`, temel plan olmadan ürün kimliğidir.
- Yanıt 3.7'deki gibi imzalıdır. SDK eşlemeyi yalnız imzası doğrulanan yanıttan saklar; yeni doğrulanmış yanıtta alan yoksa eşleme silinir.

#### 3.4.5 Tüketilebilir ürünler (`consumableProducts`)

Uygulamanın arşivlenmemiş Google Play tüketilebilir ürünlerini listeler. Geriye uyumlu ek alandır; eski SDK'lar yok sayar.

```json
"consumableProducts": { "google": ["coins_100", "coins_500"] }
```

- Google Play'de tüketilmeyen tek seferlik ürün ikinci kez satın alınamaz (`ITEM_ALREADY_OWNED`). Android SDK'ları, satın alma
  Monaryo'ya bildirildikten sonra bu listedeki ürünü tüketir. Uygulamanın verdiği `consumableProductIds` listesiyle birleştirilir.
- App Store'da tüketilebilir ürünü StoreKit bitirir; Amazon'da tür makbuzdan okunur. Bu yüzden yalnız `google` gelir.
  Böyle ürün yoksa alan gelmez.
- SDK listeyi imzası doğrulanan ya da doğrulaması kapalı yanıttan saklar; doğrulaması başarısız yanıttaki liste kullanılmaz.
  Yeni yanıtta alan yoksa liste silinir.

### 3.5 `POST /sdk/v1/subscribers/{appUserId}/attributes`

Abone özniteliklerini yazar. Herkese açık ve gizli anahtarla çağrılabilir; herkese açık anahtarla abone yoksa oluşturulur.

```json
{ "attributes": { "$email": "ayse@example.com", "$displayName": "Ayşe", "favorite_team": "Fenerbahçe", "plan_hint": null } }
```

- Değer metin ya da `null`'dır. `null` veya boş metin özniteliği siler.
- Rezerve anahtarlar `$` ile başlar:
  - Kişisel/hassas (sunucuda AES-256-GCM ile şifreli saklanır, denetim kaydına değer yazılmaz): `$email`, `$displayName`, `$phoneNumber`, `$apnsTokens`, `$fcmTokens`, `$idfa`, `$idfv`, `$gpsAdId`.
  - Entegrasyon kimlikleri (aynı biçimde şifreli saklanır; yalnız bağlanan servise olay iletirken kullanılır): `$amplitudeUserId`, `$amplitudeDeviceId`, `$mixpanelDistinctId`, `$firebaseAppInstanceId`, `$appsflyerId`, `$adjustId`, `$segmentAnonymousId`. Rezerve adı tanımayan SDK sürümü aynı adı `$` olmadan özel öznitelik olarak gönderebilir.
  - Hassas olmayan: `$campaign` ve `$mediaSource` (müşteriyi getiren kampanya ve kaynak; göstergelerde süzgeç ve kırılımdır, 4.6; kişisel veri yazılmaz. SDK'lar 1.4.0'a kadar bu iki adı yerelde reddeder: `campaign` ve `mediaSource` özel öznitelikleri aynı sonucu verir), `$attConsentStatus` (`notDetermined`, `restricted`, `denied`, `authorized`), `$osVersion` (işletim sistemi sürümü), `$refundDataConsent` (`true`/`false`; satın alma bilgisinin iade incelemesi için Apple ile paylaşılmasına müşterinin izni).
  - Sunucunun yazdığı: `$appleAds…` (3.15). Hiçbir anahtarla yazılamaz ya da silinemez (`validation_failed`, `read_only`).
  - `$ip` **saklanmaz** (KVKK/GDPR veri en aza indirme); gönderilirse yanıtın `ignored` listesinde döner.
  - Bilinmeyen `$` anahtarı `validation_failed` döner.
- Özel anahtar deseni: `^[A-Za-z][A-Za-z0-9_.-]{0,39}$`. Değer en çok 500 karakter. Abone başına en çok 50 öznitelik (rezerve dahil, `$appleAds…` hariç).
- `$email` geçerli bir e-posta, `$phoneNumber` `+` ve 7–15 rakam olmalıdır. `$apnsTokens`/`$fcmTokens` virgülle ayrılmış jetonlardır.
- Yanıt `200`: `{ "updated": 3, "deleted": 1, "ignored": ["$ip"] }`.
- Öznitelikler herkese açık anahtarla **okunamaz** (3.1 yanıtında yer almaz); gizli anahtarlı yönetim API'si (bölüm 4), konsol ve webhook gövdeleri içerir.

### 3.6 `POST /sdk/v1/events`

Paywall olaylarını bildirir. Gövde en çok 64 KB, istek başına 1–50 olay.

```json
{
  "events": [
    {
      "id": "0b7f4d1e-6a3c-4e1b-9d2a-1f0c8e5b7a21",
      "type": "paywall_impression",
      "appUserId": "user_42",
      "occurredAt": "2026-12-12T09:30:00Z",
      "offeringId": "default",
      "paywallId": "default",
      "placement": "onboarding",
      "paywallVersion": 3,
      "experimentId": "5f0c…",
      "variant": "b",
      "packageId": "$annual",
      "locale": "tr-TR"
    }
  ]
}
```

- `type`: `paywall_impression` (paywall ekranda göründü), `paywall_close` (kullanıcı satın almadan kapattı),
  `purchase_started` (CTA ile mağaza satın alma akışı başladı; `packageId` zorunlu), `paywall_survey_response` (1.5.0: çıkış anketinde
  seçenek seçildi; `surveyOption` zorunlu, öteki türlerde gönderilmez).
- `surveyOption` (1.5.0): belgenin `exitSurvey.options[].id` değeri (`^[a-z][a-z0-9_]{0,31}$`). Olayın paywall alanları anketin sorulduğu ana
  paywall'unkidir (çıkış teklifi ekranından sonra sorulsa bile `exitOffer` gönderilmez).
- `id`: istemcinin ürettiği UUID v4. **Idempotent**: aynı uygulamada aynı `id` ikinci kez gelirse yeniden yazılmaz ve
  `duplicates` sayısına eklenir.
- `occurredAt` gelecekte (5 dakikadan fazla) ya da 30 günden eski olamaz. `offeringId` zorunlu;
  `paywallId` (verilmezse `default`), `placement`,
  `paywallVersion`, `experimentId`, `variant`, `packageId`, `locale` isteğe bağlıdır ve `/offerings` yanıtındaki
  değerlerle gönderilir. Biçimi geçersiz `placement` hata değildir, yerleşimsiz kaydedilir. `experimentId` ile `variant` birlikte gelir ya da hiç gelmez.
- `locale`: cihazın yerel ayar etiketi (BCP 47, ör. `tr-TR`; en çok 35 karakter). Belgede hangi dilin çizildiği bu
  etiketten paywall-v1 çözümleme kuralıyla (tam etiket → dil → `defaultLocale`) bulunur.
- `exitOffer` (1.4.0, isteğe bağlı): olay çıkış teklifi ekranından geliyorsa `true`; yalnız paywall olaylarında bulunur. Bu olaylarda
  `offeringId`, `paywallId` ve `paywallVersion` çıkış ekranınındır, `placement` ana paywall'unkidir, deney alanları gelmez.
- Platform `X-Monaryo-Platform` başlığından okunur. Doğrulama hataları `422 validation_failed` ve
  `fields["events.<sıra>.<alan>"]` ile döner (ör. `events.0.packageId: required`); bilinmeyen alan `400 invalid_json`.
- Hız sınırı: genel SDK sınırına ek olarak anahtar + `appUserId` başına saniyede 2, anlık 20 istek; aşılırsa `429 rate_limited`.
- Yanıt `200`: `{ "accepted": 1, "duplicates": 0 }`.
- SDK'lar olayları çevrimdışında cihazda kuyruğa alır (en çok 100 olay) ve ağ geldiğinde aynı `id` ile yeniden gönderir.

#### 3.6.1 Satın alma denemesi olayları (1.4.0)

Mağaza satın almasının nasıl sonuçlandığını bildirir; başarısız ve yarıda kalan denemeler panelde, raporlarda ve MCP'de
bu olaylardan görünür. Aynı uç, aynı kuyruk ve aynı `id` kuralı geçerlidir.

```json
{ "id": "7c1d…", "type": "purchase_failed", "appUserId": "user_42", "occurredAt": "2026-12-14T10:00:00Z",
  "store": "google", "productId": "premium_annual", "errorCode": "store_unavailable", "storeCode": "SERVICE_UNAVAILABLE(2)",
  "offeringId": "default", "packageId": "$annual", "paywallId": "default", "placement": "onboarding", "locale": "tr-TR" }
```

| type | Ne zaman |
|---|---|
| `purchase_completed` | Mağaza satın alması başarılı oldu **ve** Monaryo `POST /sdk/v1/purchases` isteğine `200` döndü |
| `purchase_cancelled` | Kullanıcı mağaza ekranını satın almadan kapattı |
| `purchase_pending` | Ödeme beklemede (Apple Ask to Buy / SCA, Google bekleyen satın alma, web ödemesi sonuçlanmadı) |
| `purchase_failed` | Mağaza hata verdi ya da Monaryo satın almayı doğrulamadı |
| `restore_completed` | `restorePurchases()` bitti (geri yüklenecek işlem olmasa da) |
| `restore_failed` | `restorePurchases()` hata verdi |

- `store` zorunludur: `apple`, `google`, `amazon`, `stripe`, `paddle`, `iyzico` ya da `test`.
- `productId`: mağaza ürün kimliği (1–255 karakter). `purchase_*` türlerinde zorunludur, `restore_*` türlerinde gönderilmez.
- `errorCode`: `purchase_failed` ve `restore_failed` için zorunludur, öteki türlerde gönderilmez. Biçim `^[a-z][a-z0-9_]{1,47}$`.
  Mağaza hatasında 7.5'teki neden, Monaryo'nun reddinde sunucunun hata kodu (ör. `store_verification_failed`), Monaryo'ya
  ulaşılamadıysa `network_error` yazılır.
- `storeCode`: mağazanın ham hata kodu (isteğe bağlı, en çok 80 yazdırılabilir ASCII karakter; ör. `SERVICE_UNAVAILABLE(2)`,
  `StoreKitError.networkError`). Kişisel veri ve hata iletisi içermez.
- `offeringId`, `packageId`, `paywallId`, `placement`, `paywallVersion`, `experimentId`, `variant`, `locale`: isteğe bağlıdır;
  satın alma bir paywall'dan ya da paketten başladıysa 3.6'daki kurallarla gönderilir. Paywall dışı satın almada boş kalır.
- SDK bu olayları `purchase`, `changeSubscription`, teklifli satın alma, hazır paywall ve `restorePurchases` içinde **kendisi**
  gönderir; uygulamanın bir şey çağırması gerekmez. Gözlemci kipinde satın almayı uygulama yaptığı için gönderilmez.
  Uygulamanın yakaladığı hata değişmez: olay gönderimi başarısız olsa da satın alma sonucu etkilenmez.
- Bir denemede tam bir sonuç olayı vardır: `purchase_completed`, `purchase_cancelled`, `purchase_pending` ya da `purchase_failed`.
  Beklemedeki ödeme sonradan tamamlanırsa `Transaction.updates` / `onPurchasesUpdated` yolu ayrıca `purchase_completed` gönderir.
- Satın alma geçici hakla sonuçlanırsa (7.7) sonuç olayı hemen gönderilmez: sunucu işlemi onaylayınca `purchase_completed`, reddedince
  `purchase_failed` gider.

### 3.7 İmzalı yanıtlar (trusted entitlements)

Bu belgedeki `/sdk/v1/*` uçlarının yanıtları (hata yanıtları dahil), istek herkese açık (`mpk_`) ya da gizli (`msk_`) anahtarla
yapılmış olsun, Monaryo tarafından Ed25519 ile imzalanır. SDK, imzayı doğrulayarak hakların ağda (MITM, sahte sunucu, proxy) değiştirilmediğini
ve eski bir yanıtın yeniden oynatılmadığını kanıtlar. İmzalanmayanlar: `/sdk/v1/keys`, sunucudan
okunan gösterge uçları (`/sdk/v1/metrics*`, yalnız `msk_`) ve `/server/v1/*`.

#### 3.7.1 Açık anahtar: `GET /sdk/v1/keys`

Kimlik doğrulama istemez. `Cache-Control: public, max-age=3600`.

```json
{
  "signatureVersion": "monaryo-sdk-signature-v1",
  "keys": [ { "keyId": "9f2c4e1a7b3d5c60", "algorithm": "Ed25519", "publicKey": "<32 bayt açık anahtar, standart base64>" } ]
}
```

- `keyId`: açık anahtarın SHA-256 özetinin ilk 8 baytı, küçük harf onaltılık (16 karakter).
- SDK'lar açık anahtarı **uygulamaya gömülü** olarak da kabul etmeli (yapılandırma: `signingPublicKeys`). Gömülü anahtar
  yoksa ilk açılışta bu uçtan alınır ve cihazda saklanır (TOFU); anahtar kimliği değişirse uç yeniden okunur.
- Anahtar döndürme: yeni anahtar `keys` listesine önce eklenir, sonra imzada kullanılmaya başlanır. SDK, yanıttaki
  `X-Monaryo-Signature-Key-Id` değerine karşılık gelen anahtarla doğrular.

#### 3.7.2 İstek ve yanıt başlıkları

- İstek (isteğe bağlı, önerilir): `X-Monaryo-Nonce: <16–128 karakter, [A-Za-z0-9+/=_-]>`. SDK her istekte en az
  16 rastgele baytı base64 olarak gönderir. Biçim dışıysa yanıt `400 invalid_nonce` olur (yine imzalı).
- Yanıt:
  - `X-Monaryo-Signature`: Ed25519 imzası, 64 bayt, standart base64.
  - `X-Monaryo-Signature-Key-Id`: imzalayan anahtarın `keyId` değeri.
  - `X-Monaryo-Signature-Timestamp`: imza anı, Unix milisaniye (ondalık tamsayı).

İmzalanan ileti, aşağıdaki yedi satırın `\n` (LF, 0x0A) ile birleştirilmesidir; sonda satır sonu **yoktur**:

```
monaryo-sdk-signature-v1
<X-Monaryo-Signature-Key-Id>
<istekte gönderilen X-Monaryo-Nonce; gönderilmediyse boş satır>
<HTTP YÖNTEMİ büyük harf> <istek yolu, yüzde kodlu biçimiyle>[?<ham sorgu dizesi>]
<HTTP durum kodu, ör. 200>
<X-Monaryo-Signature-Timestamp>
<yanıt gövdesinin baytları üzerinde SHA-256, küçük harf onaltılık>
```

- Yol ve sorgu, SDK'nın gönderdiği biçimle aynıdır (ör. `GET /sdk/v1/subscribers/%24anon%3A3f1c?x=1`); temel adres ve
  `#` parçası girmez.
- Gövde özeti, sıkıştırma çözüldükten sonraki ham baytlar üzerinden hesaplanır. Boş gövde (ör. `204`) için
  `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` kullanılır.

#### 3.7.3 SDK doğrulama kuralları

1. Üç yanıt başlığından biri yoksa ya da imza doğrulanamazsa yanıt **güvenilmez** sayılır.
2. İletideki nonce, SDK'nın bu istek için ürettiği nonce olmalıdır (yeniden oynatma koruması).
3. `|şimdi − timestamp|` 5 dakikadan büyükse yanıt güvenilmezdir (cihaz saati kayması toleransı).
4. Doğrulama modu yapılandırılabilir: `disabled`, `informational` (varsayılan: sonuç `CustomerInfo.verification`
   alanında `verified | failed | notRequested` olarak bildirilir, haklar yine döner) ve `enforced` (güvenilmez yanıtta
   `signature_verification_failed` istemci hatası; önbellek güncellenmez). `enforced` kipte imzasız `429/5xx`
   yanıtları (ör. aradaki vekil sunucunun `502`'si) gövdesi okunmadan geçici sunucu hatası olarak işlenir.
5. Önbellekten dönen `CustomerInfo`, kaydedildiği andaki doğrulama sonucunu taşır; bu alanı taşımayan eski (1.0)
   önbellek kayıtları `notRequested` okunur.
6. İletideki yol, SDK'nın gönderdiği **tam** istek yoludur: temel adreste yol öneki varsa (ör.
   `https://ornek.com/monaryo`) önek dahildir. Her yeniden denemede yeni nonce üretilir.
7. Anahtar önbelleği: gömülü anahtar (`signingPublicKeys`) verilmişse yalnız o kullanılır. Verilmemişse ilk
   `/sdk/v1/keys` yanıtı cihazda saklanır (TOFU); yanıttaki `keyId` bilinmiyorsa uç yeniden okunur (aynı `keyId`
   için en çok dakikada bir). `/keys` öğesinde `algorithm` `Ed25519` değilse, anahtar 32 bayt değilse ya da yeniden
   hesaplanan `keyId` eşleşmiyorsa öğe atılır. TOFU, ilk açılıştaki bir MITM'e karşı koruma sağlamaz; üretim
   uygulamaları anahtarı gömmelidir.
8. Ed25519'u yerel olarak desteklemeyen ortam (eski tarayıcı, Node 18): `informational` kipte sonuç `notRequested`,
   `enforced` kipte `signature_verification_failed` olur. Tarayıcıda `/sdk/v1/*` her kökene açıktır (bkz. 1);
   CORS yanıtı `X-Monaryo-Nonce` istek başlığına izin verir ve üç imza başlığını `Access-Control-Expose-Headers` ile açar.
   Müşteri sitesi için ayrıca ayar gerekmez.
9. Test vektörleri: `contracts/examples/sdk-signature-v1.vectors.json` (yalnız test anahtarı).

### 3.8 Teklifler: uygunluk ve Apple promosyon imzası

Teklif kayıtları konsolda tutulur (Satın alma → uygulama → Teklifler) ya da App Store Connect'ten içe aktarılır.
Türler: `promotional` (Apple, sunucu imzası gerekir), `win_back` (Apple, imza gerekmez; StoreKit 2 win-back), 
`offer_code` (Apple teklif kodu / Google promosyon kodu), `developer_offer` (Google Play temel plan teklifi).

#### 3.8.1 `GET /sdk/v1/offers?appUserId=user_42[&productId=com.acme.premium.annual]`

```json
{
  "offers": [
    { "store": "apple", "kind": "promotional", "productId": "com.acme.premium.annual", "offerIdentifier": "comeback50",
      "displayName": "Geri dön %50", "eligible": true, "requiresSignature": true },
    { "store": "google", "kind": "offer_code", "productId": "premium_annual", "offerIdentifier": "basin",
      "displayName": "Basın", "eligible": true, "requiresSignature": false,
      "code": "BASIN2026", "redemptionUrl": "https://play.google.com/redeem?code=BASIN2026" }
  ]
}
```

- Yalnız etkin kayıtlar döner. `eligible`, kaydın geçerlilik aralığı (`startsAt`/`endsAt`), uygunluk kuralı
  (`any | new | existing | expired`) ve abonenin o mağazadaki abonelik geçmişiyle hesaplanır:
  - `promotional`: abone o mağazada en az bir kez abone olmuş olmalıdır (Apple kuralı).
  - `win_back`: aboneliği bitmiş (etkin aboneliği olmayan) eski aboneler.
  - `new`: hiç abone olmamış; `existing`: etkin abone; `expired`: eski abone.
- `code` ve `redemptionUrl` yalnız uygun aboneye ve yalnız `offer_code` türünde döner. Apple adresi
  `https://apps.apple.com/redeem?id=<Apple uygulama kimliği>&code=<kod>` biçimindedir.
- Win-back teklifinin nihai uygunluğunu StoreKit belirler (`eligibleWinBackOfferIds`); bu alan bilgilendiricidir.

#### 3.8.2 `POST /sdk/v1/offers/sign`

```json
{ "appUserId": "user_42", "productId": "com.acme.premium.annual", "offerIdentifier": "comeback50",
  "appAccountToken": "6f1c2b3a-1111-4222-8333-944455556666", "transactionId": "2000000123456789" }
```

- `appAccountToken` (UUID) ve `transactionId` isteğe bağlıdır. `appAccountToken` verilirse satın almada **aynı değer**
  kullanılmalıdır; imzaya küçük harfle girer.
- Teklif `apple` + `promotional` olarak kayıtlı ve etkin olmalı (`404 offer_not_found`), abone uygun olmalı
  (`403 offer_not_eligible`). Uygulamanın App Store Server API anahtarı (In-App Purchase anahtarı) ve paket kimliği
  tanımlı değilse `409 store_not_configured`.

Yanıt `200`:

```json
{
  "keyIdentifier": "2X9R4HXF34",
  "productId": "com.acme.premium.annual",
  "offerIdentifier": "comeback50",
  "nonce": "a1b2c3d4-0000-4000-8000-1234567890ab",
  "timestamp": 1765983600000,
  "signature": "<ECDSA P-256 SHA-256, DER, standart base64>",
  "jws": "<ES256 compact JWS>",
  "expiresAt": "2026-12-13T09:30:00Z"
}
```

- **StoreKit 2 (önerilen):** `Product.PurchaseOption.promotionalOffer(_ offerID:, compactJWS: jws)`. Xcode 26+
  SDK'sında iOS 15'e kadar geri taşınmıştır (`@backDeployed`); Swift SDK `jws` geldiğinde her sürümde bunu kullanır.
  JWS başlığı `{alg: ES256, kid, typ: JWT}`; yük `iss, iat, aud: "promotional-offer", bid, nonce, productId,
  offerIdentifier[, transactionId]`, `exp` içermez.
- **Eski yöntem (StoreKit 1 / iOS 17.4 öncesi StoreKit 2):** `Product.PurchaseOption.promotionalOffer(offerID:
  offerIdentifier, keyID: keyIdentifier, nonce: UUID(nonce), signature: Data(base64: signature), timestamp: timestamp)`.
  İmzalanan ileti `bundleId⁣keyIdentifier⁣productId⁣offerIdentifier⁣appAccountToken⁣nonce⁣timestamp`
  (ayırıcı U+2063; `appAccountToken` verilmediyse boş). Flutter (`in_app_purchase_storekit`) yalnız bu yöntemi
  destekler ve iOS 17.4+ gerektirir; daha eski sürümde SDK `offer_not_supported` döndürür.
- SDK satın alma başına küçük harfli bir UUID üretir; aynı değer `appAccountToken` olarak hem bu isteğe hem de
  StoreKit satın alma seçeneğine verilir. Teklifli satın almada `POST /sdk/v1/purchases` gövdesine liste fiyatı
  (`priceMicros`/`currency`) yazılmaz.
- İmza 24 saat geçerlidir (`expiresAt`, Apple kuralı); SDK süresi geçen imzayı yeniden ister ve imzayı önbelleğe almaz.

### 3.9 Test Store (`store = test`)

Gerçek mağaza olmadan (Unity Editor, masaüstü, web önizleme, CI) satın alma akışını denemek içindir. Konsolda uygulama
başına açılır (varsayılan kapalı; açık anahtar uygulamaya gömülü olduğundan herkes test satın alması oluşturabilir).

#### 3.9.1 `POST /sdk/v1/test-store/purchases`

```json
{ "appUserId": "user_42", "productId": "com.acme.premium.annual", "period": "P1Y", "presentedOfferingId": "default",
  "priceMicros": 59990000, "currency": "USD" }
```

- `productId`: uygulamada (Apple ya da Google için) tanımlı bir ürün kimliği; Google'da temel plan eki olmadan.
  Tanımlı değilse `422 product_not_configured`. Ürünün hakları Apple/Google tanımıyla aynıdır.
- `period`: abonelik süresi, ISO 8601 (`P1W`, `P1M`, `P3M`, `P6M`, `P1Y`, `P3D`); varsayılan `P1M`. Tek seferlik
  ürünlerde yok sayılır. `priceMicros` ve `currency` birlikte verilir ya da hiç verilmez.
- Test Store kapalıysa `409 test_store_disabled`. Test Store yalnız `sandbox` uygulamada açılabilir; `production`
  uygulamanın anahtarıyla yapılan çağrı, ayar ne olursa olsun aynı hatayı alır (ödeme alınmadan hak ve sanal para
  üretilmesini önler).

Yanıt `200`:

```json
{ "subscriber": { "…": "3.1 ile aynı" },
  "transaction": { "store": "test", "environment": "sandbox", "productId": "com.acme.premium.annual",
    "productType": "subscription", "transactionId": "test_Q2x…", "originalTransactionId": "test_Q2x…",
    "status": "active", "purchasedAt": "…", "expiresAt": "…", "revokedAt": null, "willRenew": true,
    "priceMicros": 59990000, "currency": "USD" } }
```

- İşlemler her zaman `environment = sandbox` yazılır: gelir göstergelerine ve analitiğe girmez; webhook'lar
  (`subscriber.updated`, ayrıntılı türler) `environment: "sandbox"` ile gider.
- Yenileme, iptal, iptalin geri alınması, faturalama sorunu, süre bitimi ve iade **konsoldan** simüle edilir
  (`POST /v1/purchases/apps/{appId}/test-store/transactions/{transactionId}/{renew|cancel|uncancel|billing_issue|expire|refund}`).
  SDK yeni durumu `getCustomerInfo()` ile okur.

#### 3.9.2 SDK davranışı (`useTestStore: true`)

- Gerçek mağaza (StoreKit / Play Billing) hiç çağrılmaz; `/offerings` paketleri fiyatsız "Test Store ürünü" ile döner
  (`isTestStoreProduct: true`, `hasPrice: false`, başlık = ürün kimliği).
- Ürün kimliği: platformun kimliği (iOS'ta `apple`, Android'de `google` kimliğinin `:` öncesi), yoksa diğeri.
- `period` paket kimliğinden türetilir: `$annual` `P1Y`, `$six_month` `P6M`, `$three_month` `P3M`, `$two_month` `P2M`,
  `$monthly` `P1M`, `$weekly` `P1W`; diğer paketlerde gönderilmez (sunucu varsayılanı).
- `restorePurchases()` aboneyi sunucudan zorla yeniler. Test Store'da teklifli satın alma `offer_not_supported` döner.

### 3.10 Oyun cüzdanı (sanal para)

Uygulamanın sanal para birimleri konsolda **Oyun Ekonomisi** ekranında tanımlanır. Bağlanan tüketilebilir mağaza ürünü
satın alınıp `POST /sdk/v1/purchases` ya da mağaza bildirimiyle doğrulandığında tutar cüzdana işlem başına tam bir kez
eklenir; SDK'nın ayrıca bir istek göndermesi gerekmez. Tutarlar tamsayıdır ve gerçek para değildir.

**Herkese açık anahtar bakiyeyi yalnız okuyabilir ve harcayabilir; hiçbir uçla artıramaz.** Üç uç da açık ve gizli
anahtarla çalışır, yanıtları imzalanır (3.7). Açık anahtarla abone yoksa oluşturulur; gizli anahtarla
`404 subscriber_not_found` döner. Para biriminin açılış bakiyesi, cüzdan ilk açıldığında bir kez verilir
(`reason: "grant"`, `reference: "initial_balance"`).

#### 3.10.1 `GET /sdk/v1/subscribers/{appUserId}/wallet`

```json
{ "appUserId": "user_42",
  "balances": [ { "currency": "gems", "name": "Gems", "balance": 350, "updatedAt": "2026-12-12T09:30:00Z" } ] }
```

O birimde henüz hareket yoksa `updatedAt` `null` gelir.

#### 3.10.2 `POST /sdk/v1/subscribers/{appUserId}/wallet/spend`

```http
POST /sdk/v1/subscribers/user_42/wallet/spend
Authorization: Bearer mpk_…
Idempotency-Key: 5b0e7c1e-6f0a-4b0e-9d53-0a4f3f1f7a10

{ "currency": "gems", "amount": 50, "reference": "sword_of_dawn" }
```

- `currency`: para biriminin anahtarı. `amount`: 1–1.000.000.000. `reference`: isteğe bağlı, en çok 120 karakter.
- `Idempotency-Key`: zorunlu, en çok 200 karakter. Eksik ya da geçersizse `422 validation_failed` ve
  `fields["Idempotency-Key"]` döner. SDK her harcama niyeti için bir anahtar üretir, yeniden denemede aynısını gönderir.

Yanıt `200`:

```json
{ "appUserId": "user_42",
  "transaction": { "id": "0c6f…", "currency": "gems", "amount": -50, "reason": "spend", "balanceAfter": 300,
    "reference": "sword_of_dawn", "createdAt": "2026-12-12T09:31:00Z" },
  "balance": { "currency": "gems", "balance": 300 } }
```

- Aynı anahtar ve aynı gövdeyle tekrar yeni hareket açmaz: ilk yanıt `Idempotent-Replayed: true` başlığıyla döner.
  Buradaki `balance` ilk işlemden hemen sonraki bakiyedir; güncel değer 3.10.1'den okunur.
- Aynı anahtar farklı gövdeyle gelirse `409 idempotency_key_reused`.
- Anahtar aboneye bağlıdır: kimlik değişip (`logIn` / `logOut`) istek başka bir aboneye giderse aynı anahtar yeni bir
  harcama sayılır. Sonucu belirsiz kalan harcama, kimlik değişmeden yinelenmelidir.
- Bakiye yetmezse `409 insufficient_balance`; kısmi harcama yapılmaz. Para birimi uygulamadan harcamaya kapalıysa açık
  anahtar `403 client_spend_disabled` alır.

#### 3.10.3 `GET /sdk/v1/subscribers/{appUserId}/wallet/transactions`

Sorgu: `currency` (isteğe bağlı), `limit` (1–200, varsayılan 50), `cursor`. Sıra yeniden eskiyedir; `nextCursor` yoksa son
sayfadır.

```json
{ "transactions": [
    { "id": "9d1a…", "currency": "gems", "amount": 100, "reason": "purchase", "balanceAfter": 350,
      "store": "apple", "storeTransactionId": "2000000123456789", "createdAt": "2026-12-12T09:30:00Z" } ],
  "nextCursor": "…" }
```

`reason`: `purchase`, `grant`, `spend` (eksi), `refund` (eksi), `adjustment` (artı ya da eksi), `expire` (eksi). İstemci
bilinmeyen değerleri kabul etmelidir. `reference`, `store` ve `storeTransactionId` yalnız varsa gelir.

#### 3.10.4 Satın alma, iade ve kimlik kuralları

- Çoklu adet satın almada tutar adetle çarpılır. Sandbox işlemleri de cüzdana yazılır. Başka sağlayıcıdan içe aktarılan
  geçmiş satın alımlar cüzdana yazılmaz.
- İadede ürünün kazandırdığı tutar geri alınır. Bakiye yetmezse sıfıra iner, eksik kalan açık olarak kaydedilir ve sonraki
  kazanımlardan düşülmez. İadenin mağazaca geri çevrilmesi tutarı kendiliğinden yeniden eklemez.
- Anonim kullanıcı gerçek kimliğe bağlandığında (bölüm 2) cüzdanı taşınır. Hedefin o birimde cüzdanı zaten varsa anonim
  cüzdanın harcanmamış açılış bakiyesi taşınmaz.

### 3.11 Web ödemesi (`store = stripe | paddle | iyzico`)

Uygulama mağazası olmayan ortamlarda (web, masaüstü, WebGL) gerçek ödeme almak içindir. Geliştirici kendi ödeme
sağlayıcısı hesabını konsolda uygulamaya bağlar; tahsilat doğrudan o hesaba yapılır, kart bilgisi yalnız sağlayıcının
ödeme sayfasında girilir. Monaryo ne kart bilgisini görür ne de parayı tutar; ödemeyi sağlayıcıdan doğrular, hakkı açar,
yenileme, iade ve iptali izler. iOS ve Android uygulamalarında dijital ürünler için mağazanın kendi satın alması kullanılır;
SDK o platformlarda web ödemesini kendiliğinden başlatmaz.

#### 3.11.1 Teklifler

Sağlayıcısı bağlı ve fiyatı eşlenmiş ürünlerde `/offerings` paketinin `products` nesnesine `web` eklenir. Fiyat
sağlayıcıdan okunur; istemci fiyat göndermez.

```json
{ "identifier": "$monthly", "products": { "apple": { "productId": "…" }, "google": null,
  "web": { "productId": "premium_monthly", "provider": "stripe", "priceMicros": 9990000, "currency": "USD",
    "period": "P1M", "trialPeriod": "P7D" } } }
```

`period` tek seferlik üründe, `trialPeriod` denemesi olmayan üründe `null` olur. Web ürünü yoksa `web` alanı `null` gelir.

#### 3.11.2 `POST /sdk/v1/checkouts`

```json
{ "appUserId": "user_42", "productId": "premium_monthly", "presentedOfferingId": "default",
  "successUrl": "https://app.acme.com/odeme/tamam", "cancelUrl": "https://app.acme.com/fiyatlar", "locale": "tr",
  "buyer": { "email": "ada@example.com" } }
```

Yanıt `201`:

```json
{ "checkout": { "id": "chk_7Qm2…", "provider": "stripe", "status": "open", "url": "https://checkout.stripe.com/…",
    "expiresAt": "2026-12-13T11:00:00Z", "productId": "premium_monthly", "transactionId": null } }
```

- `Idempotency-Key` başlığı zorunludur; aynı anahtar ve gövde aynı ödeme oturumunu döndürür (`Idempotent-Replayed: true`).
  Sunucu anahtarı oturum kaydı durduğu sürece hatırlar: oturum açıkken ve kapandıktan sonra 90 gün. SDK yanıtı belirsiz kalan
  isteğin anahtarını en çok 24 saat saklar; bu süre sunucununkinden kısadır. Aynı anahtar farklı gövdeyle gelirse
  `409 idempotency_key_reused`, ilk istek sürerken gelirse `409 checkout_in_progress` döner. Bu ikincisinde SDK birkaç saniye
  bekleyip aynı anahtarla yeniden dener. Yarım kalan istek en geç 1 dakika sonra aynı anahtarla baştan işlenir. Başarısız
  istek anahtarı tüketmez. Kapanmış (`expired`, `failed`) oturum dönerse yeni ödeme için yeni anahtar üretilir.
- `locale` isteğe bağlıdır: BCP 47 dil etiketi (`tr`, `pt-BR`, `es-419`, `zh-Hans-CN`); `_` ayracı da kabul edilir. Biçimi bozuk
  değer `422 validation_failed` alır. Sağlayıcının desteklemediği dilde sayfa sağlayıcının varsayılan diliyle açılır; iyzico
  yalnız Türkçe ve İngilizce sunar.
- `successUrl` ve `cancelUrl` `https` olmalı ve kökenleri konsoldaki **izinli dönüş adresleri** listesinde bulunmalıdır;
  yoksa `422 return_url_not_allowed`. Sandbox uygulamada `http://localhost` da kabul edilir. Masaüstü uygulama iki alanı
  da boş bırakabilir: ödeme sonunda Monaryo'nun "uygulamaya dönebilirsiniz" sayfası açılır.
- Dönüş adresine `monaryo_checkout=<id>` eklenir. **Dönüş adresine gelinmesi ödeme kanıtı değildir**; SDK durumu 3.11.3
  ile sorar.
- Paddle'da ve iyzico aboneliğinde `url`, Monaryo'nun ödeme sayfasıdır; sağlayıcının formu orada açılır. Her sağlayıcıda
  kart bilgisi yalnız sağlayıcının kendi alanına girilir.
- `buyer` isteğe bağlıdır ve saklanmaz, yalnız sağlayıcıya iletilir. Alanlar: `name`, `surname`, `email`, `phone`,
  `identityNumber`, `address`, `city`, `country`, `postalCode`. Stripe ve Paddle eksik bilgiyi kendi sayfasında sorar. iyzico alıcı bilgisi ister; eksikse
  `422 buyer_required` döner ve `fields` eksik alanları sayar (`name`, `surname`, `email`, `phone`, `identityNumber`,
  `address`, `city`, `country`).
- Aynı abonelik ürünü etkinse `409 already_subscribed`; sağlayıcı bağlı değilse `409 web_payments_not_configured`; ürünün
  web fiyatı yoksa `422 product_not_configured`; sağlayıcı yanıt vermezse `503 store_unavailable`
  (aynı anahtarla yeniden denenebilir); sağlayıcı isteği reddederse `422 checkout_rejected`.
- Ücretsiz deneme kullanıcıya bir kez verilir: daha önce web aboneliği olan kullanıcıda abonelik denemesiz başlar.
- `couponCode` isteğe bağlıdır: konsolda tanımlı kupon kodu. İndirimi sağlayıcı uygular; `transactions[].priceMicros` ödenen indirimli
  tutardır. Uygulanamayan kupon oturum açmaz, `422` ve bir `coupon_…` kodu döner. iyzico abonelikte indirim desteklemez
  (`coupon_provider_unsupported`); Stripe çok dönemli indirimi yalnız aylık ve yıllık planda uygular (`coupon_duration_unsupported`) ve
  denemeli planda yalnız sürekli indirim kabul edilir (`coupon_trial_unsupported`). SDK'larda (1.5.0) web ödemesi açan yöntemler kuponu
  isteğe bağlı parametre olarak alır: `purchaseOnWeb(package, couponCode:)` ve web'de `purchase(package, { couponCode })`. Boşluklar
  kırpılır, büyük harfe çevrilmez; kupon hatası `MonaryoError` olarak `coupon_…` koduyla döner ve oturum açılmaz.

#### 3.11.3 `GET /sdk/v1/checkouts/{id}?appUserId=user_42`

`checkout` (yukarıdaki biçim) ve `status = completed` iken `subscriber` (3.1 ile aynı) döner. `status`: `open`,
`processing` (ödeme bekleniyor), `completed`, `expired`, `failed`. Oturum başka bir aboneye aitse `404 checkout_not_found`.
Bildirim gecikirse sunucu bu çağrıda durumu sağlayıcıdan kendisi okur. SDK 2 saniyede bir, en çok 10 dakika sorar.

#### 3.11.4 `POST /sdk/v1/subscribers/{appUserId}/management-session`

Yalnız gizli anahtarla (`msk_`) çalışır; açık anahtar `403 secret_key_only` alır, çünkü kullanıcı kimliğini bilen herkes
aboneliği yönetebilirdi. Gövde `{ "returnUrl": "https://…" }`, yanıt `{ "url": "https://…", "expiresAt": "…" }`. Stripe ve
Paddle'da sağlayıcının müşteri portalı açılır; iyzico'da Monaryo'nun tek kullanımlık iptal ve kart güncelleme sayfası.
Web aboneliği yoksa `404 no_web_subscription`. Bağlantı hemen kullanılır ve saklanmaz: `expiresAt` Stripe ve Paddle'da 5 dakika
(sağlayıcı kesin süre bildirmez, güvenli alt sınırdır), iyzico'da 15 dakika sonrasıdır.

#### 3.11.5 Doğrulama ve durumlar

- İşlem yalnız imzası doğrulanan bildirim ya da sağlayıcıdan okunan kayıtla yazılır; bildirim gövdesindeki duruma
  güvenilmez, nesne sağlayıcıdan yeniden okunur. Aynı bildirim ve sırası bozulmuş bildirim sonucu değiştirmez.
- `transaction.store` sağlayıcı adıdır; durumlar, yenileme, tolerans süresi, iade ve webhook türleri mağazalarla aynıdır.
  Test kipindeki sağlayıcı anahtarı yalnız `sandbox`, canlı anahtar yalnız `production` uygulamaya bağlanır.
- Tutar, vergi dahil müşterinin ödediği tutardır; sağlayıcının bildirdiği vergi gelir göstergelerinden düşülür. Sağlayıcı komisyonu biliniyorsa net gelirde düşülür, bilinmiyorsa
  "ölçülmedi" sayılır; tahmin edilmez.

#### 3.11.6 SDK davranışı

- Web (JS, Capacitor web, Flutter web, Unity WebGL): `purchase(package)` ödeme oturumu açar ve aynı
  sekmede sağlayıcı sayfasına gider; dönüşte `resumeCheckout()` sonucu verir (`configure` sırasında kendiliğinden çağrılır).
  `checkout: "popup"` seçeneği yeni pencere açar ve sonucu aynı sayfada bekler.
- Masaüstü (Flutter, Unity): sistem tarayıcısı açılır, SDK 3.11.3 ile bekler, iptal edilebilir.
- iOS ve Android'de `purchase(package)` her zaman mağazanın satın almasını kullanır. Web ödemesi yalnız açıkça
  `purchaseOnWeb(package)` çağrılınca açılır (3.11.7); web'den alınan hak `getCustomerInfo()` ile bütün SDK'larda görünür.
- Ürünün `web` alanı yoksa `store_not_available`; kullanıcı vazgeçerse `purchase_cancelled`.

#### 3.11.7 Uygulamadan web ödemesi (`purchaseOnWeb`)

iOS ve Android uygulaması, mağaza komisyonu yerine ödeme sağlayıcısının sayfasında satış yapabilir. Mağaza kuralları ülkeye göre
değişir (ör. ABD App Store'da dış satın alma bağlantısı, AB'de alternatif ödeme şartları); hangi ülkelerde açılacağına geliştirici
karar verir. Ayar varsayılan olarak kapalıdır.

- Konsol: `PUT /v1/purchases/apps/{appId}/web-payments` gövdesindeki `inApp` (`{ "enabled": true, "countries": ["US"] }`).
  `countries` mağaza ülkesidir (ISO 3166-1 alfa-2); boşsa her ülkede açıktır. `inApp` verilmezse değişmez. MCP: `set_web_payment_settings`.
- `/offerings` yanıtı ayarı taşır: `"webCheckout": { "inApp": { "enabled": true, "countries": ["US"] } }`.
- SDK `isWebPurchaseAvailable(package)`: paketin `web` ürünü var, `inApp.enabled` açık ve mağaza ülkesi (App Store `Storefront.countryCode`
  alfa-3'ten alfa-2'ye çevrilir; Google Play `BillingConfig.countryCode`) listede ya da liste boşsa `true`.
- `purchaseOnWeb(package)`: `POST /sdk/v1/checkouts` (3.11.2) `X-Monaryo-Platform: ios|android` başlığı ve `storefrontCountry` alanıyla
  çağrılır (`storefrontCountry` alfa-2 ya da alfa-3 olabilir; sunucu alfa-2'ye çevirir); `successUrl` ve `cancelUrl` gönderilmez, ödeme sonunda Monaryo'nun "uygulamaya dönebilirsiniz" sayfası açılır. Sayfa
  uygulama içi tarayıcıda (iOS `SFSafariViewController`, Android Custom Tab) açılır; SDK 3.11.3 ile 2 saniyede bir, en çok 10 dakika
  durumu sorar. `completed` olunca tarayıcı kapatılır ve güncel `CustomerInfo` döner. Kullanıcı tarayıcıyı kapatırsa SDK bir kez
  daha sorar; ödeme yoksa `purchase_cancelled`.
- Sunucu kuralı: iOS ya da Android başlığıyla gelen oturum, ayar kapalıysa `403 web_checkout_not_allowed`, ülke listede değilse
  `403 web_checkout_country_not_allowed` alır. İkisi de konsolun Ödeme hataları ekranına yazılır.

### 3.12 Amazon Appstore (`store = amazon`)

Android tabanlı SDK'lar (Android, Flutter, React Native, Capacitor, Unity, Kotlin Multiplatform) 1.2.0'dan itibaren mağaza Amazon olarak
yapılandırıldığında satın almayı Amazon Appstore SDK (`PurchasingService`) ile yapar ve bu ucu çağırır (7.2). iOS ve web'de Amazon Appstore
yoktur. Satın almayı kendisi yapan uygulama fişi aşağıdaki sözleşmeyle ya da gözlemci kipinde `recordAmazonPurchase` ile gönderir.
Kurulum, sınırlar ve bildirimler: `docs/amazon-appstore.md`.

`POST /sdk/v1/purchases` gövdesi (3.2 ile aynı uç, aynı `mpk_` anahtarı ve `Idempotency-Key` kuralı):

```json
{ "appUserId": "user_42", "store": "amazon", "receiptId": "<Receipt.getReceiptId()>", "amazonUserId": "<UserData.getUserId()>" }
```

| Alan | Kural |
|---|---|
| `receiptId` | Zorunlu, en çok 512 karakter. `PurchaseResponse` ya da `PurchaseUpdatesResponse` içindeki fiş kimliği. |
| `amazonUserId` | Zorunlu, en çok 256 karakter. Aynı yanıttaki Amazon kullanıcı kimliği; fiş yalnız bu kimlikle okunur. |
| `priceMicros`, `currency` | İsteğe bağlı, birlikte. Amazon fişinde fiyat yoktur; gönderilmezse satış gelir raporuna tutarsız girer. Yenilemelerde bu fiyat kullanılır. |
| `presentedOfferingId` | İsteğe bağlı, 3.2 ile aynı. |

- Çağrı satın alma sonrasında ve "Satın alımları geri yükle" işleminde `getPurchaseUpdates` ile dönen her fiş için yapılır. Aynı
  fiş yeniden gönderildiğinde yeni kayıt oluşmaz. `notifyFulfillment` yalnız `200` yanıtından sonra çağrılır; bunu SDK, satın almayı uygulama yapıyorsa uygulama yapar.
- Yanıt 3.1 biçimindedir; hakta ve abonelikte `"store": "amazon"` görünür. Aboneliğin `productId` değeri Amazon'un dönem SKU'sudur
  (`termSku`), tek seferlik üründe ürün SKU'sudur. `managementUrl` Amazon aboneliğinde `null` olur.
- Fiş Amazon'un Receipt Verification Service'i ile doğrulanır. Sandbox uygulamasında önce RVS Cloud Sandbox (App Tester fişleri),
  bulunamazsa canlı uç (Live App Testing) sorulur. Canlı uygulama Cloud Sandbox fişini kabul etmez.

| Durum | `code` | Anlamı |
|---|---|---|
| `409` | `store_not_configured` | Uygulamaya Amazon paylaşılan anahtarı girilmemiş. |
| `422` | `validation_failed` | `receiptId` ya da `amazonUserId` eksik ya da uzun. |
| `422` | `store_verification_failed` | Amazon fişi ya da kullanıcı kimliğini kabul etmedi. Yeniden denemeyin. |
| `503` | `store_unavailable` | Amazon'a ulaşılamadı ya da istek sınırı aşıldı. Fişi saklayıp sonra yeniden gönderin. |

`GET /sdk/v1/offerings` paketinde Amazon ürünü varsa `platformProductIds.amazon` ve `products.amazon` (`{ "productId" }`) gelir;
yoksa bu alanlar yazılmaz.

### 3.13 Karşılama akışları (onboarding)

Konsolda kurulan ve onayla yayımlanan çok ekranlı akışlar. Belge biçimi: `contracts/flow-v1.json`, örnek:
`contracts/examples/flow-v1.example.json`.

#### 3.13.1 `GET /sdk/v1/flows/{flowId}`

Uygulamanın ortamında yayında olan sürümü döndürür. `flowId` konsoldaki kalıcı kimliktir (`^[a-z][a-z0-9-]{1,62}$`).

```json
{ "flow": { "id": "onboarding", "version": 3, "document": { "schemaVersion": 1, "screens": [] } } }
```

- Sandbox uygulamaları sandbox'ta yayındaki sürümü (yoksa canlıdakini), production uygulamaları yalnız canlı sürümü alır.
- Akış yoksa, arşivdeyse ya da bu ortamda yayında değilse `404 flow_not_found`; kimlik biçimi geçersizse `422 validation_failed`.
- Yanıt 3.7'deki gibi imzalıdır.

#### 3.13.2 Olaylar

`POST /sdk/v1/events` (3.6) ile aynı uç, kuyruk, idempotency ve hız sınırı kullanılır; aynı istekte paywall olaylarıyla birlikte gelebilir.

```json
{
  "id": "0b7f4d1e-6a3c-4e1b-9d2a-1f0c8e5b7a21", "type": "flow_answer", "appUserId": "user_42",
  "occurredAt": "2026-12-14T09:30:00Z", "flowId": "onboarding", "flowVersion": 3,
  "sessionId": "5a0d2c1e-7b3f-4c1a-8e2d-0c9b8a7f6e5d", "sequence": 3,
  "screenId": "goal", "questionId": "goal", "optionIds": ["work"], "locale": "tr-TR"
}
```

| Tür | Ne zaman | Ek zorunlu alan |
|---|---|---|
| `flow_viewed` | Akış ekranda açıldı (gösterim başına bir kez) | – |
| `flow_screen_viewed` | Bir ekran göründü (geri dönüş dahil) | `screenId` |
| `flow_answer` | Kullanıcı yanıtladığı ekrandan ilerledi; soru başına bir olay | `screenId`, `questionId`, `optionIds` (0–10) |
| `flow_completed` | Akış tamamlandı | `screenId` (son ekran) |
| `flow_dismissed` | Akış tamamlanmadan kapatıldı | `screenId` (kapatılan ekran) |

- Hepsinde `flowId`, `flowVersion`, `sessionId` (gösterim başına istemcinin ürettiği UUID v4) ve `sequence` (0'dan başlar, gösterim
  içinde her olayda artar) zorunludur; `offeringId` gönderilmez.
- **Öznitelik:** soru `attributeKey` tanımlıyorsa sunucu yanıtı o abone özniteliğine yazar: seçenek kimliği, çoklu seçimde belge sırasıyla
  virgülle birleştirilmiş kimlikler; boş `optionIds` özniteliği siler. Anahtar yayımlanan belgeden okunur, SDK ayrıca
  `setAttributes` çağırmaz. Geç gelen eski yanıt yenisini ezmez; abone öznitelik sınırındaysa yazım atlanır.

### 3.14 Müşteri merkezi: iptal ve iade akışı (1.4.0)

Konsolda açılan akış, hazır Customer Center ekranında (7.2) "Aboneliği iptal et" ve "İade iste" eylemlerini gösterir: isteğe
bağlı neden anketi → nedene göre bir kalma teklifi → mağazanın kendi iptal ya da iade ekranı. Kullanıcı her adımda anketi ya da
teklifi geçip doğrudan mağazaya gidebilir. Yanıtlar 3.7'deki gibi imzalıdır.

#### 3.14.1 `GET /sdk/v1/customer-center`

Sorgu: `appUserId` (zorunlu), akışın konusu olan satın alım `store` ve `productId`, `locale` (BCP 47) ve `sessionId` (ekran
gösterimi başına istemcinin ürettiği UUID). Biçimi geçersiz değer `422 validation_failed` döner.

```json
{
  "version": 4,
  "cancel": {
    "survey": true, "title": null, "defaultOfferId": null,
    "reasons": [
      { "id": "too_expensive", "title": null, "freeText": false, "offerId": "indirim" },
      { "id": "other", "title": null, "freeText": true, "offerId": null }
    ]
  },
  "refund": null,
  "offers": [
    { "id": "indirim", "type": "promotional", "title": "Size özel fiyat", "message": null, "buttonTitle": null,
      "productId": "com.acme.premium.annual", "offerIdentifier": "kal50", "entitlementId": null, "duration": null, "url": null }
  ],
  "support": { "email": "destek@acme.com", "url": null }
}
```

- `cancel` ya da `refund` `null` ise akış kapalıdır; SDK o eylemi göstermez, ekranın geri kalanı değişmez (iOS yerel ekranındaki
  Apple iade isteği akış kapalıyken de vardır; doğrudan Apple'ın ekranını açar).
- `survey: false` ise anket atlanır ve (varsa) `defaultOfferId` gösterilir. `reasons` gösterim sırasındadır.
- Metinler istenen dilde çözülmüştür. `null` metinde SDK'nın hazır metni kullanılır; hazır metinler SDK'ların bütün dillerinde
  vardır. Hazır neden kimlikleri: iptalde `too_expensive`, `not_using`, `missing_features`, `technical_issues`,
  `found_alternative`, `temporary`, `other`; iadede `accidental_purchase`, `not_as_expected`, `technical_issues`,
  `forgot_to_cancel`, `other`. Konsol başka kimlik ekleyebilir; onların başlığı doludur.
- `offers` yalnız bu aboneye uyan teklifleri taşır: uygunluğu ve "N günde en çok bir teklif" sınırını sunucu denetler. `offerId`
  `null` ise o nedende teklif yoktur.

| `type` | Uygulanışı | Kullanılan alanlar |
|---|---|---|
| `promotional` | Apple promosyon teklifi; imza 3.8.2'den alınır | `productId`, `offerIdentifier` |
| `win_back` | Apple win-back teklifi (iOS 18+). Yalnız süresi dolmuş abone uygundur | `productId`, `offerIdentifier` |
| `google_offer` | Google Play teklifi | `productId` (`ürün:temelPlan` olabilir), `offerIdentifier` |
| `switch_plan` | Aynı mağazada başka plan; Play'de var olan abonelik değiştirilir | `productId` |
| `pause` | Google Play'in o aboneliğe ait ekranı açılır; duraklatma orada yapılır | `url` |
| `support` | Destek e-postası ya da sayfası (`support`) | – |
| `message` | Yalnız ileti; düğmesi yoktur | `message` |
| `promotional_access` | İade yerine süreli erişim (3.14.2); yalnız iade akışında | `entitlementId`, `duration` |

SDK tanımadığı türü, zorunlu alanı eksik olanı ve o cihazda uygulanamayanı (ör. iOS'ta `google_offer`, web'de mağaza satın
alması) göstermeden atlar ve mağazaya geçer; atlanan teklif için olay gönderilmez.

#### 3.14.2 `POST /sdk/v1/customer-center/promotional-access`

```json
{ "appUserId": "user_42", "sessionId": "5a0d2c1e-7b3f-4c1a-8e2d-0c9b8a7f6e5d", "offerId": "erisim",
  "store": "apple", "productId": "com.acme.premium.annual" }
```

Yanıt `200`: `{ "entitlementId": "premium", "duration": "weekly", "expiresAt": "2026-12-21T09:30:00Z" }`. Hak ve süre konsoldaki
ayardan okunur; istemci belirleyemez. Aynı `sessionId` ile tekrar edilen istek yeni hak vermez, ilk sonucu döndürür. Abone uygun
değilse ya da sınır dolduysa `403 offer_not_eligible`. SDK başarıdan sonra abone bilgisini yeniler.

#### 3.14.3 Olaylar

`POST /sdk/v1/events` (3.6) ile aynı uç, kuyruk, idempotency ve hız sınırı kullanılır.

```json
{ "id": "0b7f…", "type": "cancel_survey_answered", "appUserId": "user_42", "occurredAt": "2026-12-14T09:30:00Z",
  "sessionId": "5a0d2c1e-7b3f-4c1a-8e2d-0c9b8a7f6e5d", "store": "apple", "productId": "com.acme.premium.annual",
  "reasonId": "other", "comment": "Uygulama açılmıyor", "locale": "tr-TR" }
```

| Tür (`cancel_` ya da `refund_` ön ekiyle) | Ne zaman | Ek zorunlu alan |
|---|---|---|
| `flow_started` | Akış açıldı | – |
| `survey_answered` | Kullanıcı neden seçti | `reasonId` |
| `offer_shown` | Teklif ekranda göründü | `offerId` |
| `offer_accepted` | Kullanıcı teklifi kullanmak istedi | `offerId` |
| `offer_declined` | Teklif kullanılmadan geçildi | `offerId` |
| `flow_continued` | Mağazanın ekranına geçildi | – |

- `sessionId` zorunludur. `store`, `productId`, `locale` isteğe bağlıdır. `reasonId` seçildikten sonraki olaylarda da gönderilir.
- `comment` yalnız `survey_answered` türünde gönderilir (isteğe bağlı, en çok 500 karakter). Webhook'lara ve entegrasyonlara
  gitmez; yalnız konsolda görünür.
- `offer_accepted` kullanıcının beyanıdır ve gelir sayılmaz. Sunucu kabulü mağazadan doğrulanmış işlemle eşleştirir: aynı
  teklif kimliği, plan değişikliğinde hedef plan, duraklatmada Google'ın bildirdiği duraklatma. Eşleşince
  `customer_center.offer_purchased` webhook'u (5.1) gönderilir.
- Özel arayüz kuran web uygulamaları `@monaryo/sdk`'daki `getCustomerCenterConfig`, `trackCustomerCenterEvent`,
  `claimCustomerCenterAccess` ve `CustomerCenterFlowSession`'ı kullanabilir.

### 3.15 Apple Ads kaynağı (AdServices)

İndirmenin hangi Apple Ads kampanyasından geldiğini abonenin özniteliklerine yazar. Uygulama açıkça çağırır; SDK kendiliğinden jeton
toplamaz.

#### 3.15.1 `POST /sdk/v1/subscribers/{appUserId}/apple-ads-attribution`

```json
{ "token": "<AAAttribution.attributionToken() değeri>" }
```

| Yanıt | Gövde | Anlamı |
|---|---|---|
| `202` | `{ "status": "pending" }` | Jeton kuyruğa alındı; sunucu kaydı Apple'dan okuyacak. |
| `200` | `{ "status": "attributed" }` ya da `"not_attributed"` | Sonuç zaten biliniyor. Apple'a yeniden sorulmaz. |
| `422` | `validation_failed`, `fields.token: invalid` | Jeton biçimi geçersiz. |
| `409` | `secrets_not_configured` | Sunucuda şifreleme anahtarı yok; jeton saklanamaz. |

- Herkese açık anahtarla abone yoksa oluşturulur. Kullanıcı sonradan giriş yaparsa (`identify`) istek ve sonuç yeni kimliğe taşınır.
- Sunucu kaydı Apple'ın belgelenmiş ucundan okur (`POST https://api-adservices.apple.com/api/v1/`, `text/plain`). Apple kaydı henüz
  hazır değilse `404` döner: 5 saniye arayla en çok 3 kez denenir. Ağ hatası, `429` ve `5xx` artan aralıkla, jetonun 24 saatlik ömrü
  bitene kadar yinelenir. Sonuç alınamazsa hiçbir öznitelik yazılmaz; uygulama yeni jetonla yeniden çağırabilir.
- Jeton şifreli saklanır, hiçbir günlüğe ya da yanıta yazılmaz ve istek sonuçlanınca silinir.

#### 3.15.2 Yazılan öznitelikler

| Öznitelik | Apple alanı |
|---|---|
| `$appleAdsAttribution` | `attribution` (`true` / `false`) |
| `$appleAdsOrgId`, `$appleAdsCampaignId`, `$appleAdsAdGroupId`, `$appleAdsKeywordId`, `$appleAdsAdId` | `orgId`, `campaignId`, `adGroupId`, `keywordId`, `adId` |
| `$appleAdsConversionType` | `conversionType` (`Download`, `Redownload`) |
| `$appleAdsClaimType` | `claimType` (`Click`, `Impression`) |
| `$appleAdsCountry` | `countryOrRegion` |
| `$appleAdsPlacement` | `supplyPlacement` |
| `$appleAdsInteractionDate` | `clickDate` ya da `impressionDate`; Apple yalnız kullanıcı izleme izni verdiyse gönderir |

- Apple'ın göndermediği alan yazılmaz. `$appleAdsAttribution` `false` ise öteki alanlar yoktur. Apple, reklam grubunda yaş ya da cinsiyet
  hedeflemesi varsa reklamdan gelen indirme için de `false` döndürebilir.
- İndirme reklamdan geldiyse ve abonede `campaign`/`mediaSource` (ya da `$` ile başlayanları) yoksa `$mediaSource` = `apple_ads` ve
  `$campaign` = kampanya kimliği de yazılır. Grafiklerdeki kaynak ve kampanya kırılımı (4.6) bunları okur.
- Hepsi kitle koşullarında kullanılabilir. Kişisel veri sayılmadıkları için açık metin saklanır; abone silinince silinirler (4.4).
- Yalnız **kimlikler** gelir. Apple Ads hesabı konsolda bağlanınca (Reklam Getirisi) kampanya adları ve harcama da okunur; reklam grubu ve
  anahtar kelime adları okunmaz.
- Geliştirici modundaki cihazda Apple örnek bir kayıt döndürür; gerçek kampanya sayılmaz.

SDK yöntemi: `collectAppleAdsAttribution()` (Unity `CollectAppleAdsAttributionAsync`). iOS 14.3+, macOS 11.1+. ATT izni gerekmez.
Sonuç `pending`, `attributed`, `not_attributed` ya da `unknown`'dur. Jeton alınamazsa `apple_ads_unavailable`, Apple dışı platformda
`unsupported_platform` döner. Kotlin (Android) ve TypeScript SDK'larında yöntem yoktur: AdServices yalnız Apple cihazlarındadır.

### 3.16 Web satın almasını kullanıcıya bağlama

Konsoldaki satın alma bağlantısından kimliksiz ödeyen alıcı, ödeme sonuç sayfasında tek kullanımlık bir kod görür. Sayfadaki düğme
uygulamayı, sonuna `monaryo_code=<kod>` eklenmiş adresle açar. Uygulama kodu gönderir; satın alma geçerli kullanıcıya bağlanır.

```http
POST /sdk/v1/web-redemptions
Authorization: Bearer mpk_…

{ "appUserId": "user_42", "code": "ABCD-EFGH-JKMN-PQRS" }
```

Yanıt `200 { "subscriber": …3.1… }`; öteki `/sdk/v1` yanıtları gibi imzalanır (3.7).

- Kod 16 karakterdir (80 bit rastgele), 60 dakika geçerlidir. Büyük küçük harf, boşluk ve tire fark etmez; `O` → `0`, `I` ve `L` → `1` okunur.
- Satın alma yalnız bir kullanıcıya bağlanır. Aynı kullanıcıyla tekrar `200` döner; yanıtı kaybolan istek aynı kodla güvenle yinelenir.
- Bağlama, anonim aboneyi hedef kullanıcıyla 3.3'teki kurallarla birleştirir: haklar, işlemler ve sonraki yenilemeler hedefe geçer.
- Hatalar: `404 redemption_code_invalid`, `409 redemption_code_expired`, `409 redemption_code_used`, `422 validation_failed`. Denemeler anahtar
  ve IP adresi başına sınırlıdır (`429 rate_limited`). Açık anahtarla `checkoutId` gönderilemez.

SDK yöntemi: `redeemWebPurchase(codeOrUrl)` (Unity `RedeemWebPurchaseAsync`). Kodu ya da uygulamayı açan adresin tamamını alır; adreste
`monaryo_code` yoksa ya da değer boşsa istek göndermeden `validation_failed` (`fields.code` = `required`) verir. Ağ hatası, `429` ve `5xx`
yeniden denenir. Sonuç önbelleğe yazılır ve dinleyicilere iletilir. Bütün SDK'larda vardır.

## 4. Gizli anahtar uçları (yalnız sunucu)

- `GET /sdk/v1/subscribers/{appUserId}`: gizli anahtarla da çağrılabilir. Bu çağrı aboneyi oluşturmaz; abone yoksa `404 subscriber_not_found` döner.

### 4.1 Yönetim REST API v1 (`/server/v1`, yalnız `msk_`)

Herkese açık anahtarla çağrılırsa `403 public_key_not_allowed` döner. Hız sınırı gizli anahtar başına saniyede 10 istek (anlık 30); aşımda `429 rate_limited`.
Tüm yazma işlemleri denetim kaydına `api_key:<anahtar kimliği>` aktörüyle düşer.

| Yöntem ve yol | Açıklama |
|---|---|
| `GET /server/v1/subscribers/{appUserId}` | `{ "subscriber": …3.1…, "attributes": {…}, "promotionals": […], "transactions": […] }` |
| `DELETE /server/v1/subscribers/{appUserId}` | KVKK/GDPR silme (bkz. 4.4). Yanıt `200 { "deleted": true, "erasureRef": "<sha256>" }` |
| `POST /server/v1/subscribers/{appUserId}/attributes` | 3.5 ile aynı gövde ve yanıt |
| `POST /server/v1/subscribers/{appUserId}/entitlements/{entitlementId}/promotional` | Promosyonel hak verir (4.2) |
| `POST /server/v1/subscribers/{appUserId}/entitlements/{entitlementId}/revoke_promotionals` | Hakkın etkin promosyonlarını geri alır. Yanıt `200 { "revoked": n, "subscriber": … }` |
| `POST /server/v1/subscribers/{appUserId}/transactions/{transactionId}/refund` | Google Play ya da web ödemesi iadesi + erişimi geri alma (4.3) |
| `POST /server/v1/subscribers/{appUserId}/transactions/{transactionId}/cancel` | Google Play ya da web aboneliğinin otomatik yenilemesini kapatır; erişim dönem sonuna kadar sürer |
| `POST /server/v1/subscribers/{appUserId}/transactions/{transactionId}/extend` | Gövde `{ "days": 1–365 }`; Google aboneliğinin bitişini öteler |
| `GET /server/v1/offerings` | 3.4 ile aynı yanıt |
| `GET /server/v1/subscribers/{appUserId}/wallet` | 3.10.1 ile aynı yanıt |
| `GET /server/v1/subscribers/{appUserId}/wallet/transactions` | 3.10.3 ile aynı sorgu ve yanıt |
| `POST /server/v1/subscribers/{appUserId}/wallet/spend` | 3.10.2 ile aynı; `clientSpend` kısıtı uygulanmaz |
| `POST /server/v1/subscribers/{appUserId}/wallet/grant` | Cüzdana sanal para ekler (4.5) |
| `POST /server/v1/subscribers/{appUserId}/wallet/revoke` | Cüzdandan sanal para geri alır (4.5) |
| `POST /server/v1/web-links/{linkId}/urls` | Kimlikli satın alma bağlantısı için kullanıcıya özel adres üretir (4.7) |
| `POST /server/v1/web-redemptions` | Anonim web satın almasını kullanıcıya bağlar (4.7) |
| `POST /server/v1/usage-events` | Özel kullanım (ölçüm) olaylarını kaydeder (4.8) |

`transactionId`, `transactions[].id` alanındaki Monaryo işlem kimliğidir (uuid).
`transactions[]` öğesi: `id`, `store`, `environment`, `productId`, `productType`, `transactionId`, `originalTransactionId`, `status`, `purchasedAt`, `expiresAt`, `revokedAt`, `willRenew`, `priceMicros`, `currency`.
1.4 ile mağazanın bildirdiği ayrıntılar da gelir (bilinmiyorsa `null`): `country`, `cancelReason`, `cancelSurveyReason`, `offerId`, `offerType`, `basePlanId`, `nextProductId`, `priceChange` (`status`, `priceMicros`, `currency`, `effectiveAt`), `pausedUntil`; değerler bölüm 5'teki `data.transaction` ile aynıdır.

### 4.2 Promosyonel haklar

Gövde: `{ "duration": "monthly" }` ya da `{ "expiresAt": "2027-01-31T00:00:00Z" }`, isteğe bağlı `"reason"` (en çok 200 karakter).
- `duration`: `daily`, `three_day`, `weekly`, `monthly`, `two_month`, `three_month`, `six_month`, `yearly`, `lifetime`.
- Promosyon 3.1 yanıtında ilgili hakta `"store": "promotional"`, `"productId": "promotional_<duration>"`, `"periodType": "normal"`, `"willRenew": false` olarak görünür; ömür boyu promosyonda `expiresAt: null`.
- Uygulamanın onay eşiğini (varsayılan 365 gün) aşan süreler ve `lifetime`, dört göz onayına gider: yanıt `202 { "status": "pending_approval", "approvalRef": "apr_…" }`. Onaylanınca hak verilir ve `subscriber.promotional_grant` olayı üretilir.
- Eşik altındaki istek hemen uygulanır: yanıt `201 { "promotional": {…}, "subscriber": … }`.
- `promotionals[]` öğesi: `id`, `entitlement`, `duration`, `startsAt`, `expiresAt`, `revokedAt`, `reason`, `grantedBy`.

### 4.3 İade, iptal, uzatma

- Google Play işlemleri (üçü de) ve web ödemeleri (`refund`, `cancel`; web aboneliğinde `extend` `409 store_action_unsupported` alır). Apple işlemlerinde yalnız `extend` desteklenir (1.4; App Store Server API "Extend a Subscription Renewal Date": istek başına en çok 90 gün, daha fazlası `422 validation_failed`; Apple'ın yılda iki uzatma sınırı `422 store_action_failed` + `detailCode: apple_extension_limit`, uygun olmayan ya da kuruluşun atadığı abonelik `apple_extension_ineligible`, Apple'a göre etkin olmayan abonelik `409 subscription_not_active` + `not_active_subscription`, anahtar bağlı değilse `409 store_not_configured`). Apple'da `refund` ve `cancel` `409 store_action_unsupported` döner: Apple iade ve iptali geliştiriciye açmaz; kullanıcı iadeyi `reportaproblem.apple.com` ya da StoreKit `beginRefundRequest` ile ister, iptali App Store aboneliklerinden yapar. Sonuç App Store bildirimiyle Monaryo'ya gelir. Amazon işlemleri de `409 store_action_unsupported` döner: Amazon bu işlemler için API sunmaz.
- `refund`: Google `orders.refund?revoke=true`. Fiyatı uygulamanın iade onay eşiğine (varsayılan 100 birim = `100000000` mikro) eşit ya da büyük işlemler dört göz onayına gider (`202`).
  Web ödemesinde sağlayıcının iadesi yapılır ve aynı eşik uygulanır; tutar uygulamanın para birimine çevrilemiyorsa iade her zaman onay ister.
  Paddle iadeyi kendi onayına alırsa yanıt `202 { "status": "pending_provider" }` olur; erişim Paddle onaylayınca kapanır.
- Sonuç mağazadan yeniden okunup kaydedilir, yanıt `200 { "subscriber": … }` ve olay (`subscriber.refund`, `subscriber.cancellation`, `subscriber.subscription_extended`) üretilir.
- Mağazanın yanıtı alınamazsa yanıt `202 { "status": "processing" }` olur: işlem kaydı açık kalır, sonuç arka planda mağazadan doğrulanır ve aynı işlem için ikinci istek `409 store_action_in_progress` alır. İade yapılıp aboneliğin yenilemesi henüz kapatılamadıysa `202 { "status": "pending_cancellation" }` döner.
- `promotional`, `refund`, `cancel` ve `extend` isteğe bağlı `Idempotency-Key` başlığını (en çok 200 yazdırılabilir ASCII karakter, 24 saat geçerli) kabul eder. Aynı anahtar ve aynı gövde ilk sonucu döndürür (`Idempotent-Replayed: true`), mağazaya ikinci istek gitmez; aynı anahtar farklı istekle `409 idempotency_key_reused` alır. Hata dönen istek aynı anahtarla yeniden denenebilir.
- Hata yanıtındaki `detailCode`, `detail` metninin makine kodudur (ör. `store_unreachable`, `already_refunded`).

### 4.4 KVKK/GDPR silme

- Öznitelikler (Apple Ads kaynağı dahil), bekleyen Apple Ads jetonu, takma adlar ve idempotency kayıtları silinir; abone kaydı `$deleted:<rastgele>` kimliğiyle anonimleşir; giden kutusundaki olay yüklerindeki kimlik de anonimleşir.
- Finansal işlem kayıtları (mağaza işlemleri, fiyat, tarih) yasal saklama için silinmez; artık kişiye bağlanamaz.
- Silme kanıtı denetim kaydına `purchases.subscriber.erased` olarak düşer; `erasureRef` eski kimliğin kiracıya tuzlanmış SHA-256 özetidir (kimliği saklamadan sonradan doğrulama sağlar).

### 4.5 Cüzdana ekleme ve geri alma

```http
POST /server/v1/subscribers/user_42/wallet/grant
Authorization: Bearer msk_…
Idempotency-Key: season-3-reward-user_42

{ "currency": "gems", "amount": 200, "reference": "season_3", "note": "Sezon sonu ödülü" }
```

```json
{ "appUserId": "user_42",
  "transaction": { "id": "71be…", "currency": "gems", "amount": 200, "reason": "grant", "balanceAfter": 500,
    "reference": "season_3", "createdAt": "2026-12-12T10:00:00Z" },
  "balance": { "currency": "gems", "balance": 500 } }
```

- Gövde, `Idempotency-Key` ve tekrar kuralları 3.10.2 ile aynıdır. `note` (en çok 500 karakter) yalnız konsolda görünür,
  yanıtlarda dönmez; `spend` gövdesinde kabul edilmez.
- `revoke` gövdesi isteğe bağlı `reason` alır: `adjustment` (varsayılan) ya da `expire`. Bakiyeden fazlası geri alınamaz:
  `409 insufficient_balance`.
- Abone yoksa `404 subscriber_not_found`. İki işlem de denetim kaydına düşer.

### 4.6 Göstergeler (`/sdk/v1/metrics`, yalnız `msk_`)

Anahtarın uygulamasına ait gelir ve abonelik göstergelerini okur. Anahtar yoksa, geçersizse ya da herkese açıksa
`401 invalid_api_key` döner. Yanıtlar imzalanmaz.

| Yöntem ve yol | Açıklama |
|---|---|
| `GET /sdk/v1/metrics` | Gösterge tanımları: `metrics[]` (`id`, `unit`, `kind`, `formula`, `proofSource`), `intervals`, `filters`, `breakdowns`, `currency`, `asOf` |
| `GET /sdk/v1/metrics/{metric}` | Zaman serisi: `value`, `points[]` (`date`, `value`), `breakdown[]` (`key`, `value`, `points`, `previous`), `comparison` (`from`, `to`, `value`), `unconverted[]` |
| `GET /sdk/v1/metrics/{metric}/proof` | Göstergenin bir gününü oluşturan işlemler: `metricValue`, `total`, `amounts[]`, `transactions[]` |
| `GET /sdk/v1/metrics/cohorts` | İlk ücretli satın alma ayına göre kohortlar: `cohorts[]` (`cohort`, `size`, `retention`, `ltv`, `netLtv`), `unconverted[]` |

Sorgu parametreleri:

- Ortak (liste dışındaki uçlar): `store` (`apple`, `google`, `amazon`, `stripe`, `paddle`, `iyzico`), `product`, `environment` (`production` varsayılan, `sandbox`, `all`).
  `application` gerekmez; anahtarın uygulamasından farklı bir değer `422 validation_failed` döndürür
  (`fields.application`: `outside_key_scope`).
- Boyut süzgeçleri (liste dışındaki uçlar; hepsi birlikte uygulanır): `country` (mağaza ülkesi, ISO 3166-1 alpha-2), `offerType`, `offerId`,
  `offering` (gösterilen teklif grubu), `duration` (`weekly`, `monthly`, `two_month`, `three_month`, `six_month`, `yearly`), `paywall`,
  `placement`, `campaign`, `mediaSource`, `period` (zincirdeki ücretli dönem sırası: `1` … `12`, `13+`; deneme: `trial`).
  `$unknown` mağazanın ya da SDK'nın bildirmediği işlemleri, `$none` o özelliği bulunmayanları seçer. Tanımlar:
  [docs/metrics.md](../docs/metrics.md).
- Seri: `interval` (`day` varsayılan, `week`, `month`), `from` ve `to` (`YYYY-MM-DD`; varsayılan son 30 gün) ya da `from` yerine
  `days`, `breakdown` (`store`, `product`, `application`, `currency` ya da bir boyut adı), `compare=previous` (hemen önceki eşit uzunluktaki
  dönemin değerini `comparison` ve `breakdown[].previous` içinde verir). Aralık en çok 1098 gündür. Boyut kırılımında en büyük 50 değer
  ayrı gelir, kalanlar `$other` altında toplanır.
- Kanıt: `date` (zorunlu, `YYYY-MM-DD`), `limit` (1–500, varsayılan 100), `offset`.
- Kohort: `from` ve `to` (`YYYY-MM`; varsayılan son 12 ay, en çok 36 ay), `periods` (1–36, varsayılan 12).

Hatalar: gösterge yoksa `404 metric_not_found`. Türü `cohort` olan gösterge (`ltv`) seri ya da kanıt ucuyla istenirse
`422 use_cohorts_endpoint`. Geçersiz parametrede `422 validation_failed`. Raporlama para birimine çevrilemeyen tutarlar toplamlara
girmez, `unconverted` içinde kendi para birimiyle gelir. Komisyonunu sağlayıcının bildirmediği web ödemeleri net gelire girmez;
seri yanıtında `unmeasured[]` (`currency`, `amount`) içinde ayrıca gelir.

### 4.7 Web satın alma bağlantısı ve kullanma kodu

`POST /server/v1/web-links/{linkId}/urls`, kimlikli bağlantının kullanıcıya özel, süreli adresini üretir:

```json
{ "appUserId": "user_42", "expiresInSeconds": 86400 }
```

Yanıt `201 { "url": "https://api.monaryo.com/pay/l/lnk_…?u=…", "expiresAt": "2026-12-15T10:00:00Z" }`. `expiresInSeconds` isteğe bağlıdır: 300 ile
2.592.000 (30 gün) arası, varsayılan 24 saat. Kullanıcı kimliği adreste şifrelidir, değiştirilemez ve yalnız bu bağlantıda geçerlidir. Adresi
yalnız kendi oturumunuzla doğruladığınız kullanıcıya verin. Bağlantı yoksa `404 web_link_not_found`, anonim kipteyse `409 web_link_anonymous`.

`POST /server/v1/web-redemptions`, anonim satın almayı sunucudan bağlar. Gövde `appUserId` ile birlikte `code` ya da `checkoutId` taşır (yalnız biri):

```json
{ "appUserId": "user_42", "checkoutId": "chk_7Qm2…" }
```

Yanıt ve kurallar 3.16 ile aynıdır. `checkoutId`, kodunu kaybeden alıcıya destek içindir; alıcının kimliğini önce siz doğrularsınız. Oturum yoksa
ya da anonim değilse `404 checkout_not_found`, ödeme bitmediyse `409 checkout_not_completed` döner.

### 4.8 Özel kullanım (ölçüm) olayları

`POST /server/v1/usage-events` kendi kullanım bazlı faturalamanız için ölçtüğünüz olayları kaydeder (yalnız `msk_`; açık anahtarla
`403 public_key_not_allowed`). Satın alma, yenileme ve hak olayları bu sayıma girmez.

```json
{ "events": [ { "id": "evt_01", "meter": "api.calls", "appUserId": "user_42", "quantity": 3, "occurredAt": "2026-12-18T09:30:00Z" } ] }
```

- `id`: uygulama içinde tekil olay kimliği (`[A-Za-z0-9._:-]`, en çok 128). Aynı olay yeniden gönderilirse ikinci kez sayılmaz.
- `meter`: küçük harfle başlayan ölçüm adı (`[a-z][a-z0-9_.-]`, en çok 63). `appUserId` isteğe bağlıdır.
- `quantity`: 1–1.000.000.000, varsayılan 1. `occurredAt`: en çok 35 gün geçmiş, en çok 10 dakika ileri; varsayılan alındığı an.
- Tek istekte en çok 1000 olay. Yanıt: `{ "accepted": 1, "duplicates": 0 }`.

Planınıza dahil aylık olay sayısı olay adedine göre (miktardan bağımsız) ve olayın alındığı aya göre sayılır. Aşım ücreti yalnız
çalışma alanı Faturalama > Plan ekranında (ya da MCP `set_overage_approval` ile) onay verdiyse faturaya yansır; onay yoksa olaylar yine
kabul edilir, ücret çıkmaz ve kritik haklar bu nedenle kapatılmaz.

## 5. Monaryo'dan geliştiriciye webhook

Monaryo, abone durumu değiştiğinde geliştiricinin kayıtlı uç noktasına `POST` gönderir.

Başlıklar:
- `Content-Type: application/json`
- `Monaryo-Event-Id: evt_…`
- `Monaryo-Timestamp: <unix saniye>`
- `Monaryo-Signature: v1=<hex(HMAC-SHA256(secret, timestamp + "." + gövde))>`

Doğrulama kuralları:
- Alıcı, zaman damgası ±300 sn dışındaysa isteği reddeder.
- İmzayı sabit zamanlı karşılaştırır.
- Webhook gizli anahtarı `whsec_` ile başlar.

Gövde:

```json
{ "id": "evt_…", "type": "subscriber.updated", "createdAt": "2026-12-12T09:30:00Z", "appId": "<uuid>", "environment": "production",
  "data": { "appUserId": "user_42", "reason": "renewed", "store": "apple", "productId": "com.acme.premium.annual", "entitlements": { … 3.1 ile aynı … } } }
```

- `type` değerleri: `subscriber.updated`, `test` ve aşağıdaki ayrıntılı türler.
- `reason` değerleri: `initial_purchase`, `renewed`, `cancelled`, `uncancelled`, `billing_issue`, `expired`, `refunded`, `refund_reversed`, `revoked`, `product_change`, `transferred`, `alias`, `promotional_granted`, `promotional_revoked`, `extended`, `paused`, `price_change`, `product_change_scheduled`, `cancellation_scheduled`, `consent_rescinded`.
- `data.transaction` (mağaza işlemi olan olaylarda; 1.4): olaya yol açan işlemin özeti. Bilinmeyen alan gönderilmez.
  `{ "transactionId", "productId", "store", "productType", "periodType", "purchasedAt", "expiresAt",
  "priceMicros", "currency", "country", "offerId", "offerType", "basePlanId", "cancelReason", "cancelSurveyReason", "nextProductId",
  "priceChange": { "status", "priceMicros", "currency", "effectiveAt" }, "pausedUntil", "recoveredFromBillingIssue",
  "offerPeriod", "refundedMicros", "refundPercentage", "refundReason", "refundSource", "purchaseType", "commitment", "cancellationScheduled",
  "addOnProductIds" }`
  - `transactionId`: mağazanın işlem kimliği (Apple `transactionId`, Google sipariş numarası). Google satın alma jetonu
    hiçbir olaya yazılmaz.
  - `productType`: `subscription`, `consumable`, `non_consumable`. `periodType`: `normal`, `trial`, `intro`.
  - `country`: satın almanın yapıldığı mağaza ülkesi (ISO 3166-1 alpha-2).
  - `offerType`: `intro`, `promotional`, `offer_code`, `win_back`, `retention` (Apple) ya da `offer` (Google teklifleri). `offerPeriod`: teklifin
    süresi (Apple, ISO 8601, ör. `P1M`).
  - `cancelReason` (`cancelled` ve `expired` olaylarında): `customer` (kullanıcı kapattı), `billing_error` (ödeme alınamadı),
    `price_increase` (fiyat artışı kabul edilmedi), `product_unavailable`, `developer` (geliştirici ya da destek iptal etti),
    `replaced` (başka plana geçildi), `system`, `unknown`. Google'da kullanıcının iptal anketi yanıtı varsa
    `cancelSurveyReason`: `too_expensive`, `technical_issues`, `found_better_app`, `not_enough_usage`, `other`.
  - `nextProductId`: dönem sonunda geçilecek ürün (`product_change_scheduled`).
  - `priceChange.status`: `pending` (kullanıcının onayı bekleniyor ya da bildirildi), `accepted`, `applied`, `cancelled`.
  - `recoveredFromBillingIssue`: `renewed` olayında, yenileme bir ödeme sorunundan sonra gerçekleştiyse `true`.
  - `refundedMicros` (`refunded` olayında): iade edilen tutar. Apple'ın orantılı iadesinde `priceMicros` değerinden küçüktür ve oran
    `refundPercentage` alanında gelir (ör. `43.5`).
  - `refundReason`: `chargeback` (ters ibraz), `friendly_fraud`, `fraud`, `remorse`, `not_received`, `defective`, `accidental_purchase`,
    `unacknowledged` (Google), `app_issue` (Apple: uygulama sorunu), `other`. `refundSource` (Google): `customer`, `developer`, `store`.
  - `commitment`: taahhütlü plan. `plan`: `monthly` (Apple'ın 12 aylık taahhütlü aylık ödemesi) ya da `installments` (Google taksit);
    `endsAt` (yalnız Apple), `paymentNumber`, `totalPayments`, `remainingPayments`, `totalPriceMicros`, `currency`.
    `cancellationScheduled`: kullanıcı iptal istedi ama taahhüt sürüyor.
  - `purchaseType` (Google): `promo_code` ya da `rewarded_ad`. `addOnProductIds`: çok ürünlü Google aboneliğinde ana ürünün yanındaki
    ürünler; her ürünün hakkı açılır, tutar yalnız bir kez bildirilir.
- `data.attributes`: abonenin öznitelikleri (3.5), `{ "<anahtar>": "<değer>" }`. Öznitelik yoksa `{}`.
- Aktarımda ek alanlar: `data.transferredFrom` ve `data.transferredTo` (`appUserId` dizileri). Promosyonda `data.entitlementId` ve `data.expiresAt`.
- `environment`, olaya yol açan işlemin ortamıdır (üretim uygulamasındaki sandbox satın alması `sandbox`). İşlemsiz olaylarda uygulamanın ortamıdır.

### 5.1 Ayrıntılı olay türleri

`subscriber.updated` geriye uyum için her değişiklikte üretilmeye devam eder. Uç nokta ayrıca şu türlere abone olabilir; gövde aynı biçimdedir, yalnız `type` ve `id` farklıdır:

| type | reason |
|---|---|
| `subscriber.initial_purchase` | `initial_purchase` |
| `subscriber.renewal` | `renewed` |
| `subscriber.cancellation` | `cancelled` |
| `subscriber.uncancellation` | `uncancelled` |
| `subscriber.billing_issue` | `billing_issue` |
| `subscriber.expiration` | `expired` |
| `subscriber.product_change` | `product_change` |
| `subscriber.refund` | `refunded`, `revoked` |
| `subscriber.refund_reversed` | `refund_reversed` |
| `subscriber.transfer` | `transferred` |
| `subscriber.alias` | `alias` |
| `subscriber.promotional_grant` | `promotional_granted` |
| `subscriber.promotional_revoke` | `promotional_revoked` |
| `subscriber.subscription_extended` | `extended` |
| `subscriber.paused` | `paused` (Google: abonelik duraklatıldı; devam edince `renewed`) |
| `subscriber.price_change` | `price_change` (fiyat artışı bildirildi, kabul edildi, uygulandı ya da geri alındı) |
| `subscriber.product_change_scheduled` | `product_change_scheduled` (dönem sonunda geçilecek ürün değişti; hak hemen değişmez) |
| `subscriber.cancellation_scheduled` | `cancellation_scheduled` (taahhütlü planda iptal istendi; kalan ödemeler alınır, hak ve `willRenew` değişmez. Vazgeçilirse `uncancelled`, taahhüt bitince `cancelled` ya da `expired` gelir) |
| `subscriber.consent_rescinded` | `consent_rescinded` (Apple: ebeveyn, çocuğun uygulamayı kullanma iznini geri çekti. Hak kapanmaz; çocuğun erişimini ve verisini uygulama ele alır) |

Sıra kuralı (1.4): aynı bildirimde hem yenileme kapanmış hem süre bitmişse `expired` gönderilir (`cancelled` değil); ödeme
alınamadığı için biten abonelikte `data.transaction.cancelReason = billing_error` olur. Apple'ın yenileme tarihini uzatması
(`RENEWAL_EXTENDED`) `extended` nedeniyle bildirilir. Plan yükseltmede eski dönem için ayrı `expired`/`cancelled` olayı
gönderilmez; haber yeni dönemin `product_change` olayıdır.

İade ve erişim (1.4): `refunded` her zaman hakkın kapandığı anlamına gelmez; hak durumunu `data.entitlements` gösterir. Google'da erişim
kaldırılmadan yapılan iadede ve Apple'ın koltuk iadesinde abonelik sürer, yalnız gelir düşer. Aynı tutar sonradan erişim de kapanırsa
`revoked` nedeniyle, ikinci kez iade sayılmadan bildirilir. Aile paylaşımının ya da atanan koltuğun geri alınması `revoked` olur.
Monaryo'nun ilk kez iade edilmiş halde öğrendiği satın almada önce `initial_purchase`, ardından `refunded` (para iadesi yoksa `revoked`) gönderilir.

Bekleyen satın alma (1.4): ödemesi ya da onayı bekleyen satın alma (Google nakit ödeme, Apple "Satın Almak İçin Sor") hak açmaz ve olay
üretmez; abone ekranında bekleyen kayıt olarak görünür. Tamamlanınca `initial_purchase` gönderilir.

Süreli tek seferlik ürün (1.4): App Store yenilenmeyen aboneliği gibi ürünlerde mağaza bitiş bildirmez. Ürüne `accessPeriod`
(ör. `P30D`) verilirse hak satın almadan o kadar sonra kapanır, `expiresAt` dolu gelir ve bitişte `expired` olayı gönderilir.
Ürünün süresi uzatıldığı için yeniden açılan hak `extended` ile bildirilir. Aynı ürün yeniden alınırsa süre yeni satın alma
anından başlar; önceki dönemden kalan gün eklenmez.

#### Cüzdan olayları

| type | ne zaman |
|---|---|
| `wallet.credited` | Bakiye arttı (satın alma, açılış bakiyesi, sunucu ya da konsoldan ekleme) |
| `wallet.debited` | Bakiye azaldı (harcama, geri alma, süre dolumu, düzeltme) |
| `wallet.refunded` | Mağaza iadesi işlendi |

Yalnız bu türlere abone olan etkin bir uç nokta varsa üretilirler; varsayılan `eventTypes` bunları içermez. Zarf yukarıdaki
gövdeyle aynıdır, `data` farklıdır:

```json
{ "appUserId": "user_42", "currency": "gems", "amount": 100, "reason": "purchase", "balance": 350, "source": "store",
  "transactionId": "9d1a…", "store": "apple", "storeTransactionId": "2000000123456789" }
```

- `amount` işaretlidir; `balance` bu hareketten sonraki bakiyedir. `source`: `store`, `sdk`, `server`, `console`, `system`.
- `reference`, `store`, `storeTransactionId` yalnız varsa gelir.
- `wallet.refunded` ayrıca `shortfall` (geri alınamayan tutar) taşır. Bakiye zaten sıfırsa `amount` 0 olur ve
  `transactionId` gelmez.
- Anonim cüzdanın gerçek kimliğe taşınması olay üretmez.

#### Müşteri merkezi olayları (1.4)

| type | ne zaman |
|---|---|
| `customer_center.flow_started` | İptal ya da iade akışı açıldı |
| `customer_center.survey_answered` | Neden seçildi |
| `customer_center.offer_shown` | Kalma teklifi gösterildi |
| `customer_center.offer_accepted` | Kullanıcı teklifi kabul etti (beyan; satın alma değildir) |
| `customer_center.offer_declined` | Teklif geçildi |
| `customer_center.continued` | Mağazanın ekranına geçildi |
| `customer_center.offer_purchased` | Kabul edilen teklifin satın alındığı mağaza işlemiyle doğrulandı |

Varsayılan `eventTypes` bunları içermez. Zarf aynıdır, `data` farklıdır:

```json
{ "appUserId": "user_42", "occurredAt": "2026-12-14T09:30:00Z", "flow": "cancel", "sessionId": "5a0d2c1e-…",
  "reasonId": "too_expensive", "offerId": "indirim", "offerType": "promotional",
  "store": "apple", "productId": "com.acme.premium.annual", "transactionId": "9d1a…" }
```

- `reasonId`, `offerId`, `offerType`, `store`, `productId` yalnız varsa gelir; `hasComment` yalnız açıklama yazılan `survey_answered`
  olayında `true` gelir, `transactionId` yalnız `offer_purchased` olayındadır. Açıklamanın metni gönderilmez.

### 5.2 Uç noktalar

- Uygulama başına en çok 10 uç nokta. Her uç noktanın kendi `whsec_` sırrı, olay türü filtresi (`eventTypes`, boş bırakılamaz; varsayılan `["subscriber.updated"]`), ortam filtresi (`environments`: boş = ikisi de) ve etkin/pasif durumu vardır. `test` olayı filtreden bağımsız olarak yalnız istenen uca gönderilir.
- Aynı olay bir uca yeniden denemede yalnız başarısız olduysa tekrar gönderilir; `Monaryo-Event-Id` yeniden denemede ve elle yeniden göndermede (replay) aynı kalır, alıcı yinelenenleri bununla ayıklar.
- Olay kimliği türe göre kararlıdır: `subscriber.updated` ile `subscriber.renewal` aynı değişiklik için iki ayrı `id` taşır.
- Teslim geçmişi konsolda uç nokta başına tutulur; her teslim tek tek yeniden gönderilebilir. Yeniden gönderimde gövde, teslim anındaki güncel abone durumuyla yeniden kurulur.

## 6. Mağazadan Monaryo'ya bildirimler

Bu uçlar SDK'lar tarafından kullanılmaz; mağaza konsollarına girilecek adreslerdir. Biçimi bozuk gövde `400 invalid_body` döner.

- Apple App Store Server Notifications V2: `POST /stores/apple/{appId}/notifications`, gövde `{ "signedPayload": "<JWS>" }`.
- Apple Retention Messaging (gerçek zamanlı uç): `POST /stores/apple/{appId}/retention/{production|sandbox}`, gövde
  `{ "signedPayload": "<JWS>" }`. Adresi Apple'a konsol kaydeder; Apple'ın bu API için verdiği onay gerekir. Ayrıntı:
  `docs/customer-center.md`.
- Google Play Real-time Developer Notifications (Pub/Sub push): `POST /stores/google/{appId}/rtdn`. Kimlik doğrulama, Pub/Sub'ın OIDC jetonuyla yapılır:
  jeton Google'ca imzalanmış, hedef kitlesi bu adres ve e-postası mağaza kimlik bilgisiyle birlikte kaydedilen Pub/Sub servis
  hesabı olmalıdır (kayıtta zorunlu). Servis hesabı tanımlı olmayan eski kayıtlarda `VOIDED_PURCHASE` bildirimi uygulanmaz.
- Amazon Appstore Real-time Notifications: `POST /stores/amazon/{appId}/notifications`, gövde Amazon SNS iletisidir. SNS imzası
  (`SignatureVersion` 1 ve 2) `sns.<bölge>.amazonaws.com` adresinden alınan sertifikayla doğrulanır; satın alma durumu ileti
  içeriğinden değil RVS'den okunur.
- Web ödeme sağlayıcıları: `POST /stores/stripe/{appId}/notifications` (`Stripe-Signature`), `POST /stores/paddle/{appId}/notifications`
  (`Paddle-Signature`), `POST /stores/iyzico/{appId}/notifications` (`X-IYZ-SIGNATURE-V3`). İmzası ya da (Stripe, Paddle) zaman damgası
  geçersiz bildirim reddedilir. Stripe ve Paddle adresini Monaryo bağlantı sırasında kendisi kurabilir; iyzico adresi iş yeri
  panelinde elle girilir.

## 7. SDK genel API yüzeyi

Tüm platform SDK'ları aynı kavramları kendi dillerinin adlandırma kurallarıyla sunar.

- `configure(apiKey, appUserId?, baseUrl?)`:
  - `msk_` anahtarını reddeder.
  - `appUserId` verilmezse anonim kimlik kullanır.
  - `offlinePurchaseAccess?` (iOS, Android): sunucuya ulaşılamazken geçici hak (7.7).
- `getCustomerInfo()`:
  - `GET /sdk/v1/subscribers/{id}` çağrısını yapar.
  - Son başarılı yanıt cihazda önbelleğe alınır; ağ yoksa önbellekteki değer döner. Önbellek ömrü 5 dakikadır.
  - Önbellekteki kayıt üç günden eskiyse ve hakkın `expiresAt` zamanı cihaz saatine göre geçmişse hak etkin sayılmaz
    (1.4.0). Üç günden yeni kayıtta sunucunun son hesabı geçerlidir; kısa bağlantı kesintisi hakkı kapatmaz.
- `getOfferings()`:
  - `/offerings` yanıtını yerel mağaza ürünleriyle (StoreKit `Product`, Play `ProductDetails`) eşleştirir.
  - Paketleri yerel fiyatla döndürür. Mağazada bulunamayan paketler atlanır. Web ve masaüstünde fiyat `products.web` alanından gelir (3.11.1).
- `purchase(package)`:
  - Mağaza satın alma akışını başlatır.
  - Başarılı olursa `POST /sdk/v1/purchases` ile doğrular.
  - Apple'da `Transaction.finish()` çağrısını yalnız Monaryo `200` döndükten sonra yapar.
  - Kullanıcı iptal ederse ayrı bir "iptal edildi" sonucu/hatası döndürür.
  - Web ve masaüstünde ödeme oturumu açar (3.11.6).
- `restorePurchases()`: cihazdaki tüm geçerli işlemleri (Apple `Transaction.currentEntitlements`, Google `queryPurchasesAsync`) tek tek `POST /sdk/v1/purchases` ile gönderir ve son `CustomerInfo`'yu döndürür.
- `changeSubscription(package, replacementMode?, oldProductId?)`: etkin aboneliği başka plana geçirir (1.2.0).
  - Google: eski satın alma jetonunu SDK cihazdan bulur. Kipler: `automatic` (varsayılan), `with_time_proration`,
    `charge_prorated_price`, `without_proration`, `charge_full_price`, `deferred`. `automatic`: birim zamandaki fiyat artıyorsa
    `charge_prorated_price`, düşüyorsa `deferred`, karşılaştırılamıyorsa `with_time_proration`, ön ödemeli plana geçişte
    `charge_full_price`; aynı aboneliğin temel planları arasında Play Console ayarı geçerlidir. Abonelik yoksa
    `no_active_subscription`, birden fazlaysa ve `oldProductId` verilmediyse `validation_failed`.
  - Apple: değişimi abonelik grubu yönetir; çağrı olağan satın almadır, öteki iki değer yok sayılır.
  - Test Store: olağan test satın alması. Web ödemesi: `unsupported_platform` (JS paketinde yöntem yoktur).
- Gözlemci kipi, `configure(observerMode: true)` (1.2.0; iOS ve Android): uygulama kendi satın alma kodunu korur. SDK işlemi bitirmez,
  onaylamaz ve tüketmez; `purchase`, `changeSubscription` ve hazır paywall `observer_mode_enabled` verir. `useTestStore` ile birlikte
  kullanılamaz. Web ödemesinde karşılığı yoktur: ödemeyi Monaryo başlatır ve kaydeder.
  - `recordPurchase(...)`: uygulamanın satın almasını bildirir (Apple işlem kimliği, Google `purchaseToken`). Kip kapalıysa
    `observer_mode_required`, Apple işlemi cihazda yoksa `transaction_not_found`. Tüketilebilir ürün bu çağrıdan sonra bitirilir.
  - `syncPurchases()`: cihazdaki geçerli işlemlerin hepsini bildirir; kipe geçilen sürümün ilk açılışında bir kez çağrılır.
- Yerleşimler (1.2.0): `getOfferings(placement)` `?placement=<anahtar>` gönderir. Önbellek yerleşim başınadır (en çok 20) ve yerleşimsiz
  teklife düşmez. Paywall olayında `placement` yalnız sunucu `paywall.placement` döndürdüyse gönderilir. Gösterim: Swift
  `PlacementPaywallView`, Kotlin `PlacementPaywall`, Flutter `MonaryoPlacementPaywall`, JS `renderPlacementPaywall`;
  sarmalayıcılarda `presentPaywall({placement})` ya da `presentPaywallForPlacement(placement)`.
- `trackPaywallEvent(...)` (Swift, Kotlin, Flutter, JS): kendi paywall'unu çizen uygulamalar 3.6 olaylarını bununla bildirir.
- `setPaywallVariables(map)` (1.4.0; Unity `SetPaywallVariablesAsync`): paywall metinlerindeki `{{custom.ad}}` değerlerini belirler ve
  öncekilerin yerine geçer. Değerler yalnız bellekte tutulur, sunucuya gönderilmez, `logOut()` ile silinir. Geçersiz adlı ya da boş değer yok sayılır.
- `logIn(appUserId)` / `logOut()`: bkz. bölüm 2.
- Öznitelikler (3.5):
  - `setAttributes(map)`: değer `null` ise siler. Rezerve olmayan `$` anahtarlarını ve desen dışı anahtarları istemcide reddeder.
  - Kısayollar: `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken` (Apple'da `$apnsTokens`, Android/Flutter-Android'de `$fcmTokens`), `setAttConsentStatus` (yalnız Apple/Flutter-iOS anlamlıdır), `setAdvertisingId` (Apple `$idfa`, Android `$gpsAdId`).
  - Çağrı o anki kimlik (`appUserId` ya da anonim kimlik) için `POST /sdk/v1/subscribers/{id}/attributes` yapar ve yanıtı (`updated`, `deleted`, `ignored`) döndürür. SDK'lar `$ip` göndermez.
- `collectAppleAdsAttribution()` (yalnız Apple platformları): Apple Ads kaynağını toplar (3.15).
- `redeemWebPurchase(codeOrUrl)`: satın alma bağlantısından kimliksiz yapılan satın almayı geçerli kullanıcıya bağlar (3.16).
- Oyun cüzdanı (3.10):
  - `getWallet()`: bakiyeleri okur. Önbelleğe alınmaz; ağ yoksa hata döner. Satın almadan sonra yeniden çağrılır.
  - `spendCurrency(currency, amount, reference?, idempotencyKey?)`: harcar; hareketi ve işlemden sonraki bakiyeyi döndürür.
    Anahtar verilmezse SDK üretir ve `429`/`502`/`503`/`504` ile ağ hatalarındaki otomatik denemelerde aynısını gönderir.
    Çevrimdışı kuyruğa alınmaz. Hata `idempotencyKey` alanını taşır; sonuç belirsizse aynı girdi bu anahtarla ve kimlik
    değişmeden yinelenir.
  - `getWalletTransactions(currency?, limit?, cursor?)`: hareketleri yeniden eskiye sayfalar.
  - Geçersiz girdi (tutar, anahtar, sayfa boyutu) istek gönderilmeden `validation_failed` ile reddedilir. Bilinmeyen `reason`
    değeri ham haliyle korunur. Yanıt imzasının sonucu `verification` alanındadır.
  - Adlar platforma uyar: Swift `wallet()`, `spendCurrency(_:amount:…)`, `walletTransactions(…)`; Unity `GetWalletAsync`,
    `SpendCurrencyAsync`, `GetWalletTransactionsAsync`.
- Dinleyici: `CustomerInfo` değiştiğinde bildirim verir.
  - Swift: `AsyncStream`.
  - Kotlin: `Flow`.
  - Dart: `Stream`.
  - JS: `subscribe(callback)`.
- Apple'da uygulama açıkken `Transaction.updates` dinlenir. Yenileme ve aile paylaşımı gibi işlemler otomatik olarak `POST /sdk/v1/purchases` ile bildirilir.

### 7.1 Yerel paywall çizimi

Paywall belgesi (`contracts/paywall-v1.json`) her platformda yerel bileşenlerle çizilir; web görünümü kullanılmaz.

- Swift: SwiftUI `PaywallView(offering:)` ve UIKit için `PaywallViewController(offering:)`.
- Kotlin: Jetpack Compose `Paywall(offering = …)`.
- Flutter: `MonaryoPaywall(offering: …)` widget'ı.
- JS (web): `renderPaywall(container, offering, options)` — çerçeveden bağımsız DOM çizici. CTA, paketin web ürünü varsa
  web ödemesini başlatır (3.11); `options.onPurchase` verilirse onun yerine o çağrılır.

Ortak davranış:
- Fiyat, dönem, aylık karşılık ve deneme süresi mağaza ürününden yerelleştirilmiş gelir ve yer tutuculara yerleşir.
- CTA mevcut `purchase(package)` akışını, "Satın alımları geri yükle" `restorePurchases()` akışını çağırır.
  Koşullar ve Gizlilik bağlantıları sistem tarayıcısında açılır.
- Paywall göründüğünde `paywall_impression`, kullanıcı satın almadan kapatınca `paywall_close`, CTA'ya basıldığında
  `purchase_started` olayı 3.6'ya gönderilir.
- Yerel ayar ve yazı yönü (RTL) şemadaki kurallarla seçilir; açık/koyu tema cihaz ayarını izler.
- Erişilebilirlik: metinler dinamik yazı boyutunu izler; paket seçenekleri seçili durumu ekran okuyucuya bildirir;
  `altKey` olmayan görseller dekoratif sayılır.
- Ağ yoksa son başarılı `/offerings` yanıtındaki paywall belgesiyle çizilir.

1.4.0 ile gelen bileşenler (kurallar: `contracts/paywall-v1.json`, örnek: `contracts/examples/paywall-v1.blocks.example.json`):
- **Geri sayım:** `until` herkes için aynı anda biter. `duration` bu cihazdaki ilk gösterimde başlar; bitiş anı paywall ve sayaç kimliğiyle
  saklanır, `logOut` ya da yeni yayın onu sıfırlamaz ve biten sayaç yeniden başlamaz. Uygulama verisi silinirse ya da uygulama yeniden
  kurulursa kayıt da gider. Bitince bileşen gizlenir, metin değişir ya da paketler, satın alma ve olaylar `offeringId` teklifine geçer.
- **Video:** platformun oynatıcısıyla (AVFoundation, `MediaPlayer`, HTML `video`) `https` adresinden oynar; dosya Monaryo'ya yüklenmez.
  Sessiz video kendiliğinden başlar. Sesli video, hareket azaltma ve veri tasarrufu kullanıcının başlatmasını bekler; oynatılamazsa kapak
  kalır. Flutter'ın mobil oynatıcısı olmadığından uygulama `videoBuilder` verir; verilmezse kapak çizilir.
- **Karusel:** kaydırma ve gösterge; kullanıcı dokununca, hareket azaltma ya da ekran okuyucu açıkken kendiliğinden ilerlemez. RTL'de aynalanır.
- **Sekmeler:** `packages` yalnız seçili sekmenin paketlerini gösterir; sekme değişince o sekmenin varsayılan paketi seçilir.
- **`visibleWhen`:** seçim, sekme ve sayaç değiştikçe cihazda yeniden değerlendirilir. Tanınmayan alan ya da işleç sağlanmamış sayılır.
- **Çıkış teklifi:** kullanıcı kapatma düğmesiyle (Android'de geri tuşuyla, web'de Escape ile de) satın almadan çıkınca paywall yerinde
  ikinci ekranla değişir; kapatma geri çağrısı o ekran kapanınca gelir. Gösterim anı cihazda saklanır. Ana ekranın `paywall_close` olayı
  gönderilir, ikinci ekranın olayları `exitOffer: true` taşır.
- **Çıkış anketi (1.5.0):** kullanıcı satın almadan kapatınca belgede `exitSurvey` varsa "neden?" sorusu alt sayfa (iOS sheet, Android
  `ModalBottomSheet`, Flutter `showModalBottomSheet`, web iletişim kutusu) olarak açılır. Sıra: çıkış teklifi varsa ve sırası geldiyse önce o;
  anket ancak o da satın alınmadan kapanınca sorulur. Gösterilip gösterilmeyeceği cihazda belirlenir: `frequency` (`session` uygulama açıldığından
  beri bir kez, `days` cihazda o kadar günde bir kez; anahtar paywall kimliğidir, gösterim anı saklanır) ve `sampleRate` (yüzde, verilmezse 100;
  her uygun kapatmada rastgele). Seçenek seçilince `paywall_survey_response` olayı gönderilir ve sayfa kapanır; "Geç"/kapatma olay üretmez.
  Kapatma geri çağrısı anket kapanınca bir kez gelir. Metinler belgenin `strings` bölümündendir (soru `questionKey`, seçenek `labelKey`);
  "Geç" düğmesinin metni SDK'nın 30 dilindedir. Erişilebilirlik: seçenekler düğmedir, sayfa açılınca odak soruya gelir; RTL'de aynalanır.
- **Özel değişkenler:** değer düz metindir; HTML yorumlanmaz, içindeki `{{…}}` yeniden açılmaz, denetim ve yazı yönü karakterleri atılır.

Teklif ve doğrulama yüzeyi (3.7–3.9):
- `getOffers(productId?)`: `GET /sdk/v1/offers`.
- `purchase(package, offer)`: Apple promosyon teklifinde önce `POST /sdk/v1/offers/sign` çağrılır; iOS 17.4+ JWS,
  öncesinde imza parametreleriyle satın alma başlatılır. Win-back ve teklif kodları imza gerektirmez
  (teklif kodu için `redemptionUrl` açılır ya da `presentOfferCodeRedeemSheet` kullanılır).
- `configure(..., entitlementVerification: disabled | informational | enforced, signingPublicKeys?)`: bkz. 3.7.3.
- Test Store: `configure(..., useTestStore: true)` iken `purchase` çağrısı 3.9.1'e gider (bkz. 3.9.2).
- Teklif kodu: Apple `presentOfferCodeRedeemSheet()`; Android ve web `redemptionUrl`'i açar (Android'de sistem
  ekranı yoktur, teklif nesnesi gerekir). Web'de (JS) mağaza satın alması olmadığından `purchase(package, offer)`
  yoktur; JS `openOfferCodeRedemption(offer)` sunar ve `purchase(package)` web ödemesiyle (3.11) ya da Test Store ile çalışır.

### 7.2 Hazır ekranlar: modal sunum ve Customer Center

- Sarmalayıcılar (React Native, Capacitor, Unity, Kotlin Multiplatform) yerel paywall'u ve Customer Center'ı modal açar:
  `presentPaywall({offeringId?})` ve `presentCustomerCenter({supportEmail?, supportUrl?, locale?})`. Sonuç ekran
  kapanınca bir kez döner: `purchased | restored | cancelled | error` (Unity ve Kotlin Multiplatform Customer
  Center: `Dismissed | Restored | Error`). Gösterim hatası istisna değil `error` sonucudur.
  - iOS: `PaywallViewController` / `CustomerCenterViewController`, en üstteki görünüm denetleyicisinden.
  - Android: `Monaryo.presentPaywall(activity, offering?, listener)` / `Monaryo.presentCustomerCenter(activity,
    options, listener)` (dahili `MonaryoPresentationActivity`).
  - Web (Capacitor/JS): DOM kaplaması (`renderPaywall`, `renderCustomerCenter`). Unity Editor/masaüstü:
    `presentation_unavailable`.
- Customer Center (Swift `CustomerCenterView`, Kotlin `CustomerCenter`, Flutter `MonaryoCustomerCenter`, JS
  `renderCustomerCenter`): abonelik durumu, yenilenme/bitiş tarihi, mağaza ve sandbox/Test rozeti; eylemler:
  aboneliği yönet (Apple `showManageSubscriptions`, Google Play abonelik sayfası, yoksa `managementUrl`), satın
  alımları geri yükle, iade iste (iOS yerel ekranında Apple satın alımlarında her zaman, StoreKit `beginRefundRequest`; Android, Flutter ve web'de
  yalnız konsolda iade akışı açıksa), destekle iletişim (yapılandırılan e-posta → `mailto`, konu satırında `appUserId`; ya da URL).
  Metinler SDK içinde 30 dildedir (1.4.1; daha önce `tr` ve `en`); SDK'da olmayan dil İngilizceye düşer, `strings` ile geçersiz kılınabilir.

- İptal ve iade akışı (1.4.0, 3.14): "Aboneliği iptal et" ve "İade iste" konsolda ilgili akış açıksa görünür; "Aboneliği
  yönet" değişmez. Ekran açılınca ayar arka planda okunur; 3 saniyede okunamazsa ya da hata olursa ekran eskisi gibi kalır ve akış
  başlatılmışsa mağazanın ekranı beklemeden açılır. Sarmalayıcılar (`presentCustomerCenter`) akışı yerel ekrandan alır; ek kod gerekmez.
  - iOS: iptal `showManageSubscriptions`, iade `beginRefundRequest` ile açılır. Flutter'da 1.5.0'dan beri iade aynı yerel StoreKit ekranıyla
    açılır (Monaryo Flutter eklentisinin iOS kodu); ekran açılamazsa `https://reportaproblem.apple.com/` adresine düşer.
  - Android: iptal Google Play abonelik sayfasında, iade Google'ın "Google Play'de iade isteme" sayfasındadır (Play iade isteğini
    uygulamaya açmaz).
  - Mağaza satın alması isteyen teklifler yalnız aboneliğin kendi mağazasının cihazında ve SDK'nın satın alma yapabildiği kipte
    (gözlemci kipi, Test Store ve Amazon dışında) gösterilir. Flutter'da `google_offer` yalnız abonenin kendi ürününde,
    `switch_plan` Google'da yalnız temel plan yazılıysa (`ürün:temelPlan`) uygulanır. Web'de yalnız `pause`, `support`, `message` ve
    `promotional_access` gösterilir.
- Mağaza iletileri (1.4.0): Play'in uygulama içi iletileri (ör. alınamayan ödeme) Android, React Native, Capacitor, Unity ve Kotlin
  Multiplatform'da `showInAppMessages()` ile gösterilir. Flutter'da 1.5.0'dan beri `Monaryo.showInAppMessages()` aynı Play Billing çağrısını
  eklentinin Android koduyla yapar (iOS'ta bekleyen StoreKit iletilerini gösterir). iOS'ta
  StoreKit ödeme sorunu, fiyat artışı onayı ve win-back iletilerini uygulama öne gelince kendisi gösterir. Swift'te
  `Monaryo.deferStoreMessages()` iletileri bekletir, `Monaryo.showStoreMessages(_:)` uygun anda gösterir (iOS 16+). 1.4.2'den beri
  bekletme bütün iOS SDK'larındadır: Flutter `Monaryo.deferStoreMessages()` / `Monaryo.showStoreMessages()`; React Native, Capacitor,
  Unity ve Kotlin Multiplatform'da `deferStoreMessages()` iletileri bekletir, iOS'ta `showInAppMessages()` bekleyenleri gösterir.
  Android'de ve web'de `deferStoreMessages()` bir şey yapmaz.

- Amazon Appstore (yalnız Android tabanlı SDK'lar): varsayılan mağaza Google Play'dir; Amazon, `configure` içinde açıkça seçilir ve Amazon Appstore
  SDK'sı uygulamaya isteğe bağlı eklenir (`com.monaryo:monaryo-android-amazon`, `monaryo_flutter_amazon` ya da `monaryoAmazon=true`). Teklif,
  satın alma, geri yükleme, paywall ve Customer Center aynı API'dir. Seçilen teklifle satın alma ve teklif kodu `offer_not_supported`; plan
  değişiminde hemen ve dönem sonunda dışındaki kipler `validation_failed` verir. Fiyat kesin çözümlenemiyorsa `priceMicros` ve `currency` gönderilmez.

### 7.3 SDK sürüm uyumluluğu

| SDK | Sürüm | Paket | Platform alt sınırı | Sözleşme özellikleri |
|---|---|---|---|---|
| Swift | 1.5.0 | SPM `MonaryoSwift` | iOS 15, macOS 12, Swift 6 | 3.1–3.10, 3.11.7, 3.13–3.14, 7.1–7.2, 7.4, 7.5–7.6 |
| Kotlin (Android) | 1.5.0 | `com.monaryo:monaryo-android`; isteğe bağlı `com.monaryo:monaryo-android-amazon` | API 24, Play Billing 8.3.0, Amazon Appstore SDK 3.0.9 | 3.1–3.10, 3.11.7, 3.12–3.14, 7.1–7.2, 7.4, 7.5–7.6 |
| Flutter | 1.5.0 | `monaryo_flutter`; isteğe bağlı `monaryo_flutter_amazon` | Flutter 3.38, Dart 3.10 | 3.1–3.14 (Amazon: yalnız Android; web ödemesi: web ve masaüstü), 7.1–7.2 (iade Apple'ın web sayfasında; Apple promosyon iOS 17.4+), 7.4, 7.5–7.6 |
| TypeScript (web + Node) | 1.5.0 | `@monaryo/sdk` | Node ≥18 (imza doğrulama ≥20), Chrome/Edge 137+, Firefox 129+, Safari 17+ | 3.1–3.11, 3.13–3.14, 7.1–7.2, 7.4, 7.5–7.6 |
| React Native | 1.5.0 | `@monaryo/react-native` | React Native 0.79+ (New Architecture); Swift 1.5.0 + Kotlin 1.5.0 aynası | 3.1–3.10, 3.11.7, 3.12–3.14, 7.1–7.2, 7.4, 7.5–7.6 |
| Capacitor | 1.5.0 | `@monaryo/capacitor` | Capacitor 9+; Swift 1.5.0 + Kotlin 1.5.0 aynası + `@monaryo/sdk` 1.5.0 (web) | 3.1–3.14 (Amazon: yalnız Android; web ödemesi: yalnız web), 7.1–7.2, 7.4, 7.5–7.6 |
| Kotlin Multiplatform | 1.5.0 | `com.monaryo:monaryo-kmp` | Kotlin 2.0+; Android API 24, iOS 15; Swift 1.5.0 + Kotlin 1.5.0 yerel SDK'ları üzerinde | 3.1–3.10, 3.11.7, 3.12–3.14, 7.1–7.2, 7.4, 7.5–7.6 |
| Unity | 1.5.0 | `com.monaryo.unity` | Unity 6000.3; Swift 1.5.0 + Kotlin 1.5.0 aynası; Editor/masaüstü/WebGL C# | 3.1–3.14 (Amazon: yalnız Android; web ödemesi: WebGL, masaüstü, Editor), 7.1–7.2 (Editor'de hazır ekran yok), 7.4, 7.5–7.6 |

1.0.0 SDK'ları 1.1 sunucusuyla çalışmaya devam eder: imza başlıklarını ve yeni uçları yok sayarlar.
1.1.0 SDK'ları 1.2 sunucusuyla, 1.2.0 SDK'ları da yerleşimleri tanımayan sunucuyla çalışır: yeni alanlar isteğe bağlıdır.
1.2.0 SDK'ları 1.3 sunucusuyla değişmeden çalışır; akışlar 1.3.0 ile eklenir.
1.4.0 öncesi SDK'lara yeni paywall bileşenleri uyarlanmış olarak gider (3.4.1).
1.3.0 SDK'ları 1.4 sunucusuyla değişmeden çalışır; satın alma denemesi olayları (3.6.1), müşteri merkezi akışı (3.14),
hata nedenleri (7.5) ve hesap kimlikleri (7.6) 1.4.0 ile eklenir. 1.4.0 öncesi SDK'lar deneme olayı göndermediği için ödeme sağlığı raporunda görünmez.
Geçici hak (3.4.4, 7.7), Apple Ads kaynağı (3.15) ve web satın almasını bağlama (3.16) 1.4.0 ile eklenir; 1.3.0 SDK'ları aynı
sunucuyla değişmeden çalışır: yeni alanı yok sayarlar. 1.4.1 yalnız hazır ekran ve hata metinlerini 30 dile genişletir; API ve sözleşme değişmez. 1.4.2 sarmalayıcılara `getFlow` ve iOS mağaza iletisi bekletmesini (`deferStoreMessages`) ekler; Swift ve Kotlin ham akış belgesini de verir. Sözleşme değişmez. 1.5.0 paywall çıkış anketini (7.1), uygulamadan web ödemesini (3.11.7) ve web ödemesinde kuponu ekler; eski SDK'lar anketi göstermez, sunucuyla değişmeden çalışır.

Ek olarak sunucu SDK'sı (TypeScript, Node):
- `MonaryoServer(secretKey).getSubscriber(appUserId)`.
- `MonaryoServer(secretKey).setAttributes(appUserId, map)`.
- Web satın alma bağlantısı (4.7): `createWebLinkUrl(linkId, { appUserId, expiresInSeconds? })`, `redeemWebPurchase(appUserId, { code } | { checkoutId })`.
- Cüzdan (3.10, 4.5): `getWallet`, `spendCurrency`, `getWalletTransactions`, `grantCurrency`, `revokeCurrency`; hepsi ilk parametre olarak `appUserId` alır. Bakiye artırma ve geri alma yalnız sunucu SDK'sındadır.
- `verifyWebhook(rawBody, headers, secret)`: 5 ve 5.1'deki tüm türleri tanır; `data.attributes`, `data.transferredFrom`, `data.transferredTo`, `data.entitlementId`, `data.expiresAt` alanlarını isteğe bağlı olarak ayrıştırır. Bilinmeyen bir `subscriber.*` türünü reddetmez; `subscriber.updated` biçiminde ayrıştırır (ileriye uyum). Cüzdan türlerini (`wallet.credited`, `wallet.debited`, `wallet.refunded`) kendi `data` biçimiyle çözer. Bunların dışındaki bilinmeyen türleri de reddetmez: `type` `unknown`, sunucunun gönderdiği tür `rawType`, `data` ham haliyle döner; bu olaylara da `2xx` dönülmelidir. Müşteri merkezi türleri de (`customer_center.*`) böyle gelir; `data` biçimi `CustomerCenterEventData` tipidir.

### 7.4 Karşılama akışları (1.3.0)

- `getFlow(flowId)`: 3.13.1'i çağırır. Önbelleğe alınmaz; ağ yoksa ya da akış yayında değilse hata verir (`flow_not_found`). Uygulama bu
  durumda kendi ilk ekranıyla sürer. Sarmalayıcılarda (1.4.2) sonuç `{ id, version, document }` olur ve belge sunucunun gönderdiği
  haliyle taşınır (Unity'de `DocumentJson` metni); hata istisna olarak döner. Yerel SDK'lar da ham belgeyi verir: Swift
  `MonaryoFlow.rawDocument`, Kotlin `MonaryoFlow.documentJson`.
- `presentFlow(flowId, options)`: akışı indirir, tam ekran açar ve kapanınca bir kez sonuç döndürür.
  - Sonuç: `status` (`completed` | `dismissed`), `answers` (soru kimliği → seçenek kimlikleri), `lastScreenId`. İndirme ya da çizim hatası yerel
    SDK'larda istisna, sarmalayıcılarda (React Native, Capacitor, Unity, Kotlin Multiplatform) `status: error` ve hata kodudur.
  - `options.onRequestNotifications`: `requestNotifications` eyleminde çağrılır; izin penceresini uygulama açar ve sonucu (verildi mi)
    döndürür. SDK izin istemez. Verilmezse akış hemen sürer. `options.onOpenUrl`: verilirse bağlantıyı uygulama açar.
- Yerel görünüm: Swift `FlowView`, Kotlin `Flow` (Compose), Flutter `MonaryoFlowView`, JS `renderFlow(container, flow, options)`.
- `showPaywall`, yerleşimin paywall'unu akışın üzerinde açar ve paywall olaylarını 3.6'daki gibi gönderir.
- Ortak davranış `contracts/flow-v1.json` içindeki `x-monaryo-rules` kurallarıdır: sondaki düğmeler altta sabittir; bilinmeyen bileşen atlanır; metinler
  dinamik yazı boyutunu, düzen yazı yönünü izler; seçenekler seçili durumunu ekran okuyucuya bildirir; seçim alanları en az 44 pt/48 dp'dir.

### 7.5 Satın alma hata nedenleri (1.4.0)

SDK hatasının `code` değeri değişmez (geriye uyum). 1.4.0 ile mağaza kaynaklı hatalar iki ek alan taşır: `failureReason`
(aşağıdaki tablo; bütün platformlarda aynı) ve `storeCode` (mağazanın ham kodu, 3.6.1). 3.6.1 olaylarındaki `errorCode` bu
nedendir.

| failureReason | Apple (StoreKit 2) | Google (Play Billing) | Uygulama ne yapmalı |
|---|---|---|---|
| `cancelled` | `userCancelled` | `USER_CANCELED` | Hata gösterme |
| `pending` | `.pending` | bekleyen satın alma | "Ödeme onay bekliyor" de; hak sonra açılır |
| `network_error` | `StoreKitError.networkError` | `NETWORK_ERROR` | Bağlantıyı denetlemesini iste, yeniden dene |
| `store_unavailable` | – | `SERVICE_UNAVAILABLE`, `SERVICE_DISCONNECTED`, `SERVICE_TIMEOUT` | Sonra yeniden dene |
| `billing_unavailable` | `PurchaseError.purchaseNotAllowed` | `BILLING_UNAVAILABLE` | Cihazda ödeme kapalı; ayarlara yönlendir |
| `insufficient_funds` | – | `PAYMENT_DECLINED_DUE_TO_INSUFFICIENT_FUNDS` (ayrıntı kodu) | Başka bir ödeme yöntemi öner |
| `feature_not_supported` | `StoreKitError.unsupported` | `FEATURE_NOT_SUPPORTED` | Mağaza uygulamasını güncellemesini iste |
| `product_not_available` | `PurchaseError.productUnavailable`, `StoreKitError.notAvailableInStorefront` | `ITEM_UNAVAILABLE` | Ürünü gizle; mağaza yapılandırmasını denetle |
| `product_already_owned` | – | `ITEM_ALREADY_OWNED` | `restorePurchases()` çağır |
| `product_not_owned` | – | `ITEM_NOT_OWNED` | Durumu yenile |
| `offer_not_eligible` | `PurchaseError.ineligibleForOffer` | `USER_INELIGIBLE` (ayrıntı kodu) | Teklifsiz satın alma öner |
| `offer_invalid` | `invalidOfferIdentifier`, `invalidOfferPrice`, `invalidOfferSignature`, `missingOfferParameters` | – | Geliştirici hatası; teklif tanımını denetle |
| `not_entitled` | `StoreKitError.notEntitled` | – | Geliştirici hatası; uygulama yetkilerini denetle |
| `developer_error` | `PurchaseError.invalidQuantity` | `DEVELOPER_ERROR` | Geliştirici hatası |
| `store_problem` | `StoreKitError.systemError`, `.unknown`, bilinmeyen | `ERROR`, bilinmeyen kod | Sonra yeniden dene; `storeCode` destek için saklanır |

Play, satın alma hatasına ayrıntı kodu (`OnPurchasesUpdatedSubResponseCode`) ekleyebilir. Ayrıntı genel koddan önce gelir ve
`storeCode` içinde eğik çizgiyle yazılır: `BILLING_UNAVAILABLE(3)/PAYMENT_DECLINED_DUE_TO_INSUFFICIENT_FUNDS(1)`. Yeni nedenler
eklenebilir; tanınmayan neden `store_problem` gibi ele alınır.

Amazon ve web ödemesinde aynı nedenlerin uyanları kullanılır (`cancelled`, `pending`, `network_error`, `product_not_available`,
`product_already_owned`, `store_problem`).

### 7.6 Satın almanın aboneye bağlanması (1.4.0)

Uygulama dışında tamamlanan satın almalar (teklif kodu, App Store'dan başlatılan satın alma, onay bekleyen ödeme, uygulama
kapalıyken yenilenen abonelik) mağaza bildirimiyle doğrudan doğru aboneye yazılır:

- **Apple**: SDK her satın almada `appAccountToken` gönderir. Değer, `appUserId`'nin (UTF-8) SHA-256 özetinin ilk 16 baytından
  üretilen UUID'dir: 7. baytın üst dört biti `0101` (sürüm 5), 9. baytın üst iki biti `10` yapılır; küçük harfle yazılır.
  Uygulama kendi `appAccountToken` değerini verirse SDK onu değiştirmez (o satın alma, SDK bildirene kadar eşlenmez).
- **Google**: SDK `obfuscatedAccountId` olarak `appUserId`'nin SHA-256 özetini (64 onaltılık karakter) gönderir.
- Sunucu, zinciri bilinmeyen bir bildirimde bu değeri uygulamanın aboneleriyle eşler; eşleşme yoksa bildirim `ignored`
  (`chain_unknown`) kalır ve SDK işlemi bildirdiğinde işlenir. Kimlik değişirse (`logIn`) sonraki satın alma yeni kimliğin
  özetini taşır.

### 7.7 Sunucuya ulaşılamazken geçici hak

Monaryo sunucusuna ulaşılamazken tamamlanan satın almada kullanıcı ödediği hakka erişebilsin diye SDK, mağazanın cihazda doğruladığı
işleme dayanarak **geçici** hak açar. Kapsam: iOS ve macOS (StoreKit 2), Android (Play Billing) ve bu çekirdekleri kullanan React Native,
Capacitor, Unity ve Kotlin Multiplatform; Flutter aynı kuralları kendi katmanında uygular.

**Ne zaman açılır?** Yalnız satın alma bildirimi ağ hatasıyla ya da `5xx` ile sonuçlanınca ve şunların hepsi sağlanınca:

- İşlemi mağaza cihazda doğrulamıştır: StoreKit'in `verified` işlemi (`unverified` asla) ya da Play'in `PURCHASED` durumundaki satın
  alması. Bekleyen ödeme, iade edilen, yükseltmeyle değişen, süresi geçen ve tüketilebilir ürün hak açmaz.
- İşlem geçerli kullanıcıya aittir (`appAccountToken` / `obfuscatedAccountId`, 7.6).
- Ürün, imzası doğrulanmış eşlemede vardır (3.4.4). Eşleme bu cihaza hiç inmediyse hak açılmaz.
- Ortam aynıdır: App Store işleminin ortamı anahtarınkiyle eşleşir (Xcode'un yerel StoreKit testinde hak açılmaz). Play lisans testini
  cihaz ayırt edemez; hata ayıklama derlemesi üretim anahtarıyla hak açmaz.
- Sunucu bu işlemi daha önce reddetmemiştir.

Sunucunun açık yanıtında (`4xx`, `429` dahil) ve imza ya da çözümleme hatasında açılmaz; hata bugünkü gibi döner.

**Nasıl görünür?**

- `purchase` hata vermez, `CustomerInfo` döndürür. Hakta `isProvisional` `true`, `isActive` `true`, `willRenew` `false`, dönem türü
  bilinmiyor; `CustomerInfo.hasProvisionalEntitlements` `true` olur. Bu "cihazda doğrulandı, sunucu henüz onaylamadı" demektir.
- `subscriptions` değişmez. `verification` `verified` ise `notRequested` olur: geçici hak sunucunun imzalı yanıtı değildir.
- Sunucunun etkin gösterdiği hak geçici hakla değiştirilmez. Önbelleğe yalnız sunucunun bilgisi yazılır.

**Ne kadar sürer?** Satın almadan başlayarak en çok 3 gün; ürünün `accessSeconds` değeri ya da mağazadaki bitiş daha erkense o an.
`expiresAt` bu anı gösterir. Yeniden deneme süreyi uzatmaz, cihaz saatini geri almak süreyi yeniden başlatmaz. Üç gün, Google'ın
onaylanmayan satın almayı iade ettiği süredir.

**Sunucu dönünce.** İşlem mağazada bitirilmemiş (Apple) ya da onaylanmamış (Google) olarak kalır ve kuyruktan aynı gövdeyle yeniden gönderilir:
uygulama açılışında, öne gelişte, sonraki sunucu okumasında ve açıkken artan aralıkla (30 saniye – 15 dakika). `200` gelince sunucunun
bilgisi geçerli olur ve işlem bitirilir. Sunucu reddederse geçici hak hemen kapanır ve aynı işlem yeniden hak açmaz. İade mağazada
görünür görünmez de kapanır. `logOut()` geçici hakkı siler; anonim kullanıcının hakkı `logIn` ile yeni kimliğe geçer.

`restorePurchases` ve cüzdan bakiyesi kapsam dışıdır: ikisi de sunucu yanıtı ister.

**Açma ve kapama:** `configure(offlinePurchaseAccess: true | false)`. Verilmezse:

| Doğrulama kipi (3.7.3) | Varsayılan | Gerekçe |
|---|---|---|
| `informational` | Açık | 1.4.0 ve öncesinde bu durumda satın alma hatayla biter, ödeyen kullanıcı erişemezdi; değişiklik yalnız onun yararınadır. |
| `enforced` | Kapalı | Bu kip "yalnız sunucunun imzaladığı hakka güven" demektir; geçici hakkı geliştirici bilerek açar. |
| `disabled` | Her zaman kapalı | İmza doğrulanmadığı için eşlemeye güvenilemez. |

Gözlemci kipinde ve Test Store'da her zaman kapalıdır. Kırılmış (root/jailbreak) cihazda istemci denetimi aşılabilir; bu risk
süreyle sınırlıdır. Yüksek değerli içeriği sunucunuzda açıyorsanız hakkı webhook ya da 4. bölümdeki uçla doğrulayın: geçici hak
sunucuda hiç görünmez.

**Desteklenmeyenler**

- **Amazon Appstore:** fiş yalnız Amazon'un sunucu servisiyle (RVS) doğrulanır, cihazda doğrulanabilir imzalı işlem yoktur. Fiş saklanır
  ve sunucu dönünce gönderilir.
- **Web ve masaüstü ödemesi:** ödemeyi sunucu başlatır ve sağlayıcının bildirimiyle doğrular; cihazda mağaza işlemi yoktur.
