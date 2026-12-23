# @monaryo/react-native

English: [README.en.md](README.en.md)

Monaryo abonelik ve hak (entitlement) yönetimi için React Native / Expo SDK'sı. Yerel katmanda
Monaryo'nun kendi SDK'larını kullanır: iOS'ta **MonaryoSwift** (StoreKit 2), Android'de **com.monaryo**
(Google Play Billing 8.3.0). Köprü, React Native New Architecture **Turbo Module**'üdür.

## Gereksinimler

| | Sürüm |
|---|---|
| React Native | 0.79+ (New Architecture). Doğrulanan sürüm: 0.88.2 |
| Expo | SDK 55+ (development build). Doğrulanan sürüm: SDK 58 |
| iOS | 15.0+ (StoreKit 2) |
| Android | minSdk 24, Play Billing 8.3.0 |

> **Expo Go'da çalışmaz.** Paket yerel kod içerir; Expo Go'ya eklenemez. `npx expo run:ios`,
> `npx expo run:android` ya da EAS Build ile bir **development build** oluşturun. Expo Go'da
> çağrılar `native_module_unavailable` hatası verir.

## Kurulum

```sh
# npm
npm install @monaryo/react-native
# yarn
yarn add @monaryo/react-native
# Expo (sürüm uyumunu Expo seçer)
npx expo install @monaryo/react-native
```

**Expo:** `app.json` içine eklentiyi ekleyin ve yerel projeyi yeniden üretin:

```json
{ "expo": { "plugins": ["@monaryo/react-native"] } }
```

```sh
npx expo prebuild --clean
npx expo run:ios      # ya da: npx expo run:android
```

Eklenti Android'de `com.android.vending.BILLING` iznini açıkça ekler ve iOS dağıtım hedefinin 15.0'ın
altında olmadığını doğrular. iOS'ta uygulama içi satın alma için ayrıca entitlement gerekmez.

**Bare React Native:** paketi kurduktan sonra `cd ios && pod install` çalıştırıp uygulamayı yeniden derleyin.
Autolinking iOS podspec'ini ve Android paketini otomatik bağlar.

## Yapılandırma

```ts
import { Monaryo } from '@monaryo/react-native';

// ÖRNEK anahtar — gerçek değildir. Konsoldaki herkese açık (mpk_) anahtarınızı kullanın.
await Monaryo.configure({
  apiKey: 'mpk_ornek_anahtar',
  appUserId: 'user_42',          // isteğe bağlı; verilmezse kalıcı anonim kimlik ($anon:<uuid>)
  // baseUrl: 'http://localhost:8080', // isteğe bağlı; varsayılan https://api.monaryo.com
  android: { consumableProductIds: ['coins_100'] }, // isteğe bağlı: tüketilecek tek seferlik ürünler
  entitlementVerification: 'informational', // isteğe bağlı: 'disabled' | 'informational' (varsayılan) | 'enforced'
  // signingPublicKeys: ['<base64 Ed25519 açık anahtarı>'], // isteğe bağlı: uygulamaya gömülü imza anahtarları
  // useTestStore: true,           // yalnız geliştirme/test: gerçek mağaza yerine Monaryo Test Store
});
```

- Gizli anahtar (`msk_`) **reddedilir** (`secret_key_not_allowed`) ve yerel katmana hiç iletilmez.
- `configure` beklenmeden diğer yöntemler çağrılabilir; hepsi yapılandırmanın bitmesini bekler.

## Kullanım

```ts
import { Monaryo, isMonaryoError, MonaryoErrorCode } from '@monaryo/react-native';

// Abone bilgisi (5 dk önbellek; ağ yoksa son değer)
const info = await Monaryo.getCustomerInfo();
const isPremium = info.entitlements.premium?.isActive === true;

// Değişiklikleri dinleme (satın alma, yenileme, giriş/çıkış)
const unsubscribe = Monaryo.addCustomerInfoUpdateListener((next) => console.log(next.activeEntitlements));
unsubscribe();

// Teklifler ve satın alma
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

// Geri yükleme / sessiz eşitleme
await Monaryo.restorePurchases();
await Monaryo.syncPurchases();

// Kimlik
await Monaryo.logIn('user_42');      // anonim satın almalar yeni kimliğe taşınır
await Monaryo.logOut();              // yeni anonim kimlik
await Monaryo.isAnonymous();
await Monaryo.getAppUserId();

// Abone öznitelikleri (null siler)
await Monaryo.setAttributes({ favorite_team: 'Fenerbahçe', plan_hint: null });
await Monaryo.setEmail('ayse@example.com');
await Monaryo.setDisplayName('Ayşe');
await Monaryo.setPhoneNumber('+905551112233');
await Monaryo.setPushToken(token);          // iOS: $apnsTokens, Android: $fcmTokens
await Monaryo.setAdvertisingId(adId);       // iOS: $idfa, Android: $gpsAdId
await Monaryo.setAttConsentStatus('authorized'); // yalnız iOS
await Monaryo.setAttributes({ $refundDataConsent: 'true' }); // Apple iade incelemesi için bilgi paylaşma izni (1.3.0)
```

