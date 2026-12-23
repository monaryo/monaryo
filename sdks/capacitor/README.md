# @monaryo/capacitor

English: [README.en.md](README.en.md)

Monaryo abonelik ve hak (entitlement) yönetimi için Ionic **Capacitor** eklentisi. Yerel katmanda Monaryo'nun
kendi SDK'larını kullanır: iOS'ta **MonaryoSwift** (StoreKit 2), Android'de **com.monaryo** (Google Play
Billing 8.3.0). Web'de **@monaryo/sdk** (sdks/js) ile abone bilgisi, teklifler, kimlik ve öznitelikler çalışır;
satın alma Stripe, Paddle ya da iyzico ödeme sayfasıyla yapılır (bkz. [Web ödemesi](#web-ödemesi-stripe-paddle-iyzico)).

1.1.0 ile imzalı yanıt doğrulama, mağaza teklifleri, Test Store, hazır paywall ve Customer Center ekranları eklendi.
Değişiklik geçmişi: [CHANGELOG.md](./CHANGELOG.md).

## Sürüm uyumluluğu

| Bileşen | Sürüm |
|---|---|
| Capacitor | 9.x (`@capacitor/core >= 9.0.0`). Doğrulanan sürüm: 9.2.0 |
| iOS | 16.0+ (Capacitor 9 alt sınırı; StoreKit 2). Swift Package Manager ve CocoaPods |
| Android | minSdk 26, compileSdk 37 (Capacitor 9 varsayılanları), Java 21, AGP 9.4.1 |
| Play Billing | 8.3.0, kotlinx-coroutines 1.9.0, Jetpack Compose BOM 2025.06.01 (yerel paywall), activity-compose 1.8.2 (modal sunum), Tink 1.24.0 (Ed25519) |
| Web | `@monaryo/sdk` ^1.5.0 (eş bağımlılık) |

## Kurulum

```sh
npm install @monaryo/capacitor @monaryo/sdk
npx cap sync
```

iOS'ta ek ayar gerekmez (uygulama içi satın alma için entitlement istenmez). Android'de Play Billing izni
billing kütüphanesinin manifestinden gelir.

## Yapılandırma

```ts
import { Monaryo } from '@monaryo/capacitor';

// ÖRNEK anahtar — gerçek değildir. Konsoldaki herkese açık (mpk_) anahtarınızı kullanın.
await Monaryo.configure({
  apiKey: 'mpk_ornek_anahtar',
  appUserId: 'user_42',          // isteğe bağlı; verilmezse kalıcı anonim kimlik ($anon:<uuid>)
  // baseUrl: 'http://localhost:8080', // isteğe bağlı; varsayılan https://api.monaryo.com
  android: { consumableProductIds: ['coins_100'] }, // isteğe bağlı: tüketilecek tek seferlik ürünler
  entitlementVerification: 'informational', // isteğe bağlı: 'disabled' | 'informational' (varsayılan) | 'enforced'
  // signingPublicKeys: ['<32 baytlık Ed25519 açık anahtarı, base64>'], // isteğe bağlı: gömülü imza anahtarı
  // useTestStore: true,           // isteğe bağlı: gerçek mağaza yerine Monaryo Test Store (yalnız geliştirme/test)
});
```

- Gizli anahtar (`msk_`) **reddedilir** (`secret_key_not_allowed`) ve yerel katmana hiç iletilmez.
- `configure` beklenmeden diğer yöntemler çağrılabilir; hepsi yapılandırmanın bitmesini bekler.
- `entitlementVerification`, `signingPublicKeys` (standart base64, 32 bayt) ve `useTestStore` JS katmanında doğrulanır;
  geçersiz değer `configuration_error` verir.

## Kullanım

```ts
import { Monaryo, isMonaryoError, MonaryoErrorCode } from '@monaryo/capacitor';

const info = await Monaryo.getCustomerInfo();            // 5 dk önbellek; ağ yoksa son değer
const isPremium = info.entitlements.premium?.isActive === true;

const unsubscribe = Monaryo.addCustomerInfoUpdateListener((next) => console.log(next.activeEntitlements));

const offerings = await Monaryo.getOfferings();
const annual = offerings.current?.annual;
if (annual) {
  try {
    const { customerInfo } = await Monaryo.purchasePackage(annual);
  } catch (error) {
    if (isMonaryoError(error) && error.userCancelled) {
      // kullanıcı vazgeçti
    } else if (isMonaryoError(error) && error.code === MonaryoErrorCode.PaymentPending) {
      // ödeme onay bekliyor; tamamlanınca dinleyici tetiklenir
    } else {
      throw error;
    }
  }
}

await Monaryo.restorePurchases();
await Monaryo.syncPurchases();
await Monaryo.logIn('user_42');
await Monaryo.logOut();
await Monaryo.setAttributes({ favorite_team: 'Fenerbahçe', plan_hint: null });
await Monaryo.setPushToken(token);          // iOS: $apnsTokens, Android: $fcmTokens (web: unsupported_platform)
await Monaryo.setAdvertisingId(adId);       // iOS: $idfa, Android: $gpsAdId
await Monaryo.setAttConsentStatus('authorized'); // yalnız iOS
await Monaryo.setAttributes({ $refundDataConsent: 'true' }); // Apple iade incelemesi için bilgi paylaşma izni (1.3.0)
unsubscribe();
```

Satın alma sırası: mağaza satın alması → Monaryo doğrulaması (`POST /sdk/v1/purchases`) → işlemin
tamamlanması (Apple'da `Transaction.finish()` yalnız Monaryo `200` döndükten sonra). Paket yalnız
`getOfferings()` sonucundan gelir; yerel taraf paketi kendi listesinden yeniden bulur, JS'ten ürün kimliği ya da
fiyat kabul edilmez. Aynı anda ikinci satın alma `purchase_in_progress` ile reddedilir.

## Uygulamadan web ödemesi (1.5.0)

Paketi mağaza yerine kendi ödeme sağlayıcınızda (Stripe, Paddle, iyzico) satarak mağaza komisyonunu ödemezsiniz. Konsolda
**Web ödemeleri → Ayarlar → Uygulamadan web ödemesi**'ni açın ve sunulacak ülkeleri seçin (boş liste: her ülke).

```ts
if (await Monaryo.isWebPurchaseAvailable(pkg)) {
  // "Web ile satın al" düğmesini gösterin
  const info = await Monaryo.purchaseOnWeb(pkg);
  // Kuponla (1.5.0): await Monaryo.purchaseOnWeb(pkg, 'YAZ25');
}
```

- `couponCode` (1.5.0) isteğe bağlıdır: konsolda tanımlı kupon kodu; boşluklar kırpılır, boşsa gönderilmez. Uygulanamayan kupon ödeme sayfasını
  açmaz ve `coupon_…` kodlu hata döner (ör. `coupon_invalid`, `coupon_expired`, `coupon_not_applicable`). Web'de `@monaryo/sdk` web ödemesi kullanılır.
- Sayfa uygulama içinde açılır (iOS'ta Safari görünümü, Android'de Custom Tab); ödeme tamamlanınca güncel `CustomerInfo` döner.
- Ödemeden kapatılırsa `purchase_cancelled`; ayar kapalıysa `web_checkout_not_allowed`; mağaza ülkesi seçilmemişse
  `web_checkout_country_not_allowed`; sağlayıcı ödemeyi tamamlamazsa `checkout_failed`.
- Mağaza kuralları ülkeye göre değişir (ör. ABD'de App Store dış bağlantıya izin verir). Hangi ülkelerde sunacağınız sizin
  sorumluluğunuzdadır.

## Web satın alma bağlantısı (kullanma kodu)

Satın alma bağlantısından kimliksiz ödeyen alıcı, ödeme sonuç sayfasında tek kullanımlık bir kod ve uygulamanızı açan bir düğme görür.
Düğmenin adresi kodu `monaryo_code` parametresiyle taşır. Adresi ya da kodu `redeemWebPurchase` ile verin; satın alma o anki kullanıcıya bağlanır:

```ts
import { App } from '@capacitor/app';

App.addListener('appUrlOpen', ({ url }) => {
  if (url.includes('monaryo_code=')) void Monaryo.redeemWebPurchase(url);
});

// Alıcının elle yazdığı kod
const info = await Monaryo.redeemWebPurchase('ABCD-EFGH-JKMN-PQRS');
```

- Kod 60 dakika geçerlidir; süresi dolarsa (`redemption_code_expired`) alıcı ödeme sonuç sayfasını yenileyip yeni kod alır.
- Yanlış kod `redemption_code_invalid`, başka bir kullanıcıya bağlanmış satın alma `redemption_code_used`, art arda deneme `rate_limited`
  verir. Kod içermeyen değer istek gönderilmeden `validation_failed` ile reddedilir.
- Aynı kodu aynı kullanıcıyla yeniden göndermek zararsızdır. Giriş yaptırıyorsanız önce `logIn`, sonra `redeemWebPurchase` çağırın.

Ayrıntı: [sözleşme 3.16](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

## Oyun cüzdanı (sanal para)

```ts
const wallet = await Monaryo.getWallet();
wallet.balances.forEach((item) => console.log(item.name, item.balance));

try {
  const result = await Monaryo.spendCurrency({ currency: 'gems', amount: 50, reference: 'sword_of_dawn' });
  console.log(result.balance); // harcamadan sonraki bakiye
} catch (error) {
  if (!isMonaryoError(error)) throw error;
  if (error.code === 'insufficient_balance') openGemStore();
  else pendingKey = error.idempotencyKey; // sonuç belirsizse aynı anahtarla yineleyin
}

let page = await Monaryo.getWalletTransactions({ currency: 'gems', limit: 50 });
if (page.nextCursor) page = await Monaryo.getWalletTransactions({ currency: 'gems', limit: 50, cursor: page.nextCursor });
```

- Bakiyeler önbelleğe alınmaz; ağ yoksa hata döner. Satın almadan sonra `getWallet()` çağrısını satın alma sonucunda ya da `CustomerInfo` dinleyicisinde yineleyin.
- `spendCurrency` her çağrıda bir `Idempotency-Key` üretir ve `429`/`502`/`503`/`504` ile ağ hatalarındaki otomatik denemelerde aynısını gönderir. Harcama çevrimdışı kuyruğa alınmaz; gösterilecek bakiye yalnız sunucu yanıtıdır.
- Sonuç belirsiz kalırsa aynı girdiyi `MonaryoError.idempotencyKey` ile ve **kimlik değişmeden** yineleyin (anahtar sunucuda abone kimliğine bağlıdır); harcama en çok bir kez uygulanır.
- Tutar 1–1.000.000.000 arası tamsayıdır; geçersiz girdi istek gönderilmeden `validation_failed` ile reddedilir. Sunucu kodları: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`, `balance_limit_exceeded`.
- `reason` açık bir kümedir: `purchase`, `grant`, `spend`, `refund`, `adjustment`, `expire`; bilinmeyen değer ham haliyle korunur. Yanıt imzasının sonucu `verification` alanındadır.
- `Number.MAX_SAFE_INTEGER` değerini aşan bakiye yuvarlanmaz, `unexpected_response` ile reddedilir.
- Web'de çağrılar `@monaryo/sdk` ile yapılır; cüzdan `@monaryo/sdk` 1.1.0'dadır.

## Plan değişimi (yükseltme ve düşürme)

```ts
await Monaryo.changeSubscription(annual);
// Kipi kendiniz seçin; birden fazla etkin abonelik varsa eskisini de bildirin:
await Monaryo.changeSubscription(annual, { replacementMode: 'deferred', oldProductId: 'premium_monthly' });
```

- **Google Play:** eski satın alma jetonu cihazdan otomatik bulunur. Sunucu eski aboneliği kapatır, haklar çakışmaz. Dönem
  sonuna ertelenen değişimde dönen `CustomerInfo` o ana dek eski ürünü gösterir. Değiştirilecek abonelik yoksa
  `no_active_subscription`, birden fazlaysa ve eski ürün verilmediyse `validation_failed` döner.
- **App Store:** değişimi abonelik grubu yönetir: yükseltme hemen, düşürme dönem sonunda geçerli olur; farklı gruplarda iki
  abonelik birlikte sürer. Değişim kipi ve eski ürün yok sayılır.
- **Web:** Test Store kapalıyken `unsupported_platform`; plan, ödeme sağlayıcısının yönetim sayfasından değiştirilir.
- **Test Store:** olağan test satın alması yapılır.

| Kip | Ne olur |
|---|---|
| `automatic` (varsayılan) | Birim zamandaki fiyat artıyorsa `charge_prorated_price`, düşüyorsa `deferred`, karşılaştırılamıyorsa `with_time_proration`, ön ödemeli plana geçişte `charge_full_price`. Aynı aboneliğin temel planları arasında Play Console'daki ayar geçerlidir |
| `with_time_proration` | Hemen geçer; kalan değer yeni planın süresine eklenir |
| `charge_prorated_price` | Hemen geçer; fiyat farkı alınır, yenileme tarihi değişmez (yalnız yükseltme) |
| `without_proration` | Hemen geçer; yeni fiyat sonraki yenilemede alınır |
| `charge_full_price` | Hemen geçer ve tam fiyat alınır; kalan değer süre olarak eklenir |
| `deferred` | Yeni plan dönem sonunda başlar |

## Gözlemci kipi

Kendi satın alma kodunuzu koruyup Monaryo'yu yalnız kayıt, hak ve raporlama için kullanmak isterseniz:

```ts
await Monaryo.configure({ apiKey: 'mpk_…', observerMode: true });

// Kendi satın alma kodunuz tamamlanınca, işlemi bitirmeden önce:
await Monaryo.recordPurchase({
  productId: 'com.acme.premium.annual',
  transactionId, // iOS
  purchaseToken, // Android
});
```

- SDK işlemi bitirmez, onaylamaz (acknowledge) ve tüketmez; sunucu da Play onayını size bırakır. Play, üç gün içinde
  onaylanmayan satın almayı iade eder.
- Tüketilebilir ürünü `recordPurchase` başarıyla döndükten **sonra** bitirin ya da tüketin; bitirilen ürün cihazda bulunamaz.
- Bu sürümün ilk açılışında bir kez `syncPurchases()` çağırarak var olan aboneleri aktarın.
- Satın alma, plan değişimi ve hazır paywall `observer_mode_enabled` verir. `recordPurchase` kip kapalıyken `observer_mode_required`
  verir. `observerMode`, `useTestStore` ile birlikte kullanılamaz.
- Web'de karşılığı yoktur: web ödemesini Monaryo başlatır ve kaydeder. `observerMode` yok sayılır, `recordPurchase` `unsupported_platform` verir.

## Yerleşimler (placement)

Aynı uygulamanın farklı yerlerinde (ör. ilk açılış, ayarlar) hangi teklifin ve paywall'un gösterileceğini konsoldan seçin:

```ts
const offerings = await Monaryo.getOfferings({ placement: 'onboarding' });
await Monaryo.presentPaywall({ placement: 'onboarding' });
```

Geçerli teklif, konsolda bu yerleşime atanmış tekliftir. Son başarılı yanıt yerleşim başına saklanır (en çok 20) ve ağ yoksa
kullanılır; önbelleği olmayan yerleşim genel teklife düşmez. Paywall olayları yerleşimle birlikte raporlanır. Yerleşimsiz
çağrılar eskisi gibi çalışır.

## Karşılama akışları (onboarding flows)

Konsolda yayınlanan karşılama akışını tam ekran gösterir (1.3.0; iOS MonaryoSwift, Android `com.monaryo`, web `@monaryo/sdk` `presentFlow`):

```ts
const result = await Monaryo.presentFlow('onboarding', {
  onRequestNotifications: () => requestNotificationPermission(), // kendi izin isteğiniz; boolean döndürür
});
switch (result.status) {
  case 'completed':
    console.log(result.answers);       // { goal: ['fitness'] }
    break;
  case 'dismissed':
    break;
  case 'error':
    console.warn(result.error?.code);  // ör. flow_not_found; uygulama kendi ilk ekranıyla sürer
    break;
}
```

Ekran ve yanıt olaylarını (`flow_viewed`, `flow_screen_viewed`, `flow_answer`, `flow_completed`, `flow_dismissed`) SDK gönderir.
Bir soru öznitelik anahtarı tanımlıyorsa yanıtı sunucu abone özniteliği olarak yazar; ayrı `setAttributes` çağrısı gerekmez.
SDK bildirim izni istemez: akıştaki `requestNotifications` eyleminde `onRequestNotifications` çağrılır, verilmezse akış hemen sürer.
SDK'nın tanımadığı bileşen türleri atlanır; `showPaywall` eylemi yerleşimin paywall'unu açar.
İndirme ve gösterim hataları fırlatılmaz, `status: 'error'` sonucu olur; geçersiz `flowId` `validation_failed` fırlatır.
Bağlantılar iOS ve Android'de sistem tarayıcısında, web'de yeni sekmede açılır.

Akışı kendiniz çizmek ya da göstermeden önce yayında olduğunu denetlemek için yalnız belgeyi indirin (1.4.2):

```ts
const flow = await Monaryo.getFlow('onboarding'); // { id, version, document }
```

iOS ve Android'de belge sunucunun gönderdiği haliyle, web'de `@monaryo/sdk` `getFlow` sonucu olarak gelir (`renderFlow` ile çizilebilir).
Önbelleğe alınmaz; akış yayında değilse `flow_not_found`, ağ yoksa `network_error` ile `MonaryoError` fırlatır.

## Amazon Appstore

Fire tablet, Fire TV ve Amazon Appstore'dan dağıtılan Android yapıları için isteğe bağlı destek (Amazon Appstore SDK 3.0.9).
Varsayılan mağaza Google Play'dir. Amazon ve Google Play için ayrı yapı çıkarın; mağaza yapılandırmayla seçilir, cihazdan tahmin
edilmez. **iOS'ta ve web'de Amazon Appstore yoktur.** iOS ve web'de `android.store` yok sayılır, `recordAmazonPurchase` `unsupported_platform` verir.

1. `android/gradle.properties` dosyasına ekleyin. Ayar yokken pakete Amazon'dan hiçbir şey girmez:

   ```properties
   monaryoAmazon=true
   ```
2. `AppstoreAuthenticationKey.pem` dosyasını indirin (Amazon Developer Console > My Apps > uygulama > Additional information > **View public key**) ve `android/app/src/main/assets/` altına koyun. Dosya yoksa Amazon satın almayı başlatmaz; logcat `DATA_AUTH_KEY_LOAD_FAILURE` yazar.
3. Monaryo konsolunda Amazon SKU'larını ürün olarak ekleyip paketlere bağlayın (abonelikte dönem SKU'su) ve paylaşılan anahtarı girin: `docs/amazon-appstore.md`.
4. Mağazayı yapılandırmada seçin:

```ts
await Monaryo.configure({ apiKey: 'mpk_…', android: { store: 'amazon' } });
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
- **Plan değişimi:** yalnız `automatic` (hemen) ve `deferred` (dönem sonunda); öteki kipler `validation_failed`. Amazon bu özelliği seçilmiş iş ortaklarına
  Amazon temsilcisi üzerinden açar; açık değilse `billing_unavailable`.
- **Teklifler:** deneme ve tanıtım fiyatı uygun kullanıcıya kendiliğinden uygulanır. Teklif seçerek satın alma ve teklif kodu
  `offer_not_supported` verir.
- **Gözlemci kipi:** Amazon SDK'sı ve dinleyicisi uygulamanındır, `monaryoAmazon` ayarı gerekmez. Fişi
  `Monaryo.recordAmazonPurchase({ receiptId, amazonUserId, priceMicros, currency })` ile bildirin, `notifyFulfillment`'ı başarılı yanıttan sonra
  kendiniz çağırın. Geri yükleme ve `syncPurchases` bu kipte `observer_mode_enabled` verir; paketler fiyatsız gelir.
- **Yönetim:** Amazon abonelik yönetim adresi vermez. Customer Center, aboneliğin Amazon hesabından yönetildiğini yazar.

Sınama: cihaza Amazon App Tester kurun, Developer Console'dan indirdiğiniz `amazon.sdktester.json` dosyasını `/sdcard/` altına kopyalayın
ve sandbox kipini açın. App Tester fişini yalnız Monaryo'daki **sandbox** uygulaması kabul eder.

```bash
adb push amazon.sdktester.json /sdcard/amazon.sdktester.json
adb shell setprop debug.amazon.sandboxmode debug   # kapatmak için: none
```

## İmzalı yanıtlar (trusted entitlements)

```ts
const info = await Monaryo.getCustomerInfo();
if (info.verification === 'failed') {
  // yanıt ağda değiştirilmiş olabilir; hassas içeriği açmayın
}
```

- Doğrulama yerel SDK'larda (iOS CryptoKit, Android Tink, web Web Crypto) yapılır. Her `/sdk/v1` isteğinde rastgele
  `X-Monaryo-Nonce` gönderilir ve Ed25519 yanıt imzası doğrulanır (sözleşme 3.7).
- `informational`: sonuç `CustomerInfo.verification` alanına yazılır (`notRequested | verified | failed`), haklar yine
  döner. `enforced`: güvenilmez yanıt `signature_verification_failed` hatası verir ve önbellek güncellenmez.
  Yalnız doğrulanamayan `429`/`5xx` yanıtları gövdesi okunmadan geçici sunucu hatası olur.
  `disabled`: doğrulama yapılmaz, sonuç `notRequested`.
- Anahtarlar `signingPublicKeys` ile gömülür ya da ilk kullanımda `GET /sdk/v1/keys` ile alınıp cihazda saklanır.

## Sunucuya ulaşılamazken geçici hak

Satın alma tamamlandığında Monaryo sunucusuna ulaşılamıyorsa (ağ hatası ya da `5xx`) SDK, App Store ya da Google Play işlemini cihazda doğrulayıp hakkı
geçici olarak açar. `purchase` hata vermez ve dönen hakta `isProvisional` `true` olur: cihazda doğrulandı, sunucu henüz onaylamadı.

```ts
await Monaryo.configure({ apiKey: 'mpk_ornek_anahtar', offlinePurchaseAccess: true }); // false: kapalı

if (info.hasProvisionalEntitlements) showPendingNote(); // "satın almanız onaylanıyor" notu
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
- Amazon Appstore ve web'de yoktur: cihazda doğrulanabilen mağaza işlemi bulunmaz.

Kuralların tamamı: [sözleşme 7.7](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

## Apple Ads kaynağı

İndirmenin hangi Apple Ads kampanyasından geldiğini müşteri kaydına yazar. Yalnız siz çağırınca çalışır; SDK kendiliğinden jeton toplamaz.

```ts
const status = await Monaryo.collectAppleAdsAttribution(); // 'pending' | 'attributed' | 'not_attributed' | 'unknown'
```

- İlk açılışta bir kez çağırın. Sonuç genellikle birkaç saniyede sunucuda yazılır; sonucu bilinen müşteride yeni istek Apple'a gitmez.
- Müşterinin `$appleAds…` özniteliklerinde kampanya, reklam grubu, anahtar kelime ve reklam **kimlikleri** görünür; kitlelerde ve kaynak
  kırılımında kullanılır. Adlar Apple Ads hesabının bağlanmasını ister ve bu sürümde yoktur.
- App Tracking Transparency izni gerekmez; izin verilmişse Apple etkileşim tarihini de gönderir. Verinin kullanımını App Privacy
  yanıtlarınızda siz bildirirsiniz.
- iOS 14.3 ve macOS 11.1 gerekir. Jeton alınamazsa `apple_ads_unavailable` döner. iOS dışında `unsupported_platform` döner.

Ayrıntı: [sözleşme 3.15](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

## Teklifler

```ts
import { Monaryo, isMonaryoError } from '@monaryo/capacitor';

const offers = await Monaryo.getOffers();                 // ya da getOffers({ productId: 'com.acme.premium.annual' })
const pkg = (await Monaryo.getOfferings()).current?.annual;
const promo = offers.find((o) => (o.kind === 'promotional' || o.kind === 'developer_offer') && o.isEligible);
if (pkg && promo) {
  await Monaryo.purchasePackage(pkg, { offer: promo });   // iOS: promotional / win_back, Android: developer_offer
}

const code = offers.find((o) => o.kind === 'offer_code' && o.isEligible);
await Monaryo.presentOfferCodeRedemption(code ? { offer: code } : {}); // iOS'ta teklifsiz de açılır
```

- Teklif yerel tarafta kimliğiyle (`store`, `kind`, `productId`, `offerIdentifier`) son `getOffers` listesinden, yoksa
  sunucudan yeniden bulunur; uygunluk ve kod bilgisi JS'ten kabul edilmez.
- Apple promosyon teklifinin imzası `POST /sdk/v1/offers/sign` ile alınır (önbelleğe alınmaz); win-back iOS 18+ ister.
- `offer_code` satın alma değildir: `purchasePackage` ile verilirse `offer_not_supported`. Android ve web'de
  `presentOfferCodeRedemption` bir `offer_code` teklifi ister (adres `redemptionUrl`, Google'da yoksa
  `https://play.google.com/redeem?code=<kod>`).

## Test Store

```ts
await Monaryo.configure({ apiKey: 'mpk_ornek_anahtar', useTestStore: true }); // ÖRNEK anahtar
const pkg = (await Monaryo.getOfferings()).current!.annual!;
console.log(pkg.product.isTestStoreProduct, pkg.product.hasPrice); // true, false
const { customerInfo } = await Monaryo.purchasePackage(pkg);       // POST /sdk/v1/test-store/purchases
await Monaryo.restorePurchases();                                  // sunucudan zorla yenileme
```

- Gerçek mağaza çağrılmaz; Test Store konsolda uygulama başına açılmış olmalıdır (kapalıysa `test_store_disabled`).
- Test Store ürününde fiyat yoktur: `hasPrice` `false`, `price`/`priceMicros` `0`, `priceString` boş, `currencyCode`
  `null`, başlık ürün kimliğidir. Fiyatı göstermeden önce `hasPrice` denetleyin.
- Abonelik dönemi paket kimliğinden türetilir (`$annual` `P1Y` … `$weekly` `P1W`). Test Store teklifle satın almayı
  desteklemez (`offer_not_supported`). Web'de Test Store açıkken satın alma ve geri yükleme çalışır.

## Web ödemesi (Stripe, Paddle, iyzico)

Capacitor uygulamanızın **web** sürümünde `purchasePackage`, konsolda bağladığınız ödeme sağlayıcısının sayfasını açar.
iOS ve Android'de web ödemesi hiçbir zaman başlatılmaz: dijital ürünler için mağazanın kendi satın alması kullanılır.

```ts
await Monaryo.configure({ apiKey: 'mpk_…', web: { checkout: 'redirect' } });

const resumed = await Monaryo.resumeCheckout();            // ödeme sayfasından dönüş; iOS/Android'de null
if (resumed?.status === 'completed') unlock(resumed.purchase!.customerInfo);

await Monaryo.purchasePackage(pkg, { web: { checkout: 'popup', buyer: { email: 'ada@example.com' } } });
```

- `redirect` (varsayılan) aynı sekmede gider; sayfa değiştiği için Promise sonuçlanmaz, sonuç dönüşte `resumeCheckout()` ile
  alınır. `popup` yeni pencere açıp sonucu bekler; pencere engellenirse aynı sekme kullanılır. `web.openCheckoutUrl`
  verilirse (ör. Electron) adresi siz açarsınız, SDK sonucu bekler.
- Web'de yalnız web fiyatı olan paketler listelenir; `product` gerçek fiyatı, `webProduct` sağlayıcıyı ve deneme süresini taşır.
- Dönüş adreslerinin kökeni konsoldaki izinli listede olmalıdır. Dönüş adresine gelinmesi ödeme kanıtı değildir; sonuç
  sunucudan okunur. Yarım kalan ya da ağ hatası alan ödeme yinelenince yeni oturum açılmaz.
- iyzico alıcı bilgisi ister; eksikler `buyer_required` hatasının `fields` alanındadır.
- Kupon (1.5.0): `purchasePackage(pkg, { web: { couponCode: 'YAZ25' } })`; uygulanamayan kupon `coupon_…` kodlu hata verir.
- `presentCustomerCenter({ getWebManagementUrl })` web aboneliğinin yönetim adresini sunucunuzdan alır. Adres yalnız gizli
  anahtarla oluşturulur (`@monaryo/sdk/server` `createManagementSession`); **gizli anahtarı (`msk_`) uygulamaya koymayın**.

## Hazır paywall ve Customer Center

```ts
const paywall = await Monaryo.presentPaywall();            // ya da presentPaywall({ offeringId: 'spring' })
switch (paywall.result) {
  case 'purchased':
  case 'restored':
    console.log(paywall.customerInfo?.activeEntitlements);
    break;
  case 'cancelled':
    break;
  case 'error':
    console.warn(paywall.error?.code);                     // ör. paywall_not_available, presentation_unavailable
    break;
}

const center = await Monaryo.presentCustomerCenter({ supportEmail: 'destek@ornek.com', locale: 'tr-TR' });
// center.result: 'restored' (ekran açıkken geri yükleme yapıldıysa) | 'cancelled' | 'error'
```

- iOS: MonaryoSwift `PaywallViewController` / `CustomerCenterViewController`, Capacitor'ın görünüm denetleyicisinden
  (zaten bir ekran sunuluyorsa en üsttekinden) modal gösterilir; aşağı kaydırarak kapatma `cancelled` sayılır.
- Android: `Monaryo.presentPaywall` / `Monaryo.presentCustomerCenter` (tam ekran `MonaryoPresentationActivity`).
- 1.4.0 ile konsolda (Satın Alma Kurulumu → Müşteri merkezi) açılan iptal ve iade akışı da bu ekranda çalışır: neden anketi, uygun teklif, mağazanın ekranı. Ek kod gerekmez.
- Web: `@monaryo/sdk` `renderPaywall` / `renderCustomerCenter`, sayfanın üstünde tam ekran bir kaplama
  (`role="dialog"`, `aria-modal`, odak ve kaydırma kilidi) içinde çizilir. Paywall CTA'sı web fiyatı olan
  paketi ödeme sağlayıcısıyla (Test Store açıkken Test Store'da) satın alır; teklifte web fiyatı yoksa kaplama kapanır ve
  `result: 'error'` (`store_not_available`) döner.
  "Geri yükle" web'de bilgiyi sunucudan yeniler. Web'de iade eylemi yoktur.
- Satın alma, geri yükleme ya da kapatmada ekran kapanır ve sonuç bir kez döner. Ekran gösterilemezse (teklif ya da
  paywall yok, etkin pencere/Activity yok) promise reddedilmez; `result: 'error'` ve `error` (`MonaryoError`) döner.
  `configure` çağrılmadıysa `not_configured` ile reddedilir.
- Customer Center metinleri 30 dildedir (`locale` verilmezse cihaz dili; bölge eki atılır, listede olmayan dil İngilizceye düşer);
  açık/koyu tema ve erişilebilirlik yerel SDK'lardan gelir. `supportUrl` yalnız `https` olabilir.

Geri sayım, video, karusel, plan sekmeleri, koşullu görünürlük ve çıkış teklifi (1.4.0) konsolda ayarlanır; uygulamada kod gerekmez.
Çıkış teklifi gösterilirse sonuç ikinci ekran kapanınca döner. Çıkış anketi (1.5.0) de konsolda ayarlanır: belgede `exitSurvey` varsa
yerel paywall (iOS, Android) ve web'deki DOM paywall'u satın almadan kapatılınca "neden?" sorusunu sorar ve `paywall_survey_response`
olayını gönderir; sonuç anket kapanınca bir kez döner. Metinlerde `{{custom.ad}}` kullanıyorsanız değerlerini
paywall'u göstermeden önce verin; verilmeyende belgenin varsayılan metni yazılır. Değerler düz metindir (en çok 200 karakter),
yalnız bellekte tutulur, sunucuya gönderilmez ve `logOut` ile silinir:

```ts
await Monaryo.setPaywallVariables({ firstName: 'Ada', plan: 'pro' });
```

## 1.4.0

Bu bölümdeki API, MonaryoSwift ve Monaryo Android 1.4.0 ile gelen özelliklerin karşılığıdır.

### Satın alma hata nedeni: `failureReason` ve `storeCode`

Mağaza kaynaklı hatalarda `MonaryoError.failureReason` platformdan bağımsız nedeni (sözleşme 7.5), `MonaryoError.storeCode`
mağazanın ham kodunu taşır. `code` değerleri değişmedi; mağaza dışı hatalarda iki alan da `null`'dır. Web'de alanlar `@monaryo/sdk` 1.4.0 ve sonrasında dolar.

```ts
import { Monaryo, PurchaseFailureReason, isMonaryoError } from '@monaryo/capacitor';

try {
  await Monaryo.purchasePackage(pkg);
} catch (error) {
  if (!isMonaryoError(error)) throw error;
  switch (error.failureReason) {
    case PurchaseFailureReason.Cancelled: break;                    // hata göstermeyin
    case PurchaseFailureReason.Pending: break;                      // hak sonra açılır
    case PurchaseFailureReason.NetworkError: showRetry(); break;
    case PurchaseFailureReason.ProductAlreadyOwned: await Monaryo.restorePurchases(); break;
    default: report(error.code, error.storeCode);                   // ör. 'SERVICE_UNAVAILABLE(2)', 'StoreKitError.networkError'
  }
}
```

Nedenler: `cancelled`, `pending`, `network_error`, `store_unavailable`, `billing_unavailable`, `insufficient_funds`, `feature_not_supported`,
`product_not_available`, `product_already_owned`, `product_not_owned`, `offer_not_eligible`, `offer_invalid`, `not_entitled`,
`developer_error`, `store_problem`. Yeni nedenler eklenebilir; tanımadığınız değeri `store_problem` gibi ele alın.

### Günlük düzeyi

```ts
await Monaryo.setLogLevel('debug'); // 'none' | 'error' | 'warn' (varsayılan) | 'info' | 'debug'
```

`configure` çağrısından önce de kullanılabilir. iOS'ta `os.Logger` (alt sistem `com.monaryo.sdk`), Android'de Logcat
(`Monaryo` etiketi) kullanılır; iletiler anahtar, jeton ya da kişisel veri içermez. Web'de düzey `@monaryo/sdk`'ya iletilir (`Monaryo.logLevel`); kurulu `@monaryo/sdk` 1.4.0'dan eskiyse çağrı
sessizce geçmez, `unsupported_platform` verir.

### Geri yükleme: `syncWithAppStore`

```ts
await Monaryo.restorePurchases({ syncWithAppStore: true });
```

Yalnız iOS: önce `AppStore.sync()` çağrılır. Kullanıcıdan App Store parolası istenebildiği için varsayılan `false`'tur;
yalnız kullanıcı "geri yükle" düğmesine bastığında ve beklenen satın alma görünmüyorsa açın. Parola ekranı kapatılırsa
`purchase_cancelled` fırlatılır. Android'de ve web'de yok sayılır; `syncPurchases()` bu seçeneği hiç kullanmaz.

### Play uygulama içi iletileri

```ts
await Monaryo.showInAppMessages(); // ana ekran öne geldiğinde
```

Android'de Play'in işlemle ilgili iletilerini (ör. ödemesi reddedilen abonelik için ödeme yöntemini düzeltme şeridi) etkin
Activity'de gösterir; etkin Activity yoksa `presentation_unavailable` verir. Kullanıcı ödemeyi düzeltirse `CustomerInfo`
dinleyicisi tetiklenir. Web'de karşılığı yoktur: çağrı bir şey yapmadan çözülür.

**App Store iletileri (iOS 16+, 1.4.2).** StoreKit ödeme sorunu, fiyat artışı onayı ve win-back iletilerini uygulama öne gelince
kendisi gösterir. İletinin uygunsuz bir anda açılmasını önlemek için `configure` sonrasında bir kez `await Monaryo.deferStoreMessages()`
çağırın; iletiler bekletilir ve `showInAppMessages()` iOS'ta bekleyenleri gösterir. `deferStoreMessages()` Android'de ve web'de bir şey yapmaz.

### App Store'dan başlatılan satın alma (purchase intent, yalnız iOS 16.4+)

Kullanıcı App Store ürün sayfasındaki tanıtılan bir ürüne ya da win-back teklifine dokunduğunda çağrılır:

```ts
await Monaryo.configure({
  apiKey: 'mpk_…',
  onPurchaseIntent: async (intent) => {
    // intent: { productIdentifier, winBackOfferIdentifier }
    return isSignedIn() ? 'purchaseNow' : 'defer';
  },
});

// Ertelenen satın almayı uygun anda (ör. oturum açıldıktan sonra) başlatın:
const { customerInfo } = await Monaryo.purchaseIntent('com.acme.premium.annual');
```

Model: köprü kararı **bekler**. Yerel SDK'nın işleyicisi JS'e bir olay gönderir, dinleyicinin döndürdüğü değer (ya da
çözülen promise) köprüyle yerel SDK'ya iletilir.

- `'purchaseNow'`: SDK satın alma ekranını hemen açar, işlemi Monaryo'da doğrular ve tamamlar.
- `'defer'`: SDK bir şey yapmaz; satın alma `purchaseIntent(productIdentifier)` ile başlatılır. Ertelenen satın alma
  başarıyla tamamlanana dek yerel katmanda tutulur; uygulama yeniden başlatılırsa kaybolur. Ertelenmiş satın alma yoksa
  `purchaseIntent` `product_not_available` verir.
- `onPurchaseIntent` verilmezse yerel varsayılan korunur: SDK satın almayı hemen tamamlar. Dinleyici hata fırlatır ya da
  geçersiz bir değer döndürürse `'purchaseNow'` sayılır. Dinleyici yanıt vermediği sürece satın alma başlamaz.
- Gözlemci kipinde ve Test Store'da SDK bu satın almaları dinlemez. Android'de ve web'de dinleyici çağrılmaz, `purchaseIntent`
  `unsupported_platform` verir.

### `appAccountToken` ve `obfuscatedAccountId`

Gözlemci kipinde satın almayı kendi kodunuzla yapıyorsanız, işlemi aboneye bağlayan değerleri (sözleşme 7.6) bu
işlevlerle üretin; SDK kendi satın almalarında bunları kendisi gönderir.

```ts
import { appAccountToken, obfuscatedAccountId } from '@monaryo/capacitor';

appAccountToken('user_42');     // '573baabb-5ca4-5a23-b3a1-18d027eadd8d' (StoreKit appAccountToken)
obfuscatedAccountId('user_42'); // '573baabb5ca42a23f3a118d027eadd8dc9bed70e40708a1b1ed9410b00feed0e' (Play obfuscatedAccountId)
```

İkisi de eşzamanlıdır ve ağa çıkmaz (SHA-256 paketin içinde hesaplanır).

### Satın alma denemesi olayları

Satın alma ve geri yükleme denemelerinin sonucunu (`purchase_completed`, `purchase_cancelled`, `purchase_pending`,
`purchase_failed`, `restore_completed`, `restore_failed`; sözleşme 3.6.1) alttaki SDK (MonaryoSwift, com.monaryo, web'de `@monaryo/sdk`) kendisi
gönderir. Bu paket ayrıca olay göndermez; uygulamanın da göndermesi gerekmez.

## Platform davranışı

| Yöntem | iOS | Android | Web |
|---|---|---|---|
| `getCustomerInfo`, `logIn`, `logOut`, `setAttributes`, kimlik | MonaryoSwift | com.monaryo | @monaryo/sdk |
| `getOfferings` | StoreKit fiyatlarıyla | Play fiyatlarıyla | Yalnız web fiyatı olan paketler, gerçek fiyatla; Test Store'da fiyatsız paketler |
| `purchasePackage` | StoreKit 2 | Play Billing | Ödeme sağlayıcısının sayfası ya da Test Store; web fiyatı yoksa `store_not_available` |
| `resumeCheckout` | `null` | `null` | Ödeme sayfasından dönüşün sonucu |
| `restorePurchases` | StoreKit 2 | Play Billing | Sunucudan zorla yenileme |
| `purchasePackage(pkg, { offer })` | Apple `promotional`, `win_back` | Google `developer_offer` | `offer_not_supported` |
| `getOffers` | MonaryoSwift | com.monaryo | @monaryo/sdk |
| `presentOfferCodeRedemption` | App Store kod ekranı | `redemptionUrl` (Play) | `redemptionUrl` (yeni sekme) |
| `presentPaywall`, `presentCustomerCenter`, `presentFlow` | UIKit modal | `MonaryoPresentationActivity` | DOM kaplaması |
| Test Store (`useTestStore`) | Var | Var | Var |
| `syncPurchases` | Geri yüklemeyle aynı | Geri yüklemeyle aynı | Sunucudan zorla yenileme |
| `setPushToken`, `setAdvertisingId` | `$apnsTokens`, `$idfa` | `$fcmTokens`, `$gpsAdId` | `unsupported_platform` |
| `setAttConsentStatus` | `$attConsentStatus` | `unsupported_platform` | `unsupported_platform` |
| `setLogLevel` | `Monaryo.logLevel` (os.Logger) | `Monaryo.logLevel` (Logcat) | `@monaryo/sdk` 1.4.0+ `Monaryo.logLevel`; eski sürümde `unsupported_platform` |
| `restorePurchases({ syncWithAppStore })` | Önce `AppStore.sync()` | Yok sayılır | Yok sayılır |
| `showInAppMessages` | Bekletilen App Store iletileri (16+) | Play uygulama içi iletileri | Bir şey yapmadan çözülür |
| `deferStoreMessages` | App Store iletilerini bekletir (16+) | Bir şey yapmadan çözülür | Bir şey yapmadan çözülür |
| `getFlow` | MonaryoSwift `getFlow`; belge olduğu gibi | `Monaryo.getFlow`; belge olduğu gibi | `@monaryo/sdk` `getFlow` |
| `onPurchaseIntent`, `purchaseIntent` | StoreKit `PurchaseIntent` (16.4+) | Çağrılmaz; `unsupported_platform` | Çağrılmaz; `unsupported_platform` |

## Hata kodları

Bütün hatalar `MonaryoError` tipindedir: `code`, `status` (yalnız sunucu hatalarında), `traceId`, `detail`,
`fields`, `nativeCode` (eşleme öncesi yerel kod), `failureReason` ve `storeCode` (mağaza hatalarında; bkz.
[1.4.0](#1-4-0)), `userCancelled`, `isRetryable`.

Sunucu kodları (sözleşmeyle birebir): `invalid_api_key`, `public_key_not_allowed`,
`validation_failed`, `subscriber_not_found`, `store_verification_failed`, `store_not_configured`,
`store_unavailable`, `product_not_configured`, `environment_mismatch`, `rate_limited`, `transaction_not_found`,
`entitlement_not_found`, `store_action_unsupported`, `subscription_not_active`, `approval_required`, `invalid_nonce`,
`offer_not_found`, `offer_not_eligible`, `test_store_disabled`,
`insufficient_balance`, `idempotency_key_reused`, `client_spend_disabled`, `currency_not_found`, `balance_limit_exceeded`, `redemption_code_invalid`,
`redemption_code_expired`, `redemption_code_used`,
`return_url_not_allowed`, `buyer_required`, `already_subscribed`, `web_payments_not_configured`, `checkout_not_found`,
`checkout_in_progress`, `checkout_rejected`.

| Kod | Anlamı | Birleştirilen yerel kodlar |
|---|---|---|
| `purchase_cancelled` | Kullanıcı satın almayı iptal etti ya da web ödemesinden vazgeçti | Swift/Kotlin `purchase_cancelled` |
| `payment_pending` | Ödeme onay bekliyor | Swift `payment_pending`, Kotlin `purchase_pending` |
| `purchase_in_progress` | Başka bir satın alma sürüyor | — |
| `product_not_available` | Paket/ürün mağazada yok | Swift/Kotlin `product_not_available` |
| `product_already_owned` | Ürün zaten sahipli (Android) | Kotlin `product_already_owned` |
| `store_error` | Mağaza hatası | Swift `store_error`, Kotlin `store_problem` |
| `store_not_available` | Mağaza/Billing kullanılamıyor ya da paketin web fiyatı yok | Kotlin `billing_unavailable` |
| `network_error` | Ağ hatası / zaman aşımı | Swift/Kotlin `network_error`, `timeout` |
| `unexpected_response` | Yanıt çözülemedi | Swift `decoding_failed`, Kotlin `invalid_response` |
| `configuration_error` | Geçersiz yapılandırma | Swift `invalid_configuration` |
| `secret_key_not_allowed` | `msk_` anahtarı verildi | — |
| `invalid_app_user_id` | `appUserId` biçimi geçersiz | Swift/Kotlin `invalid_app_user_id` |
| `not_configured` | `configure` çağrılmadı | — |
| `native_module_unavailable` | Yerel eklenti yok (`npx cap sync` yapılmadı) | Capacitor `UNIMPLEMENTED`, `UNAVAILABLE` |
| `unsupported_platform` | İşlem bu platformda yok (ör. web'de `setPushToken`) | — |
| `observer_mode_enabled` | SDK gözlemci kipinde; satın almayı kendi kodunuzla yapıp bildirin | — |
| `observer_mode_required` | Satın alma bildirimi yalnız gözlemci kipinde kullanılır | — |
| `no_active_subscription` | Android: değiştirilecek etkin abonelik yok | — |
| `signature_verification_failed` | Yanıt imzası doğrulanamadı (`enforced`) | Swift/Kotlin/JS aynı kod |
| `offer_not_supported` | Teklif bu platformda ya da bu yolla kullanılamaz | Swift/Kotlin aynı kod |
| `offer_not_eligible` | Abone teklif için uygun değil | Sunucu, Swift, Kotlin, JS aynı kod |
| `flow_not_found` | Akış yayında değil ya da bulunamadı (`presentFlow` sonucunda `error`) | Sunucu, Swift, Kotlin aynı kod |
| `presentation_unavailable` | Sistem ekranı/modal gösterilemedi | Swift aynı kod |
| `paywall_not_available` | Teklifte gösterilebilecek paywall yok | Swift `paywall_unavailable`, Kotlin `paywall_not_available` / `paywall_no_packages`, JS `paywall_not_found` / `paywall_no_packages` |
| `unsupported_paywall_schema` | Paywall şema sürümü desteklenmiyor | Swift/Kotlin/JS aynı kod |
| `invalid_paywall` | Paywall belgesi bozuk | Swift/Kotlin `invalid_paywall`, JS `invalid_paywall_document` |
| `unknown_error` | Sınıflandırılamayan hata | Kotlin `unknown_error` |

## Gizlilik bildirimi (iOS)

Apple'ın `PrivacyInfo.xcprivacy` dosyası SwiftPM'de `MonaryoCapacitor_MonaryoSwift.bundle`, CocoaPods'ta
`MonaryoCapacitor_Privacy.bundle` ile uygulamaya girer. Bildirilen veri türleri ve sizin eklemeniz gereken isteğe
bağlı öznitelikler [MonaryoSwift README](https://github.com/monaryo/monaryo/blob/main/sdks/swift/README.md#gizlilik-bildirimi-privacy-manifest) tablosundadır.

## Geliştirme

```sh
npm install            # yerel SDK aynalarını da üretir (prepare)
npm run verify         # ayna denetimi + tsc + eslint + jest + build
npm run verify:ios     # Swift paketinin iOS derlemesi (xcodebuild)
# Swift köprü testleri (XCTest), herhangi bir iOS simülatörüyle:
xcodebuild test -scheme MonaryoCapacitor -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
```

Yerel kaynaklar tek doğruluk kaynağı olan `sdks/swift` ve `sdks/android` klasörlerinden `npm run sync-native` ile
`ios/vendor` ve `android/vendor` altına **değiştirilmeden aynalanır** (Android'de Kotlin kaynaklarının yanında `res`
ve `AndroidManifest.xml` de; modülün manifesti aynadaki SDK manifestidir); `npm run check-native` SHA-256 ile birebir
aynı olduklarını doğrular.

```sh
# Android köprü birim testleri ve örnek uygulama derlemesi (JDK 21+):
cd example-app && npm run build && npx cap sync && cd android && ./gradlew assembleDebug :monaryo-capacitor:testDebugUnitTest
```

Örnek uygulama `example-app/` altındadır (`npm install && npm run build && npx cap sync`).
