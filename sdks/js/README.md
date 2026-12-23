# @monaryo/sdk

English: [README.en.md](README.en.md)

Monaryo için resmi TypeScript SDK'sı. İki giriş noktası vardır:

| Giriş | Ortam | Anahtar |
|---|---|---|
| `@monaryo/sdk` | Tarayıcı ve her JS ortamı | Herkese açık anahtar (`mpk_…`) |
| `@monaryo/sdk/server` | Node.js sunucusu | Gizli anahtar (`msk_…`), webhook gizli anahtarı (`whsec_…`) |

- Çalışma zamanı bağımlılığı yoktur; yalnız `fetch` ve Web Crypto / `node:crypto` kullanılır.
- ESM ve CommonJS çıktısı, tam TypeScript tipleriyle birlikte gelir.
- Node 18 ve üzeri, güncel tarayıcılar desteklenir. İmzalı yanıt doğrulaması Web Crypto Ed25519 ister (Node ≥ 20; Chrome/Edge 137+, Firefox 129+, Safari 17+); desteklenmeyen ortam davranışı için bkz. [İmzalı yanıtlar](#imzalı-yanıtlar-trusted-entitlements).
- Değişiklik geçmişi: [CHANGELOG.md](./CHANGELOG.md).

```sh
npm install @monaryo/sdk
```

## İstemci (`@monaryo/sdk`)

```ts
import { Monaryo, isMonaryoError } from '@monaryo/sdk';

const monaryo = Monaryo.configure({
  apiKey: 'mpk_…',            // msk_ anahtarı reddedilir
  // appUserId: 'user_42',    // verilmezse anonim kimlik ($anon:<uuid>) kullanılır
  // baseUrl: 'http://localhost:8080',
  // storage: özel depolama   // varsayılan localStorage, yoksa bellek
});

const info = await monaryo.getCustomerInfo();
if (info.activeEntitlements['premium']) {
  // premium içerik
}

const offerings = await monaryo.getOfferings();
for (const pkg of offerings.current?.packages ?? []) {
  console.log(pkg.identifier, pkg.packageType, pkg.platformProductIds);
}
```

Yapılandırmadan sonra aynı örneğe `Monaryo.shared` ile erişilebilir.

### API

| Yöntem | Açıklama |
|---|---|
| `Monaryo.configure(config)` | SDK'yı başlatır, paylaşılan örneği döndürür. |
| `getCustomerInfo({ forceRefresh? })` | Abonenin haklarını döndürür (`GET /sdk/v1/subscribers/{id}`). |
| `getOfferings({ forceRefresh? })` | Teklifleri, paketlerin mağaza ürün kimliklerini ve varsa web fiyatını döndürür. |
| `logIn(appUserId)` | Geçerli kimliği gerçek kimliğe bağlar; `{ customerInfo, created }` döndürür. |
| `logOut()` | Yeni anonim kimlik üretir ve onun `CustomerInfo` değerini döndürür. |
| `redeemWebPurchase(codeOrUrl)` | Satın alma bağlantısından kimliksiz yapılan satın almayı geçerli kullanıcıya bağlar (sözleşme 3.16). |
| `subscribe(listener)` | `CustomerInfo` değiştiğinde çağrılır; aboneliği kaldıran fonksiyonu döndürür. |
| `getAppUserId()` / `isAnonymous()` | Geçerli kimliği ve anonim olup olmadığını verir. |
| `setAttributes(map)` | Geçerli kimliğin özniteliklerini yazar; `{ updated, deleted, ignored }` döndürür. |
| `setEmail` / `setDisplayName` / `setPhoneNumber` | `$email`, `$displayName`, `$phoneNumber` kısayolları; `null` siler. |
| `getWallet()` | Sanal para bakiyelerini döndürür; önbelleğe alınmaz. |
| `spendCurrency({ currency, amount, reference?, idempotencyKey? })` | Cüzdandan harcar; işlem ve yeni bakiyeyi döndürür. |
| `getWalletTransactions({ currency?, limit?, cursor? })` | Cüzdan hareketlerini yeniden eskiye sayfalar. |
| `getOffers(productId?)` | Mağaza tekliflerini ve abonenin uygunluğunu döndürür (`GET /sdk/v1/offers`). |
| `openOfferCodeRedemption(offer)` | Teklif kodunun kullanım adresini döndürür ve yeni sekmede açar. |
| `purchase(package, options?)` | Web ödemesi başlatır (bkz. [Web ödemesi](#web-ödemesi-stripe-paddle-iyzico)) ya da Test Store açıkken test satın alması yapar; `{ customerInfo, productIdentifier, transaction }`. |
| `resumeCheckout()` | Ödeme sayfasından dönüldüğünde sonucu sunucudan okur; bekleyen ödeme yoksa `null`. |
| `restorePurchases()` | `CustomerInfo` değerini sunucudan zorla yeniler. |

`config` alanları: `apiKey`, `appUserId?`, `baseUrl?`, `storage?`, `fetch?`, `timeoutMs?` (varsayılan 15000), `retryBaseDelayMs?` (varsayılan 500), `country?`, `appVersion?`, `entitlementVerification?` (varsayılan `informational`), `signingPublicKeys?`, `useTestStore?` (varsayılan `false`), `logLevel?` (varsayılan `warn`); web ödemesi için `checkout?` (varsayılan `redirect`), `successUrl?`, `cancelUrl?`, `openCheckoutUrl?`.

### Davranış

- **Web'de App Store ve Google Play satın alması yoktur**; ödeme, bağladığınız ödeme sağlayıcısıyla alınır. Web fiyatı olan pakette `webProduct` ve `product` (yerelleştirilmiş fiyat) bulunur; web fiyatı yoksa bu alanlar hiç eklenmez. Her paket `platformProductIds` (`apple`, `google`, `stripe`) ile gelir. Google kimliği abonelikte `productId:basePlanId` biçimindedir.
- **Önbellek:** `getCustomerInfo` ve `getOfferings` son başarılı yanıtı depolamaya yazar. 5 dakikadan taze önbellek varsa ağa gidilmez.
- **Çevrimdışı dönüş:** Ağ hatası, zaman aşımı, `429` ya da `5xx` durumunda önbellekte değer varsa (süresi geçmiş olsa bile) o döner; yoksa hata fırlatılır.
- **Yeniden deneme:** `429`, `502`, `503`, `504` yanıtlarında üstel geri çekilmeyle en çok 3 deneme yapılır (`Retry-After` dikkate alınır). Diğer `4xx` yanıtları yeniden denenmez.
- **Kimlik:** İlk açılışta `$anon:<uuid-v4>` üretilir ve depolamada saklanır. `logIn` sonrası gerçek kimlik saklanır; `logOut` her çağrıda yeni anonim kimlik üretir ve önbelleği temizler.
- **Dinleyici:** Yalnız içerik değiştiğinde bildirim yapılır (`requestedAt` farkı sayılmaz). Hata fırlatan dinleyici diğerlerini durdurmaz.
- **Günlük düzeyi (1.4.0):** SDK konsola `logLevel` ayarına göre yazar: `none`, `error`, `warn` (varsayılan), `info`, `debug`. Seçilen düzey ve ondan önemli satırlar yazılır. Ayar süreç geneldir (hazır paywall, akış ve Customer Center çizicileri dahil); `Monaryo.configure({ logLevel: 'debug' })` ya da sonradan `Monaryo.logLevel = 'none'` ile verilir. Günlükte `appUserId`, anahtar ve jeton bulunmaz.
- Her istekte `Authorization: Bearer <anahtar>`, `X-Monaryo-SDK: js/1.5.0` ve `X-Monaryo-Platform: web` başlıkları gönderilir; doğrulama kapalı değilse `X-Monaryo-Nonce` da eklenir.

### Yerleşimler (placement)

```ts
const offerings = await monaryo.getOfferings({ placement: 'onboarding' });

// ya da doğrudan:
const paywall = await renderPlacementPaywall(container, 'onboarding', { monaryo });
```

Geçerli teklif, konsolda bu yerleşime atanmış tekliftir. Son başarılı yanıt yerleşim başına saklanır (en çok 20) ve ağ yoksa
kullanılır; önbelleği olmayan yerleşim genel teklife düşmez. Paywall olayları yerleşimle birlikte raporlanır.

### Karşılama akışları (onboarding flows)

Konsolda yayınlanan karşılama akışını (`contracts/flow-v1.json`) sayfanın üstünde tam ekran gösterir (1.3.0):

```ts
import { presentFlow, renderFlow } from '@monaryo/sdk';

try {
  const result = await presentFlow('onboarding', {
    onRequestNotifications: async () => (await Notification.requestPermission()) === 'granted',
  });
  if (result.status === 'completed') console.log(result.answers); // { goal: ['fitness'] }
} catch (error) {
  // flow_not_found, network_error …: uygulama kendi ilk ekranıyla sürer
}

// Kendi kapsayıcınızda çizmek için:
const flow = await monaryo.getFlow('onboarding');
renderFlow(container, flow, { monaryo, onFinish: (result) => console.log(result.status, result.lastScreenId) });
```

Ekran ve yanıt olaylarını (`flow_viewed`, `flow_screen_viewed`, `flow_answer`, `flow_completed`, `flow_dismissed`) SDK gönderir.
Bir soru öznitelik anahtarı tanımlıyorsa yanıtı sunucu abone özniteliği olarak yazar; ayrı `setAttributes` çağrısı gerekmez.
SDK bildirim izni istemez: akıştaki `requestNotifications` eyleminde `onRequestNotifications` çağrılır, verilmezse akış hemen sürer.
SDK'nın tanımadığı bileşen türleri atlanır; `showPaywall` eylemi yerleşimin paywall'unu açar.
İndirme ve çizim hataları `MonaryoError` olarak fırlatılır (`flow_not_found`, `network_error` …). `presentFlow` sonucu
`{ status: 'completed' | 'dismissed', answers, lastScreenId }` biçimindedir; `signal` ile açık akış kapatılabilir.

### Yalnız mobil SDK'larda bulunanlar

- **Gözlemci kipi** (`observerMode`, `recordPurchase`): web'de karşılığı yoktur. Web ödemesini Monaryo başlatır ve sağlayıcının
  bildirimiyle kaydeder; kaydedilecek ayrı bir mağaza işlemi yoktur.
- **Plan değişimi** (`changeSubscription`): web aboneliğinin planı ödeme sağlayıcısının yönetim sayfasından değiştirilir
  (bkz. [Web aboneliği yönetimi](#web-aboneliği-yönetimi)).

### İmzalı yanıtlar (trusted entitlements)

```ts
const monaryo = Monaryo.configure({
  apiKey: 'mpk_…',
  entitlementVerification: 'informational', // 'disabled' | 'informational' (varsayılan) | 'enforced'
  // signingPublicKeys: ['<32 baytlık Ed25519 açık anahtarı, base64>'], // gömülü anahtar (önerilir)
});

const info = await monaryo.getCustomerInfo();
if (info.verification === 'failed') {
  // yanıt ağda değiştirilmiş olabilir; hassas içeriği açmayın
}
```

- Her `/sdk/v1` isteğinde (`/sdk/v1/keys` hariç, yeniden denemelerde her seferinde yeni) 18 rastgele baytlık `X-Monaryo-Nonce` gönderilir. Yanıttaki `X-Monaryo-Signature`, `X-Monaryo-Signature-Key-Id`, `X-Monaryo-Signature-Timestamp` başlıklarıyla sözleşme 3.7.2'deki ileti kurulur ve Ed25519 imzası Web Crypto (`crypto.subtle`) ile doğrulanır. İletideki yol, sunucunun gördüğü tam yoldur (`baseUrl` yol öneki dahil).
- Başlık yoksa, imza geçersizse, nonce tutmuyorsa ya da `|şimdi − timestamp| > 5 dk` ise sonuç `failed` olur.
- `informational`: sonuç `CustomerInfo.verification` alanına yazılır, haklar yine döner (başarısızlık bir kez konsola uyarı olarak yazılır). `enforced`: güvenilmez yanıt (hata yanıtları dahil) `signature_verification_failed` fırlatır (`status: 0`, `detail`: `missing_headers | invalid_headers | clock_skew | unknown_key | invalid_signature | unsupported_environment`) ve önbellek güncellenmez; teklifler, teklif uygunluğu ve Test Store yanıtları da aynı kurala tabidir. Yalnız doğrulanamayan `429`/`5xx` yanıtları (ör. vekil sunucunun `502`'si) gövdesi okunmadan geçici sunucu hatası olur. `disabled`: nonce gönderilmez, sonuç `notRequested`.
- Anahtarlar: `signingPublicKeys` verilirse yalnız onlar kullanılır. Verilmezse ilk doğrulamada `GET /sdk/v1/keys` çağrılır, `algorithm: "Ed25519"`, 32 bayt ve yeniden hesaplanan `keyId` eşleşmesi sağlayan anahtarlar depolamada (`monaryo.signingKeys`) saklanır. Yanıttaki anahtar kimliği bilinmiyorsa (anahtar döndürme) uç yeniden okunur; aynı kimlik için en çok dakikada bir.
- Önbellekten dönen `CustomerInfo`, kaydedildiği andaki sonucu taşır; 1.0.0'dan kalan kayıtlar `notRequested` döner.
- **Ed25519 desteklemeyen ortam** (eski tarayıcı, `globalThis.crypto` olmayan Node 18): doğrulama yapılamaz. `informational` kipte sonuç `failed` değil `notRequested` olur ve bir kez uyarı yazılır (yanıtın değiştirildiğine dair kanıt yoktur; yalnız doğrulanamamıştır). `enforced` kipte her yanıt `signature_verification_failed` (`detail: 'unsupported_environment'`) fırlatır. Node 18'de `globalThis.crypto = (await import('node:crypto')).webcrypto` ile etkinleştirilebilir.
- Tarayıcıdan farklı kökenli çağrılarda sunucunun CORS yanıtı `X-Monaryo-Nonce` istek başlığına izin vermeli ve imza başlıklarını `Access-Control-Expose-Headers` ile açmalıdır; aksi halde başlıklar okunamaz ve sonuç `failed` olur.
- Düşük seviyeli yardımcılar: `verifyResponseSignature(input, resolveKey, now?)`, `buildSignatureMessage`, `computeSigningKeyId`, `isEd25519Supported`.

### Web ödemesi (Stripe, Paddle, iyzico)

Konsolda ödeme sağlayıcınızı bağlayıp ürünün web fiyatını eşlediğinizde paketler gerçek fiyatla gelir ve `purchase` sağlayıcının ödeme sayfasını açar. Kart bilgisi yalnız o sayfada girilir; tahsilat doğrudan kendi sağlayıcı hesabınıza yapılır.

```ts
const monaryo = Monaryo.configure({ apiKey: 'mpk_…', appUserId: 'user_42' });

// Her sayfa açılışında: kullanıcı ödeme sayfasından dönmüş olabilir.
const resumed = await monaryo.resumeCheckout();   // bekleyen ödeme yoksa null
if (resumed?.status === 'completed') unlock(resumed.customerInfo);
else if (resumed?.status === 'pending') showPendingNotice(); // onay gecikti; sonuç subscribe ile de gelir

const pkg = (await monaryo.getOfferings()).current!.packages.find((p) => p.webProduct)!;
console.log(pkg.product!.displayPrice, pkg.webProduct!.trialPeriod); // "$9.99" 'P7D'

button.onclick = async () => {
  try {
    const { customerInfo } = await monaryo.purchase(pkg, { checkout: 'popup' });
    unlock(customerInfo);
  } catch (error) {
    if (!isMonaryoError(error)) throw error;
    if (error.code === 'purchase_cancelled') return;          // vazgeçti; hata göstermeyin
    if (error.code === 'buyer_required') askBuyer(error.fields); // iyzico: eksik alıcı alanları
  }
};
```

| Kip | Davranış |
|---|---|
| `redirect` (varsayılan) | Aynı sekmede sağlayıcıya gider. Sayfadan ayrılındığı için söz (promise) sonuçlanmaz; dönüşte `resumeCheckout()` sonucu verir (`configure` bunu kendiliğinden başlatır). |
| `popup` | Yeni pencere açar, sonucu aynı sayfada bekler. `purchase` doğrudan tıklama işleyicisinde çağrılmalıdır; tarayıcı pencereyi engellerse `redirect` kipine düşülür. |
| `openCheckoutUrl` (yapılandırma) | Electron, Tauri gibi masaüstü uygulamalarında adresi sistem tarayıcısında açmanız için verilir (ör. `(url) => shell.openExternal(url)`); SDK sonucu yoklayarak bekler. Dönüş adresi verilmezse Monaryo'nun "uygulamaya dönebilirsiniz" sayfası açılır. |

- Seçenekler: `checkout`, `successUrl`, `cancelUrl`, `locale`, `buyer`, `couponCode`, `signal` (`AbortSignal`). İlk üçü `configure` ile de verilebilir. Adres verilmezse bulunulan sayfaya dönülür.
- **Kupon (1.5.0):** `purchase(pkg, { couponCode: 'YAZ25' })` konsolda tanımlı kuponu ödeme oturumuna ekler; boşluklar kırpılır, büyük harfe çevrilmez, boşsa gönderilmez. İndirimi sağlayıcı uygular. Uygulanamayan kupon oturum açmaz; hata `coupon_invalid`, `coupon_expired`, `coupon_limit_reached`, `coupon_customer_limit`, `coupon_not_applicable`, `coupon_currency_mismatch`, `coupon_amount_too_high`, `coupon_provider_unsupported`, `coupon_duration_unsupported`, `coupon_trial_unsupported` ya da `coupon_provider_permission` kodlu `MonaryoError` olur.
- **Dönüş adresleri** `https` olmalı ve kökenleri konsoldaki izinli listede bulunmalıdır (`return_url_not_allowed`); sandbox'ta `http://localhost` da kabul edilir.
- **Dönüş adresine gelinmesi ödeme kanıtı değildir.** SDK adresteki `monaryo_checkout` değerini yalnız hangi oturumu soracağını bilmek için kullanır; sonucu sunucudan okur (2 saniyede bir, en çok 10 dakika) ve parametreyi adres çubuğundan kaldırır.
- **Çift ödeme koruması:** `Idempotency-Key` istekten önce depolamaya yazılır. Ağ hatasından ya da sekme kapandıktan sonra aynı satın alma aynı ödeme oturumunu kullanır; bu arada ödeme tamamlandıysa doğrudan sonuç döner.
- `buyer` saklanmaz, yalnız sağlayıcıya iletilir. iyzico `name`, `surname`, `email`, `phone`, `identityNumber`, `address`, `city`, `country` ister; eksikler `buyer_required` hatasının `fields` alanındadır.
- Hatalar: web fiyatı yoksa `store_not_available`, vazgeçilirse `purchase_cancelled`, süre dolarsa `payment_pending`, ödeme başarısızsa `store_error`, aynı abonelik etkinse `already_subscribed`, sağlayıcı bağlı değilse `web_payments_not_configured`.
- **Hata nedeni (1.4.0):** `code` değişmez; hata ayrıca `failureReason` taşır: vazgeçmede ve süresi dolan oturumda `cancelled`, sonuçlanmayan ödemede `pending`, başarısız ödemede `store_problem`. Monaryo'nun reddinde ve ağ hatasında `null` kalır. Ödeme sağlayıcısı ham hata kodu iletmediği için `storeCode` web ödemesinde `null`'dır.
- **Satın alma denemesi olayları (1.4.0):** her denemenin sonucu olay kuyruğuna kendiliğinden yazılır: `purchase_completed`, `purchase_cancelled`, `purchase_pending` ya da `purchase_failed` (`store` sağlayıcıdır: `stripe`, `paddle`, `iyzico`). `purchase_failed` olayının `errorCode` değeri hata nedeni (`store_problem`), Monaryo'nun reddinde sunucunun kodu (ör. `already_subscribed`), Monaryo'ya ulaşılamadıysa `network_error`'dır. `redirect` kipinde sonuç, dönüşte `resumeCheckout()` tarafından bir kez bildirilir; kullanıcı ödemeden dönmediyse süren ödeme sonuç sayılmaz, vazgeçildikten sonra ödenen oturum ayrıca `purchase_completed` gönderir. Paket bağlamı (`offeringId`, `packageId`) her zaman, paywall bağlamı satın alma hazır paywall'dan ya da `purchase_started` olayından sonraki bir dakika içinde başladıysa eklenir. Olay gönderilemese de satın almanın sonucu değişmez ve gecikmez.
- **iOS ve Android uygulamalarında** dijital ürünler için mağazanın kendi satın alması gerekir. Web ödemesini mobil uygulamanızın içindeki WebView'da kullanmayın.
- Abonelik yönetimi (iptal, kart değiştirme) adresi yalnız sunucunuzda, gizli anahtarla oluşturulur; bkz. [Web aboneliği yönetimi](#web-aboneliği-yönetimi). **Gizli anahtarı (`msk_`) istemciye koymayın.**

### Teklifler

```ts
const offers = await monaryo.getOffers();            // ya da getOffers('premium_annual')
const code = offers.find((o) => o.kind === 'offer_code' && o.isEligible);
if (code) monaryo.openOfferCodeRedemption(code);     // redemptionUrl yeni sekmede (noopener) açılır
```

- `StoreOffer`: `store`, `kind` (`promotional | win_back | offer_code | developer_offer`; bilinmeyen türler metin olarak gelir), `productId`, `offerIdentifier`, `displayName`, `isEligible`, `requiresSignature`, `code`, `redemptionUrl`. Uygunluk aboneye göre değiştiği için önbelleğe alınmaz.
- Web'de mağaza satın alması olmadığından teklifle satın alma (`purchase(package, offer)`) ve Apple promosyon imzası istemcide yoktur. Teklif kodunda adres `redemptionUrl`, Google'da yoksa `https://play.google.com/redeem?code=<kod>`; yalnız `https` adresler açılır. `offerRedemptionUrl(offer)` adresi açmadan döndürür; `openOfferCodeRedemption(offer, { open: false })` da açmaz.
- Hatalar: `offer_code` olmayan teklif `validation_failed`; uygun olmayan abone ya da adres yoksa `offer_not_eligible`.

### Test Store

```ts
const monaryo = Monaryo.configure({ apiKey: 'mpk_…', useTestStore: true });
const pkg = (await monaryo.getOfferings()).current!.packages[0]!;
console.log(pkg.product); // { identifier, title, price: null, displayPrice: null, subscriptionPeriod: 'P1Y', isTestStoreProduct: true, … }
const { customerInfo, transaction } = await monaryo.purchase(pkg);
await monaryo.restorePurchases(); // Test Store'da geri yükleme = sunucudan zorla yenileme
```

- Test Store, ödeme sağlayıcısı bağlamadan deneme içindir (konsolda uygulama başına açılır). Açıkken web ödemesi kullanılmaz ve paketler fiyatsız Test Store ürünüyle döner; ürün kimliği Apple kimliği, yoksa Google kimliğinin `:` öncesidir. Ürünü çözülemeyen paket atlanır.
- `purchase(package)` → `POST /sdk/v1/test-store/purchases` `{ appUserId, productId, period, presentedOfferingId }` (`Idempotency-Key` ile). Dönem paket kimliğinden: `$annual` `P1Y`, `$six_month` `P6M`, `$three_month` `P3M`, `$two_month` `P2M`, `$monthly` `P1M`, `$weekly` `P1W`; diğerlerinde gönderilmez. Yanıttaki abone önbelleğe yazılır ve dinleyiciler bilgilendirilir.
- Test Store kapalıyken `purchase` web ödemesini başlatır; Test Store açıkken paketin ürünü yoksa `product_not_available`; sunucuda Test Store kapalıysa `test_store_disabled` (409).
- Yenileme, iptal, faturalama sorunu, süre bitimi ve iade konsoldan simüle edilir; yeni durum `getCustomerInfo({ forceRefresh: true })` ile okunur.
- Satın alma ve geri yükleme sonucu `store: 'test'` ile olay olarak bildirilir (`purchase_completed`, `purchase_failed`, `restore_completed`, `restore_failed`; 1.4.0).

### Customer Center

```ts
import { Monaryo, renderCustomerCenter } from '@monaryo/sdk';

const monaryo = Monaryo.configure({ apiKey: 'mpk_…' });
const center = renderCustomerCenter(document.getElementById('account')!, {
  monaryo,
  supportEmail: 'destek@acme.com',   // mailto, konu satırında appUserId; ya da supportUrl: 'https://…'
  // locale: 'tr-TR', colorScheme: 'auto', strings: { title: 'Üyeliğim' }, timeZone: 'Europe/Istanbul',
  onClose: () => center.destroy(),
});
await center.refresh(); // sunucudan yeniden okur
```

- **İptal ve iade akışı** (1.4.0): konsolda (Satın Alma Kurulumu → Müşteri merkezi) açıldığında **Aboneliği iptal et** ve **İade iste** eylemleri isteğe bağlı neden anketini, nedene uygun teklifi ve mağazanın ekranını gösterir. Kullanıcı her adımda doğrudan mağazaya geçebilir; ayar 3 saniyede okunamazsa mağaza beklemeden açılır. Web'de satın alma gerektiren teklifler gösterilmez. Kendi ekranınızı kuruyorsanız `getCustomerCenterConfig`, `trackCustomerCenterEvent`, `claimCustomerCenterAccess` ve `CustomerCenterFlowSession`'ı kullanın.
- Gösterir: etkin, ek sürede, ödeme sorunlu ve duraklatılmış abonelikler (durum etiketi, yenilenme ya da bitiş tarihi cihaz yerelinde, mağaza, `Test`/`Sandbox` rozeti), abonelikle gösterilmeyen etkin haklar (ör. ömür boyu), boş, yükleniyor ve hata (yeniden dene) durumları.
- Eylemler: "Aboneliği yönet" (`managementUrl`, yalnız `https`, yeni sekmede), "Satın alımları geri yükle" (`restorePurchases()`, sonuç `role="status"` canlı bölgede), "Destekle iletişime geç" (e-posta ya da URL; ikisi de yoksa gizli). **İptal et** ve **İade iste** yalnız konsolda ilgili akış açıksa görünür; iade Apple ya da Google'ın iade sayfasında istenir, web ödemelerinde yoktur.
- **Web aboneliği** (Stripe, Paddle, iyzico) mağaza olarak "Web" gösterilir. `getWebManagementUrl: () => Promise<string>` verirseniz "Web aboneliğini yönet" düğmesi, kendi sunucunuzun [oluşturduğu](#web-aboneliği-yönetimi) `https` adrese gider; verilmezse kullanıcıya aboneliği nereden yöneteceğini anlatan metin gösterilir.
- Metinler 30 dildedir (tr, en, de, fr, es, pt, it, ar, ru, ja, he, nl, pl, uk, ro, cs, hu, el, bg, sv, da, nb, fi, zh, ko, hi, id, vi, th, az). İlk tercih edilen dil kullanılır, bölge eki atılır (`pt-BR` → `pt`), listede olmayan dilde `en`; `strings` ile geçersiz kılınır. Arapça ve İbranicede ekran sağdan sola çizilir. Açık/koyu tema `prefers-color-scheme` izler (`--monaryo-cc-*` CSS değişkenleri, `monaryo-cc__*` sınıfları). Erişilebilirlik: `role="region"` + başlık, listeler `aria-labelledby`, hata `role="alert"`, yükleniyor `aria-busy`, devre dışı düğmede `aria-disabled`.
- Özel arayüzler için saf model: `buildCustomerCenterModel(state, options)` (bölümler, satırlar, etiketler, görünür eylemler).

### Web satın alma bağlantısı (kullanma kodu)

Satın alma bağlantısından kimliksiz ödeyen alıcı, ödeme sonuç sayfasında tek kullanımlık bir kod ve uygulamanızı açan bir düğme görür.
Düğmenin adresi kodu `monaryo_code` parametresiyle taşır. Adresi ya da kodu `redeemWebPurchase` ile verin; satın alma o anki kullanıcıya bağlanır:

```ts
// `input`: uygulamayı açan adres ya da alıcının elle yazdığı kod
const info = await monaryo.redeemWebPurchase(input);
```

- Kod 60 dakika geçerlidir; süresi dolarsa (`redemption_code_expired`) alıcı ödeme sonuç sayfasını yenileyip yeni kod alır.
- Yanlış kod `redemption_code_invalid`, başka bir kullanıcıya bağlanmış satın alma `redemption_code_used`, art arda deneme `rate_limited`
  verir. Kod içermeyen değer istek gönderilmeden `validation_failed` ile reddedilir.
- Aynı kodu aynı kullanıcıyla yeniden göndermek zararsızdır. Giriş yaptırıyorsanız önce `logIn`, sonra `redeemWebPurchase` çağırın.

Ayrıntı: [sözleşme 3.16](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

### Oyun cüzdanı (sanal para)

```ts
const { balances } = await monaryo.getWallet(); // [{ currency: 'gems', name: 'Gems', balance: 350, updatedAt }]

try {
  const { balance } = await monaryo.spendCurrency({ currency: 'gems', amount: 50, reference: 'sword_of_dawn' });
} catch (error) {
  if (!isMonaryoError(error)) throw error;
  if (error.code === 'insufficient_balance') openGemStore();
  else pendingKey = error.idempotencyKey; // sonuç belirsizse aynı anahtarla yineleyin
}

let page = await monaryo.getWalletTransactions({ currency: 'gems', limit: 50 });
if (page.nextCursor) page = await monaryo.getWalletTransactions({ currency: 'gems', limit: 50, cursor: page.nextCursor });
```

- Bakiyeler önbelleğe alınmaz; ağ yoksa hata döner. Satın almadan sonra `getWallet()` çağrısını satın alma sonucunda ya da `CustomerInfo` dinleyicisinde yineleyin.
- `spendCurrency` her çağrıda bir `Idempotency-Key` üretir ve `429`/`502`/`503`/`504` ile ağ hatalarındaki otomatik denemelerde aynısını gönderir. Harcama çevrimdışı kuyruğa alınmaz; gösterilecek bakiye yalnız sunucu yanıtıdır.
- Sonuç belirsiz kalırsa aynı girdiyi `error.idempotencyKey` ile ve **kimlik değişmeden** yineleyin (anahtar sunucuda abone kimliğine bağlıdır); harcama en çok bir kez uygulanır.
- Tutar 1–1.000.000.000 arası tamsayıdır; geçersiz girdi istek gönderilmeden `validation_failed` ile reddedilir. Sunucu kodları: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`, `balance_limit_exceeded`.
- `reason` açık bir kümedir: `purchase`, `grant`, `spend`, `refund`, `adjustment`, `expire`; bilinmeyen değer ham haliyle korunur. Yanıt imzasının sonucu `verification` alanındadır.
- Güvenli tamsayı aralığını (`Number.MAX_SAFE_INTEGER`) aşan bakiye yuvarlanmaz; `unexpected_response` hatası verilir.

### Öznitelikler

```ts
const result = await monaryo.setAttributes({ $email: 'ayse@example.com', favorite_team: 'Fenerbahçe', plan_hint: null });
// result: { updated: 2, deleted: 1, ignored: [] }
await monaryo.setDisplayName('Ayşe');
```

- Değeri `null` olan öznitelik silinir. Çağrı o anki kimlik (anonim olabilir) için `POST /sdk/v1/subscribers/{id}/attributes` yapar.
- İstemcide reddedilenler (`MonaryoError`, `code: 'validation_failed'`, `status: 0`, hatalı anahtarlar `fields` içinde): rezerve listede olmayan `$` anahtarları (`$ip` dahil; SDK `$ip` göndermez), `^[A-Za-z][A-Za-z0-9_.-]{0,39}$` desenine uymayan özel anahtarlar, 500 karakteri aşan değerler, tek çağrıda 50'den fazla ya da hiç anahtar.
- Rezerve anahtarlar: `$email`, `$displayName`, `$phoneNumber`, `$apnsTokens`, `$fcmTokens`, `$idfa`, `$idfv`, `$gpsAdId`, `$attConsentStatus`, `$refundDataConsent`.

### Özel depolama

Senkron ya da asenkron her depolama kullanılabilir (ör. React Native `AsyncStorage`):

```ts
import AsyncStorage from '@react-native-async-storage/async-storage';
import { Monaryo, type MonaryoStorage } from '@monaryo/sdk';

const storage: MonaryoStorage = {
  getItem: (key) => AsyncStorage.getItem(key),
  setItem: (key, value) => AsyncStorage.setItem(key, value),
  removeItem: (key) => AsyncStorage.removeItem(key),
};

Monaryo.configure({ apiKey: 'mpk_…', storage });
```

Hazır olarak `MemoryStorage` ve `LocalStorageAdapter` da dışa aktarılır.

### Paywall

Konsolda yayınlanan paywall, teklifin `paywall` alanında gelir (`id`, `version`, deney varsa `experimentId`/`variant`, `document`). Abone bir deneye atanmışsa `offerings.experiment` de bulunur. Paywall yoksa alanlar hiç eklenmez.

```ts
import { Monaryo, renderPaywall, isMonaryoError } from '@monaryo/sdk';

const monaryo = Monaryo.configure({ apiKey: 'mpk_…', appVersion: '1.4.0' /*, country: 'TR' */ });
const offering = (await monaryo.getOfferings()).current!;

const paywall = renderPaywall(document.getElementById('paywall')!, offering, {
  monaryo,                          // verilirse olaylar gönderilir (sendEvents: false ile kapatılır)
  locale: 'tr-TR',                  // varsayılan navigator.languages
  colorScheme: 'auto',              // 'light' | 'dark' | 'auto' (prefers-color-scheme)
  // Web fiyatı olan paketlerde fiyat ve satın alma hazırdır; aşağıdaki üç seçenek yalnız kendi akışınız içindir.
  prices: { $annual: { price: '₺399,99', period: 'yıl', pricePerMonth: '₺33,33/ay', trialDays: 7, productName: 'Yıllık' } },
  onPurchase: (packageId) => location.assign(`/checkout?package=${encodeURIComponent(packageId)}`),
  onRestore: () => { /* geri yükleme akışınız */ },
  onClose: () => paywall.destroy(),
});
paywall.selectPackage('$monthly');
```

- **Web ödemesi:** `monaryo` verilmiş ve paketin web fiyatı varsa paywall gerçek fiyatı, dönemi, aylık karşılığı ve deneme gününü gösterir (`prices` ile geçersiz kılınır); `onPurchase` yoksa CTA `monaryo.purchase(package, purchaseOptions)` çağırır, `onRestore` yoksa "Geri yükle" bilgiyi sunucudan yeniler. Kullanıcının vazgeçmesi hata olarak bildirilmez; `destroy()` bekleyen ödemenin bekleyişini bitirir. Web fiyatı yoksa CTA önizlemedir ya da `onPurchase` ile kendi akışınıza yönlendirir.
- **Test Store ile satın alma:** `purchaseWithTestStore: true` verilir ve `monaryo` istemcisi `useTestStore: true` ile yapılandırılmışsa, `onPurchase` yoksa CTA seçili paketi `monaryo.purchase(package)` ile satın alır, `onRestore` yoksa "Geri yükle" `restorePurchases()` çağırır. İşlem sürerken düğmeler `disabled` ve kök `aria-busy="true"` olur. Sonuçlar `onPurchaseCompleted(result)`, `onRestoreCompleted(info)`, hatalar `onError(error, 'purchase' | 'restore')` ile bildirilir. Seçenek verilmezse eski önizleme davranışı aynen sürer.
- Paketin ne `prices` değeri ne web fiyatı varsa `{{price}}` gibi yer tutucular bitişik ayraçlarıyla birlikte kaldırılır, boş fiyat satırları çizilmez.
- Yerel ayar: tam etiket (`pt-BR`) → dil (`pt`) → `defaultLocale`; eksik anahtar `defaultLocale`'den alınır. `ar`, `fa`, `he`, `ur`, `ps`, `sd`, `yi`, `dv`, `ug` için `dir="rtl"`.
- Renkler kök öğede `--monaryo-background`, `--monaryo-surface`, `--monaryo-text`, `--monaryo-secondary-text`, `--monaryo-accent`, `--monaryo-on-accent`, `--monaryo-border`, `--monaryo-radius` CSS değişkenleriyle gelir; sınıflar `monaryo-paywall__*` önekiyle başlar.
- Güvenlik ve erişilebilirlik: metinler yalnız `textContent` ile yazılır; bağlantılar yalnız `https`, `target="_blank"` ve `rel="noopener noreferrer"`. Paketler `role="radiogroup"`/`role="radio"` + `aria-checked`, ok tuşları/Home/End/Enter/Space ile seçilir; Escape kapatır. `altKey` olmayan görsel `alt=""` ve `aria-hidden` alır.
- Olaylar: çizimde `paywall_impression`, kapatınca `paywall_close`, CTA'da `purchase_started`. Satın almayı `monaryo.purchase` yürütüyorsa sonucu (`purchase_completed` …) paywall bağlamıyla o bildirir; `onPurchase` ile kendi akışınızı kullanıyorsanız sonucu `trackPaywallEvent` ile siz gönderirsiniz.
- **Geri sayım, video, karusel, sekmeler (1.4.0):** süreli sayaç bu tarayıcıdaki ilk gösterimde başlar, `localStorage`'da saklanır ve bitince yeniden başlamaz (site verisi silinirse kayıt da gider). Sessiz video kendiliğinden başlar; sesli video, `prefers-reduced-motion` ve veri tasarrufu kullanıcının başlatmasını bekler. Karusel dokununca ve hareket azaltma açıkken kendiliğinden ilerlemez.
- **Görünürlük koşulları (1.4.0):** denemeye, pakete, sekmeye, platforma (`web`), dile, ülkeye, geri sayıma ve özel değişkenlere göre. Tanınmayan koşul sağlanmamış sayılır.
- **Çıkış teklifi (1.4.0):** konsolda tanımlandıysa kapatma düğmesi ya da Escape paywall'u yerinde ikinci ekranla değiştirir; `onClose` o ekran kapanınca çağrılır. `prices` yalnız ana teklife uygulanır; geri sayım ya da çıkışla geçilen teklifin fiyatlarını `offeringPrices` ile verin (web fiyatı varsa gerekmez).
- **Çıkış anketi (1.5.0):** belgede `exitSurvey` varsa satın almadan kapatınca (kapatma düğmesi ya da Escape) "neden?" sorusu sayfanın üstünde `role="dialog"` iletişim kutusu olarak açılır (sınıflar `monaryo-paywall-survey*`). Çıkış teklifi sırası geldiyse önce o gösterilir; anket o da kapatılınca sorulur. Sıklık (`session`: sayfa oturumunda bir kez, `days`: bu tarayıcıda o kadar günde bir kez) ve `sampleRate` cihazda uygulanır. Seçenek `paywall_survey_response` olayını (`surveyOption` ile, ana paywall'un alanlarıyla) gönderir; "Geç" ve Escape olay göndermez. `onClose` anket kapanınca bir kez çağrılır. Odak soruya gelir, Tab iletişim kutusunda döner; "Geç" metni SDK içinde 30 dildedir.
- **Özel değişkenler (1.4.0):** `monaryo.setPaywallVariables({ firstName: 'Ada', plan: 'pro' })` ya da `renderPaywall` `variables` seçeneği `{{custom.ad}}` değerlerini verir. Değerler düz metindir (en çok 200 karakter), yalnız bellekte tutulur, sunucuya gönderilmez ve `logOut` ile silinir.
- Hatalar (`MonaryoError`, `status: 0`): `paywall_not_found`, `unsupported_paywall_schema` (belge `schemaVersion` > 1; teklif yine kullanılabilir, `paywall.document` `null` olur), `invalid_paywall_document`, `paywall_no_packages`.
- Web konsolu ve özel çiziciler için: `parsePaywallDocument`, `buildPaywallModel` (DOM'suz görüntü modeli), `selectPaywallLocale`, `fillPaywallPlaceholders`, `isRtlLocale` ve `PaywallDocument`, `PaywallComponent`, `PaywallPalette` … tipleri dışa aktarılır.

**Teklif sorgusu ve önbellek:** `getOfferings({ country?, appVersion? })` deney hedef kitlesi için `country` (ISO 3166-1 alpha-2) ve `appVersion` gönderir; çağrı değeri yapılandırmayı geçersiz kılar, `null` göndermez. `country` verilmezse tarayıcıda dil etiketinin bölgesi (`tr-TR` → `TR`) kullanılır. Son başarılı yanıt paywall belgesiyle saklanır; ağ yoksa paywall önbellekten çizilir.

**Olay istemcisi:** `trackPaywallEvent({ type, offeringId, paywallId, paywallVersion?, experimentId?, variant?, packageId?, locale? })` olaya UUID v4 `id`, kimlik ve zaman ekler, cihazda kuyruğa alır (en çok 100) ve `POST /sdk/v1/events` ile 50'şerlik gruplar halinde gönderir. Başarıda silinir, `429`/`5xx`/ağ hatasında aynı `id` ile sonra (açılışta, `online` olayında ya da `flushPaywallEvents()` ile) yeniden denenir, diğer `4xx` yanıtlarında düşürülür. `pendingPaywallEventCount()` bekleyen olay sayısını verir.

**Satın alma denemesi olayları (1.4.0, sözleşme 3.6.1):** aynı yöntem `purchase_completed`, `purchase_cancelled`, `purchase_pending`, `purchase_failed`, `restore_completed` ve `restore_failed` türlerini de kabul eder: `trackPaywallEvent({ type, store, productId?, errorCode?, storeCode?, offeringId?, packageId?, paywallId?, paywallVersion?, experimentId?, variant?, placement?, locale? })`. `monaryo.purchase` bu olayları kendisi gönderir; yalnız satın almayı kendiniz yürütüyorsanız çağırın. Girdi sözleşmedeki kurallarla doğrulanır, uymuyorsa `validation_failed` fırlatılır:

- `store` zorunludur: `apple`, `google`, `amazon`, `stripe`, `paddle`, `iyzico` ya da `test`.
- `productId` (1–255 karakter) `purchase_*` türlerinde zorunludur, `restore_*` türlerinde verilmez.
- `errorCode` `purchase_failed` ve `restore_failed` için zorunludur, öteki türlerde verilmez; biçimi `^[a-z][a-z0-9_]{1,47}$`.
- `storeCode` isteğe bağlıdır: en çok 80 yazdırılabilir ASCII karakter; kişisel veri ve hata iletisi yazmayın.

```ts
await monaryo.trackPaywallEvent({ type: 'purchase_failed', store: 'stripe', productId: 'premium_monthly', errorCode: 'store_problem', storeCode: 'card_declined', offeringId: 'default', packageId: '$monthly' });
```

> Amazon Appstore web'de yoktur; bu SDK Amazon'dan satın almaz. Android'de Amazon'dan alınan abonelik `store: 'amazon'` olarak görünür ve
> Amazon hesabından yönetilir.

## Sunucu (`@monaryo/sdk/server`)

```ts
import { MonaryoServer } from '@monaryo/sdk/server';

const monaryo = new MonaryoServer({ secretKey: process.env.MONARYO_SECRET_KEY! }); // mpk_ reddedilir

const subscriber = await monaryo.getSubscriber('user_42');
if (subscriber === null) {
  // abone yok (404); gizli anahtarla yapılan çağrı aboneyi oluşturmaz
}
```

Öznitelik yazma, istemciyle aynı uca ve aynı doğrulama kurallarıyla gizli anahtarla gider:

```ts
const { updated, deleted, ignored } = await monaryo.setAttributes('user_42', { $email: 'ayse@example.com', plan_hint: null });
```

Cüzdan uçları (sözleşme 4.5). `grantCurrency` ve `revokeCurrency` yalnız sunucudadır:

```ts
await monaryo.grantCurrency('user_42', { currency: 'gems', amount: 100, reference: 'quest_7', note: 'Görev ödülü', idempotencyKey: 'quest_7:user_42' });
await monaryo.revokeCurrency('user_42', { currency: 'gems', amount: 20, reason: 'adjustment' });
await monaryo.spendCurrency('user_42', { currency: 'gems', amount: 50 });
const wallet = await monaryo.getWallet('user_42');
const page = await monaryo.getWalletTransactions('user_42', { currency: 'gems', limit: 50 });
```

Abone yoksa bu çağrılar `subscriber_not_found` fırlatır. Kendi iş anahtarınızı `idempotencyKey` olarak verirseniz işlem, süreciniz yeniden başlasa da bir kez uygulanır.

İsteklerde `X-Monaryo-Platform: server` gönderilir; zaman aşımı ve yeniden deneme kuralları istemciyle aynıdır. Sunucu istemcisi nonce göndermez ve imza doğrulamaz; dönen `CustomerInfo.verification` her zaman `notRequested` olur.

### Web aboneliği yönetimi

Kullanıcının web aboneliğini iptal edeceği ya da kartını değiştireceği kısa ömürlü adresi oluşturur (Stripe ve Paddle'da müşteri portalı, iyzico'da Monaryo'nun sayfası). Yalnız sunucuda vardır: kullanıcının oturumunu doğruladıktan sonra çağırın ve adresi ona döndürün.

```ts
const { url, expiresAt } = await monaryo.createManagementSession('user_42', { returnUrl: 'https://app.acme.com/hesap' });
```

Web aboneliği yoksa `no_web_subscription` fırlatılır. Gizli anahtarı istemciye koymayın; açık anahtarla yapılan çağrı `secret_key_only` alır.

### Satın alma bağlantısı

Kimlikli satın alma bağlantısının kullanıcıya özel, imzalı adresini üretir (sözleşme 4.7). Adresi yalnız kendi oturumunuzla doğruladığınız kullanıcıya verin:

```ts
const { url, expiresAt } = await monaryo.createWebLinkUrl('lnk_…', { appUserId: 'user_42' }); // varsayılan 24 saat; expiresInSeconds 300–2.592.000
```

Anonim bağlantıdan yapılan satın almayı sunucudan da bağlayabilirsiniz. Kodunu kaybeden alıcı için, kim olduğunu doğruladıktan sonra ödeme oturumunun kimliği verilir:

```ts
await monaryo.redeemWebPurchase('user_42', { code: 'ABCD-EFGH-JKMN-PQRS' });
await monaryo.redeemWebPurchase('user_42', { checkoutId });
```

### Webhook doğrulama

`verifyWebhook` imzayı (`Monaryo-Signature: v1=hex(HMAC-SHA256(secret, timestamp + "." + gövde))`) sabit zamanlı karşılaştırır, zaman damgasını ±300 sn (varsayılan) içinde kabul eder ve tiplenmiş olayı döndürür. Doğrulama başarısızsa `MonaryoWebhookError` fırlatır.

Gövde mutlaka **ham** haliyle (metin ya da `Buffer`) verilmelidir; JSON'a çevrilip yeniden yazılmış gövdenin imzası tutmaz.

```ts
import express from 'express';
import { verifyWebhook, isMonaryoWebhookError } from '@monaryo/sdk/server';

const app = express();

app.post('/webhooks/monaryo', express.raw({ type: 'application/json' }), (req, res) => {
  try {
    const event = verifyWebhook(req.body, req.headers, process.env.MONARYO_WEBHOOK_SECRET!);
    if (event.type === 'subscriber.updated') {
      console.log(event.data.appUserId, event.data.reason, event.data.entitlements, event.data.attributes);
    } else if (event.type === 'subscriber.transfer') {
      console.log(event.data.transferredFrom, event.data.transferredTo);
    }
    res.sendStatus(200);
  } catch (error) {
    if (isMonaryoWebhookError(error)) return res.status(400).send(error.code);
    throw error;
  }
});
```

Fetch tabanlı çerçevelerde (Next.js route handler, Hono vb.):

```ts
const event = verifyWebhook(await request.text(), request.headers, secret, { toleranceSeconds: 300 });
```

Tanınan türler: `test`, `subscriber.updated` ve 5.1'deki ayrıntılı türler (`subscriber.initial_purchase`, `subscriber.renewal`, `subscriber.cancellation`, `subscriber.uncancellation`, `subscriber.billing_issue`, `subscriber.expiration`, `subscriber.product_change`, `subscriber.refund`, `subscriber.refund_reversed`, `subscriber.transfer`, `subscriber.alias`, `subscriber.promotional_grant`, `subscriber.promotional_revoke`, `subscriber.subscription_extended`). 1.4.0 ile `subscriber.paused`, `subscriber.price_change`, `subscriber.product_change_scheduled`, `subscriber.cancellation_scheduled` ve `subscriber.consent_rescinded` türleri ile aynı adlı nedenler de tiplidir. Bütün `subscriber.*` türleri aynı `data` biçimiyle çözülür; bilinmeyen bir `subscriber.*` türü reddedilmez, `subscriber.updated` gibi ayrıştırılır. İsteğe bağlı alanlar yalnız gövdede varsa bulunur: `data.attributes`, `data.transferredFrom`, `data.transferredTo`, `data.entitlementId`, `data.expiresAt`, `data.transaction`. `data.transaction` (1.4.0) olaya yol açan mağaza işleminin özetidir ve bütün alanları isteğe bağlıdır: `transactionId`, `productId`, `store`, `productType`, `periodType`, `purchasedAt`, `expiresAt`, `priceMicros`, `currency`, `country`, `offerId`, `offerType`, `basePlanId`, `cancelReason`, `cancelSurveyReason`, `nextProductId`, `priceChange` (`status`, `priceMicros`, `currency`, `effectiveAt`), `pausedUntil`, `recoveredFromBillingIssue`, `offerPeriod`, `refundedMicros`, `refundPercentage`, `refundReason`, `refundSource`, `purchaseType`, `commitment` (`plan`, `endsAt`, `paymentNumber`, `totalPayments`, `remainingPayments`, `totalPriceMicros`, `currency`), `cancellationScheduled`, `addOnProductIds`; tanınmayan alan ve değer olayı reddettirmez. Cüzdan türleri `wallet.credited`, `wallet.debited`, `wallet.refunded` `data.currency`, `data.amount`, `data.balance`, `data.reason`, `data.source` ve yalnız iadede `data.shortfall` alanlarıyla gelir. Müşteri merkezi türleri (`customer_center.*`, 1.4.0) `'unknown'` olarak gelir; `event.data` biçimi `CustomerCenterEventData` tipidir. Bunların dışındaki bilinmeyen türler de reddedilmez: `event.type` değeri `'unknown'`, sunucunun gönderdiği tür `event.rawType`, veri ham haliyle `event.data` olur; bu olaylara da `2xx` dönün.

`MonaryoWebhookError.code` değerleri: `invalid_secret`, `missing_header`, `invalid_header`, `invalid_signature`, `timestamp_out_of_tolerance`, `invalid_payload`.

## Hatalar

Bütün API hataları `MonaryoError` olarak fırlatılır:

```ts
try {
  await monaryo.getCustomerInfo();
} catch (error) {
  if (isMonaryoError(error)) {
    console.log(error.code, error.status, error.traceId, error.fields);
  }
}
```

- Sunucu kodları sözleşmedeki tabloyla aynıdır: `invalid_api_key`, `public_key_not_allowed`, `validation_failed`, `subscriber_not_found`, `store_verification_failed`, `store_not_configured`, `store_unavailable`, `product_not_configured`, `environment_mismatch`, `rate_limited`, `transaction_not_found`, `entitlement_not_found`, `invalid_nonce`, `offer_not_found`, `offer_not_eligible`, `test_store_disabled`, `insufficient_balance`, `idempotency_key_reused`, `client_spend_disabled`, `currency_not_found`, `balance_limit_exceeded`, `redemption_code_invalid`, `redemption_code_expired`, `redemption_code_used`, `return_url_not_allowed`, `buyer_required`, `already_subscribed`, `web_payments_not_configured`, `checkout_not_found`, `checkout_in_progress`, `checkout_rejected`, `no_web_subscription`, `secret_key_only` ve kupon kodları (`coupon_…`, 1.5.0).
- SDK'nın kendi kodları (`status` değeri `0` ya da HTTP durumu): `network_error`, `timeout`, `unexpected_response`, `http_error`, `configuration_error`, `secret_key_not_allowed`, `invalid_app_user_id`, `unsupported_paywall_schema`, `invalid_paywall_document`, `paywall_not_found`, `paywall_no_packages`, `signature_verification_failed`, `signature_verification_unavailable` (yalnız düşük seviyeli yardımcılar), `store_not_available`, `product_not_available`, `purchase_cancelled`, `purchase_in_progress`, `payment_pending`, `store_error`.
- Satın alma hatalarında `code` yanında isteğe bağlı iki alan bulunur (1.4.0, sözleşme 7.5): `failureReason` (`cancelled`, `pending`, `network_error`, `store_unavailable`, `billing_unavailable`, `insufficient_funds`, `feature_not_supported`, `product_not_available`, `product_already_owned`, `product_not_owned`, `offer_not_eligible`, `offer_invalid`, `not_entitled`, `developer_error`, `store_problem`; web'de `cancelled`, `pending`, `product_not_available`, `store_problem` üretilir) ve `storeCode` (mağazanın ham kodu). Satın alma dışındaki hatalarda ikisi de `null`'dır.
- ESM ve CJS kopyaları birlikte yüklendiğinde `instanceof` yerine `isMonaryoError` / `isMonaryoWebhookError` kullanın.

## Tipler

`CustomerInfo`, `VerificationResult`, `EntitlementVerificationMode`, `StoreOffer`, `OfferKind`, `StoreProduct`, `StoreTransaction`, `PurchaseResult`, `PurchaseOptions`, `WebProduct`, `Checkout`, `CheckoutBuyer`, `ResumeCheckoutResult`, `ManagementSession`, `CustomerCenterModel`, `EntitlementInfo`, `SubscriptionInfo`, `NonSubscriptionTransaction`, `Offerings`, `Offering`, `Package`, `PackageType`, `PlatformProductIds`, `LogInResult`, `MonaryoStorage`, `WebhookEvent`, `SubscriberUpdatedEvent`, `WalletWebhookEvent`, `UnknownWebhookEvent`, `TestWebhookEvent`, `WebhookReason`, `Wallet`, `WalletBalance`, `WalletTransaction`, `WalletTransactionPage`, `WalletOperation` ve diğerleri iki giriş noktasından da dışa aktarılır. Zaman alanları ISO 8601 UTC metnidir.

## Geliştirme

```sh
npm install
npm run build      # dist/esm ve dist/cjs, .d.ts dosyalarıyla
npm test           # derler ve node:test ile testleri çalıştırır
npm run typecheck  # tsc --noEmit
```