Satın alma sırası: mağaza satın alması → Monaryo doğrulaması (`POST /sdk/v1/purchases`) → işlemin
tamamlanması. Apple'da `Transaction.finish()` yalnız Monaryo `200` döndükten sonra çağrılır. Paket
yalnız `getOfferings()` sonucundan gelir; yerel taraf paketi kendi listesinden yeniden bulur, JS'ten
ürün kimliği ya da fiyat kabul edilmez. Aynı anda ikinci satın alma `purchase_in_progress` ile reddedilir.

## React hook'ları

```tsx
import { useCustomerInfo, useEntitlement, useOfferings } from '@monaryo/react-native';

function Paywall() {
  const { isActive, isLoading } = useEntitlement('premium');
  const { offerings, error, refresh } = useOfferings();
  const { customerInfo } = useCustomerInfo();
  // ...
}
```

Hook'lar `configure` tamamlanana kadar hata üretmeden `isLoading: true` durumunda bekler ve
`CustomerInfo` değiştiğinde kendiliğinden güncellenir. `refresh()` önbelleği atlar. Teklifler için
`useOffers(productId?)` hook'u da vardır.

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
  açmaz ve `coupon_…` kodlu hata döner (ör. `coupon_invalid`, `coupon_expired`, `coupon_not_applicable`).

- Sayfa uygulama içinde açılır (iOS'ta Safari görünümü, Android'de Custom Tab); ödeme tamamlanınca güncel `CustomerInfo` döner.
- Ödemeden kapatılırsa `purchase_cancelled`; ayar kapalıysa `web_checkout_not_allowed`; mağaza ülkesi seçilmemişse
  `web_checkout_country_not_allowed`; sağlayıcı ödemeyi tamamlamazsa `checkout_failed`.
- Mağaza kuralları ülkeye göre değişir (ör. ABD'de App Store dış bağlantıya izin verir). Hangi ülkelerde sunacağınız sizin
  sorumluluğunuzdadır.

## Web satın alma bağlantısı (kullanma kodu)

Satın alma bağlantısından kimliksiz ödeyen alıcı, ödeme sonuç sayfasında tek kullanımlık bir kod ve uygulamanızı açan bir düğme görür.
Düğmenin adresi kodu `monaryo_code` parametresiyle taşır. Adresi ya da kodu `redeemWebPurchase` ile verin; satın alma o anki kullanıcıya bağlanır:

```ts
import { Linking } from 'react-native';

const redeem = (url: string | null) => {
  if (url?.includes('monaryo_code=')) void Monaryo.redeemWebPurchase(url);
};
Linking.addEventListener('url', ({ url }) => redeem(url));
void Linking.getInitialURL().then(redeem); // Uygulama kapalıyken açıldıysa adres buradan okunur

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

## Hazır paywall ve Customer Center (1.1.0)

Monaryo konsolunda tasarlanan paywall yerel bileşenlerle (iOS SwiftUI, Android Jetpack Compose) tam ekran
modal olarak gösterilir. Promise ekran kapandığında bir kez çözülür; gösterim hataları reddetmek yerine
`result: 'error'` ile döner.

```ts
const paywall = await Monaryo.presentPaywall();            // geçerli (current) teklif
// const paywall = await Monaryo.presentPaywall({ offeringId: 'spring_sale' });
switch (paywall.result) {
  case 'purchased':
  case 'restored':
    console.log(paywall.customerInfo?.activeEntitlements);
    break;
  case 'error':
    console.warn(paywall.error?.code); // ör. paywall_unavailable (teklifte yayınlanmış paywall yok)
    break;
  case 'cancelled':
    break;
}

// Abonelik yönetim ekranı: etkin abonelikler, aboneliği yönet, geri yükle, iade iste (Android'de konsolda iade akışı açıksa), destek.
const center = await Monaryo.presentCustomerCenter({
  supportEmail: 'destek@example.com',   // ÖRNEK adres; ya da supportUrl: 'https://example.com/destek'
  locale: 'tr',                         // isteğe bağlı; verilmezse cihaz dili (30 dil; listede olmayan dil İngilizce)
});
if (center.result === 'restored') console.log(center.customerInfo?.activeEntitlements);
```

iOS'ta ekranlar uygulamanın en üstteki görünüm denetleyicisinden sunulur (`PaywallViewController`,
`CustomerCenterViewController`); Android'de yerel SDK'nın `MonaryoPresentationActivity` etkinliği açılır.
Aynı anda tek ekran açılabilir; ikinci çağrı `presentation_unavailable` ile reddedilir.
1.4.0 ile konsolda (Satın Alma Kurulumu → Müşteri merkezi) açılan iptal ve iade akışı da bu ekranda çalışır: neden anketi, uygun teklif, mağazanın ekranı. Ek kod gerekmez.

Geri sayım, video, karusel, plan sekmeleri, koşullu görünürlük ve çıkış teklifi (1.4.0) konsolda ayarlanır; uygulamada kod gerekmez.
Çıkış teklifi gösterilirse sonuç ikinci ekran kapanınca döner. Çıkış anketi (1.5.0) de konsolda ayarlanır: belgede `exitSurvey` varsa
yerel paywall satın almadan kapatılınca "neden?" sorusunu alt sayfa olarak sorar ve `paywall_survey_response` olayını gönderir; sonuç anket
kapanınca bir kez döner. Metinlerde `{{custom.ad}}` kullanıyorsanız değerlerini
paywall'u göstermeden önce verin; verilmeyende belgenin varsayılan metni yazılır. Değerler düz metindir (en çok 200 karakter),
yalnız bellekte tutulur, sunucuya gönderilmez ve `logOut` ile silinir:

```ts
await Monaryo.setPaywallVariables({ firstName: 'Ada', plan: 'pro' });
```

### Web ödemeleri

Web ödemesi (Stripe, Paddle, iyzico; sözleşme 3.11) bu SDK'da başlatılmaz: mobil uygulamada dijital ürünler için mağazanın satın alması gerekir. Web'de alınan haklar `CustomerInfo`'da görünür (`store`: `stripe`, `paddle`, `iyzico`); Customer Center bu aboneliklerde mağazayı "Web" gösterir ve nereden yönetileceğini yazar. Web için `@monaryo/sdk` kullanın; gizli anahtarı (`msk_`) uygulamaya koymayın.
Bu paket yalnız iOS ve Android içindir; React Native Web sayfalarında da `@monaryo/sdk` kullanılır.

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

## Yerleşimler (placement)

Aynı uygulamanın farklı yerlerinde (ör. ilk açılış, ayarlar) hangi teklifin ve paywall'un gösterileceğini konsoldan seçin:

```ts
const offerings = await Monaryo.getOfferings({ placement: 'onboarding' });
await Monaryo.presentPaywall({ placement: 'onboarding' });
// React hook'u: useOfferings({ placement: 'onboarding' })
```

Geçerli teklif, konsolda bu yerleşime atanmış tekliftir. Son başarılı yanıt yerleşim başına saklanır (en çok 20) ve ağ yoksa
kullanılır; önbelleği olmayan yerleşim genel teklife düşmez. Paywall olayları yerleşimle birlikte raporlanır. Yerleşimsiz
çağrılar eskisi gibi çalışır.

## Karşılama akışları (onboarding flows)

Konsolda yayınlanan karşılama akışını tam ekran gösterir (1.3.0; iOS MonaryoSwift `presentFlow`, Android `Monaryo.presentFlow`):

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
İndirme ve gösterim hataları fırlatılmaz, `status: 'error'` sonucu olur. Geçersiz `flowId` (`validation_failed`), yapılandırma
hataları ve başka bir ekran açıkken yapılan çağrı (`presentation_unavailable`) `MonaryoError` fırlatır. Bağlantılar sistem
tarayıcısında açılır.

Akışı kendiniz çizmek ya da göstermeden önce yayında olduğunu denetlemek için yalnız belgeyi indirin (1.4.2):

```ts
const flow = await Monaryo.getFlow('onboarding'); // { id, version, document }; belge sunucunun gönderdiği haliyle
```

`getFlow` önbelleğe almaz; akış yayında değilse `flow_not_found`, ağ yoksa `network_error` ile `MonaryoError` fırlatır.

## Amazon Appstore

Fire tablet, Fire TV ve Amazon Appstore'dan dağıtılan Android yapıları için isteğe bağlı destek (Amazon Appstore SDK 3.0.9).
Varsayılan mağaza Google Play'dir. Amazon ve Google Play için ayrı yapı çıkarın; mağaza yapılandırmayla seçilir, cihazdan tahmin
edilmez. **iOS'ta ve web'de Amazon Appstore yoktur.** iOS'ta `android.store` yok sayılır, `recordAmazonPurchase` `unsupported_platform` verir.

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

Expo'da ilk iki adımı eklenti yapar; seçeneği kaldırıp `npx expo prebuild --clean` çalıştırınca ayar da kalkar:

```json
["@monaryo/react-native", { "amazon": { "publicKeyPath": "./AppstoreAuthenticationKey.pem" } }]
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

## Teklifler (1.1.0)

```ts
const offers = await Monaryo.getOffers('com.acme.premium.annual'); // ya da tümü: getOffers()
const comeback = offers.find((offer) => offer.kind === 'promotional' && offer.isEligible);
const annual = (await Monaryo.getOfferings()).current?.annual;
if (comeback && annual) {
  // iOS: Apple promosyon (imzayı SDK sunucudan alır) ve win-back (iOS 18+); Android: Google developer_offer.
  await Monaryo.purchasePackage(annual, { offer: comeback });
}

// Teklif kodu: iOS'ta App Store kod ekranı (teklif gerekmez), Android'de teklifin redemptionUrl adresi.
const code = offers.find((offer) => offer.kind === 'offer_code' && offer.isEligible);
await Monaryo.presentOfferCodeRedemption(code);
```

Teklif bu platformda kullanılamıyorsa `offer_not_supported`, abone uygun değilse `offer_not_eligible`, teklif
bulunamazsa `offer_not_found` döner.

## İmzalı yanıtlar ve Test Store (1.1.0)

- **İmza doğrulama:** Yerel SDK her `/sdk/v1` isteğine rastgele nonce ekler ve yanıt imzasını Ed25519 ile
  doğrular. Sonuç `customerInfo.verification` alanındadır (`'notRequested' | 'verified' | 'failed'`).
  `informational` (varsayılan) kipte haklar yine döner; `enforced` kipte güvenilmez yanıt
  `signature_verification_failed` hatası verir ve önbellek güncellenmez.
  Yalnız doğrulanamayan `429`/`5xx` yanıtları gövdesi okunmadan geçici sunucu hatası olur.
- **Test Store:** `configure({ useTestStore: true })` iken gerçek mağaza çağrılmaz. Paketler fiyatsız Test Store
  ürünleriyle döner (`product.isTestStoreProduct === true`, `product.hasPrice === false`, `priceString` boş);
  `purchasePackage` satın almayı Monaryo Test Store'una yazar, `restorePurchases` sunucudan zorla yeniler.
  Test Store konsolda açılmış olmalıdır (kapalıysa `test_store_disabled`). Yalnız geliştirme ve test içindir.

```ts
const label = pkg.product.hasPrice ? pkg.product.priceString : pkg.product.title; // Test Store'da fiyat yok
```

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
- Amazon Appstore'da yoktur: cihazda doğrulanabilen mağaza işlemi bulunmaz.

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

## 1.4.0

Bu bölümdeki API, MonaryoSwift ve Monaryo Android 1.4.0 ile gelen özelliklerin karşılığıdır.

### Satın alma hata nedeni: `failureReason` ve `storeCode`

Mağaza kaynaklı hatalarda `MonaryoError.failureReason` platformdan bağımsız nedeni (sözleşme 7.5), `MonaryoError.storeCode`
mağazanın ham kodunu taşır. `code` değerleri değişmedi; mağaza dışı hatalarda iki alan da `null`'dır.

```ts
import { Monaryo, PurchaseFailureReason, isMonaryoError } from '@monaryo/react-native';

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
(`Monaryo` etiketi) kullanılır; iletiler anahtar, jeton ya da kişisel veri içermez.

### Geri yükleme: `syncWithAppStore`

```ts
await Monaryo.restorePurchases({ syncWithAppStore: true });
```

Yalnız iOS: önce `AppStore.sync()` çağrılır. Kullanıcıdan App Store parolası istenebildiği için varsayılan `false`'tur;
yalnız kullanıcı "geri yükle" düğmesine bastığında ve beklenen satın alma görünmüyorsa açın. Parola ekranı kapatılırsa
`purchase_cancelled` fırlatılır. Android'de yok sayılır; `syncPurchases()` bu seçeneği hiç kullanmaz.

### Play uygulama içi iletileri

```ts
await Monaryo.showInAppMessages(); // ana ekran öne geldiğinde
```

Android'de Play'in işlemle ilgili iletilerini (ör. ödemesi reddedilen abonelik için ödeme yöntemini düzeltme şeridi) etkin
Activity'de gösterir; etkin Activity yoksa `presentation_unavailable` verir. Kullanıcı ödemeyi düzeltirse `CustomerInfo`
dinleyicisi tetiklenir.

**App Store iletileri (iOS 16+, 1.4.2).** StoreKit ödeme sorunu, fiyat artışı onayı ve win-back iletilerini uygulama öne gelince
kendisi gösterir. İletinin uygunsuz bir anda açılmasını önlemek için `configure` sonrasında bir kez `await Monaryo.deferStoreMessages()`
çağırın; iletiler bekletilir ve `showInAppMessages()` iOS'ta bekleyenleri gösterir. `deferStoreMessages()` Android'de bir şey yapmaz.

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
- Gözlemci kipinde ve Test Store'da SDK bu satın almaları dinlemez. Android'de dinleyici çağrılmaz, `purchaseIntent`
  `unsupported_platform` verir.

### `appAccountToken` ve `obfuscatedAccountId`

Gözlemci kipinde satın almayı kendi kodunuzla yapıyorsanız, işlemi aboneye bağlayan değerleri (sözleşme 7.6) bu
işlevlerle üretin; SDK kendi satın almalarında bunları kendisi gönderir.

```ts
import { appAccountToken, obfuscatedAccountId } from '@monaryo/react-native';

appAccountToken('user_42');     // '573baabb-5ca4-5a23-b3a1-18d027eadd8d' (StoreKit appAccountToken)
obfuscatedAccountId('user_42'); // '573baabb5ca42a23f3a118d027eadd8dc9bed70e40708a1b1ed9410b00feed0e' (Play obfuscatedAccountId)
```

İkisi de eşzamanlıdır ve ağa çıkmaz (SHA-256 paketin içinde hesaplanır).

### Satın alma denemesi olayları

Satın alma ve geri yükleme denemelerinin sonucunu (`purchase_completed`, `purchase_cancelled`, `purchase_pending`,
`purchase_failed`, `restore_completed`, `restore_failed`; sözleşme 3.6.1) yerel SDK (MonaryoSwift, com.monaryo) kendisi
gönderir. Bu paket ayrıca olay göndermez; uygulamanın da göndermesi gerekmez.

## Hata kodları

Bütün hatalar `MonaryoError` tipindedir: `code`, `status` (yalnız sunucu hatalarında), `traceId`,
`detail`, `fields`, `nativeCode` (eşleme öncesi yerel kod), `failureReason` ve `storeCode` (mağaza hatalarında; bkz.
[1.4.0](#1-4-0)), `userCancelled`, `isRetryable`.

Sunucu kodları (sözleşmeyle birebir): `invalid_api_key`, `public_key_not_allowed`,
`validation_failed`, `subscriber_not_found`, `store_verification_failed`, `store_not_configured`,
`store_unavailable`, `product_not_configured`, `environment_mismatch`, `rate_limited`,
`transaction_not_found`, `entitlement_not_found`, `store_action_unsupported`, `subscription_not_active`,
`approval_required`, `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled`,
`insufficient_balance`, `idempotency_key_reused`, `client_spend_disabled`, `currency_not_found`, `balance_limit_exceeded`, `redemption_code_invalid`,
`redemption_code_expired`, `redemption_code_used`.

İstemci kodları ve yerel SDK karşılıkları:

| Kod | Anlamı | Birleştirilen yerel kodlar |
|---|---|---|
| `purchase_cancelled` | Kullanıcı satın almayı iptal etti | Swift/Kotlin `purchase_cancelled` |
| `payment_pending` | Ödeme onay bekliyor (Ask to Buy, nakit ödeme) | Swift `payment_pending`, Kotlin `purchase_pending` |
| `purchase_in_progress` | Başka bir satın alma sürüyor | — |
| `product_not_available` | Paket/ürün mağazada yok | Swift/Kotlin `product_not_available` |
| `product_already_owned` | Ürün zaten sahipli (Android) | Kotlin `product_already_owned` |
| `store_error` | Mağaza hatası | Swift `store_error`, Kotlin `store_problem` |
| `store_not_available` | Mağaza/Billing kullanılamıyor | Kotlin `billing_unavailable` |
| `network_error` | Ağ hatası / zaman aşımı | Swift/Kotlin `network_error` |
| `unexpected_response` | Yanıt çözülemedi | Swift `decoding_failed`, Kotlin `invalid_response` |
| `configuration_error` | Geçersiz yapılandırma | Swift `invalid_configuration` |
| `secret_key_not_allowed` | `msk_` anahtarı verildi | — |
| `invalid_app_user_id` | `appUserId` biçimi geçersiz | Swift/Kotlin `invalid_app_user_id` |
| `not_configured` | `configure` çağrılmadı | — |
| `native_module_unavailable` | Yerel modül yok (Expo Go / derleme yapılmadı) | — |
| `unsupported_platform` | Platform desteklenmiyor | — |
| `observer_mode_enabled` | SDK gözlemci kipinde; satın almayı kendi kodunuzla yapıp bildirin | — |
| `observer_mode_required` | Satın alma bildirimi yalnız gözlemci kipinde kullanılır | — |
| `no_active_subscription` | Android: değiştirilecek etkin abonelik yok | — |
| `signature_verification_failed` | Yanıt imzası doğrulanamadı (`enforced`) | Swift/Kotlin `signature_verification_failed` |
| `offer_not_supported` | Teklif bu platformda/bu yolla kullanılamaz | Swift/Kotlin `offer_not_supported` |
| `flow_not_found` | Akış yayında değil ya da bulunamadı (`presentFlow` sonucunda `error`) | Sunucu, Swift, Kotlin aynı kod |
| `presentation_unavailable` | Ekran gösterilemedi (pencere/Activity yok, başka ekran açık) | Swift `presentation_unavailable` |
| `paywall_unavailable` | Teklifte paywall yok ya da paketleri mağazada yok | Swift `paywall_unavailable`, Kotlin `paywall_not_available`, `paywall_no_packages` |
| `invalid_paywall` | Paywall belgesi bozuk ya da şema desteklenmiyor | Swift/Kotlin `invalid_paywall`, `unsupported_paywall_schema` |
| `unknown_error` | Sınıflandırılamayan hata | Kotlin `unknown_error` |

## Gizlilik bildirimi (iOS)

Pod, Apple'ın `PrivacyInfo.xcprivacy` dosyasını `MonaryoReactNative_Privacy.bundle` ile uygulamaya koyar. Bildirilen veri türleri ve sizin eklemeniz gereken isteğe
bağlı öznitelikler [MonaryoSwift README](https://github.com/monaryo/monaryo/blob/main/sdks/swift/README.md#gizlilik-bildirimi-privacy-manifest) tablosundadır.

## Geliştirme

```sh
npm install            # yerel SDK aynalarını da üretir (prepare)
npm run verify         # ayna denetimi + tsc + eslint + jest + build
```

Yerel kaynaklar tek doğruluk kaynağı olan `sdks/swift` ve `sdks/android` klasörlerinden
`npm run sync-native` ile `ios/vendor` ve `android/vendor` altına **değiştirilmeden aynalanır** (Android'de
Kotlin kaynaklarıyla birlikte `AndroidManifest.xml` ve `res/` de)
(CocoaPods podspec klasörü dışını derleyemediği ve npm paketi monorepo dışına dağıtıldığı için).
Bu klasörler git'e eklenmez; `npm run check-native` kaynakla birebir aynı olduklarını doğrular.

Örnek uygulama (`example/`, Expo SDK 58):

```sh
cd example && npm install
npx expo prebuild --clean
cd ios && pod install && cd ..
npx expo run:ios       # ya da: npx expo run:android
```

Android modülü Jetpack Compose kullanır (yerel paywall ve Customer Center); Compose derleyici eklentisinin
sürümü kök projedeki `kotlinVersion` ile aynı alınır. Ek bağımlılıklar: `tink-android` 1.24.0, Compose BOM
2025.06.01, `activity-compose` 1.8.2 (kök projede `tinkVersion`, `composeBomVersion`,
`activityComposeVersion` ile değiştirilebilir).

Sürüm geçmişi: [CHANGELOG.md](CHANGELOG.md).
