# monaryo_flutter

English: [README.en.md](README.en.md)

Monaryo abonelik ve uygulama içi satın alma altyapısının resmi Flutter SDK'sı.
Mağaza işlemleri resmi [`in_app_purchase`](https://pub.dev/packages/in_app_purchase) eklentisiyle yapılır,
her işlem Monaryo sunucusunda doğrulanır. SDK, `contracts/sdk-v1.md` sözleşmesine uyar.

## Gereksinimler

- Flutter 3.38+, Dart 3.10+
- iOS 15+ (StoreKit 2 zorunlu; Monaryo `Transaction.jwsRepresentation` ile doğrular)
- Android: Google Play Billing (minSdk, `in_app_purchase_android` gereksinimine göre)
- Flutter web, Windows, Linux ve macOS: [web ödemesi](#web-ödemesi-flutter-web-ve-masaüstü)

## Kurulum

```yaml
dependencies:
  monaryo_flutter: ^1.5.0
```

iOS projesinde `ios/Podfile` içinde `platform :ios, '15.0'` olmalıdır.

## Başlatma

```dart
import 'package:monaryo_flutter/monaryo_flutter.dart';

await Monaryo.configure(
  apiKey: 'mpk_...',                      // yalnız herkese açık anahtar; msk_ reddedilir
  appUserId: 'user_42',                   // isteğe bağlı; verilmezse $anon:<uuid>
  baseUrl: 'https://api.monaryo.com',     // yerel geliştirme: http://localhost:8080
  consumableProductIds: {'coins_100'},    // tüketilebilir ürünler
  entitlementVerification: EntitlementVerificationMode.informational, // varsayılan
  signingPublicKeys: <String>[],          // isteğe bağlı gömülü Ed25519 anahtarları (base64)
  useTestStore: false,                    // true: gerçek mağaza yerine Test Store
  logLevel: MonaryoLogLevel.warn,         // none, error, warn (varsayılan), info, debug
);
```

`configure` uygulama açılışında, mümkün olduğunca erken çağrılmalıdır; SDK bu sırada mağaza
işlem akışını dinlemeye başlar ve tamamlanmamış işlemleri sunucuya bildirir.

## Kullanım

```dart
final Monaryo monaryo = Monaryo.instance;

// Haklar (5 dk önbellek; ağ yoksa önbellekteki değer döner)
final CustomerInfo info = await monaryo.getCustomerInfo();
final bool premium = info.isEntitled('premium');

// Teklifler (fiyatlar mağazadan yerel olarak gelir)
final Offerings offerings = await monaryo.getOfferings();
for (final Package p in offerings.current?.availablePackages ?? <Package>[]) {
  print('${p.identifier}: ${p.price}');
}

// Satın alma
try {
  final CustomerInfo updated = await monaryo.purchase(offerings.current!.annual!);
} on MonaryoPurchaseCancelled {
  // kullanıcı vazgeçti
} on MonaryoException catch (e) {
  print('${e.code} ${e.status} ${e.traceId}');
}

// Geri yükleme
final CustomerInfo restored = await monaryo.restorePurchases();

// Kimlik
final LogInResult result = await monaryo.logIn('user_42');
await monaryo.logOut(); // yeni anonim kimlik

// Değişiklikleri dinleme
monaryo.customerInfoStream.listen((CustomerInfo info) { /* arayüzü güncelle */ });

// Öznitelikler (null siler)
final SetAttributesResult attrs = await monaryo.setAttributes(<String, String?>{
  r'$email': 'ayse@example.com',
  'favorite_team': 'Fenerbahçe',
  'plan_hint': null,
});
print('${attrs.updated} ${attrs.deleted} ${attrs.ignored}');
await monaryo.setDisplayName('Ayşe');
await monaryo.setPushToken(token);        // iOS: $apnsTokens, Android: $fcmTokens
await monaryo.setAdvertisingId(adId);     // iOS: $idfa, Android: $gpsAdId
await monaryo.setAttConsentStatus(AttConsentStatus.authorized); // yalnız iOS'ta anlamlı
```

Öznitelik çağrıları o anki kimlik (anonim olabilir) için `POST /sdk/v1/subscribers/{id}/attributes` yapar. Kısayollar: `setEmail`, `setDisplayName`, `setPhoneNumber`, `setPushToken`, `setAttConsentStatus`, `setAdvertisingId`; anahtar sabitleri `SubscriberAttributeKeys` içindedir (1.3.0: `refundDataConsent` = `$refundDataConsent`, Apple iade incelemesi için bilgi paylaşma izni). Rezerve listede olmayan `$` anahtarları (`$ip` dahil; SDK `$ip` göndermez), `^[A-Za-z][A-Za-z0-9_.-]{0,39}$` desenine uymayan anahtarlar, 500 karakteri aşan değerler ve tek çağrıda 50'den fazla (ya da hiç) anahtar istek gönderilmeden `MonaryoException` (`validation_failed`, `status: null`, hatalı anahtarlar `fields` içinde) ile reddedilir.

## Web ödemesi (Flutter web ve masaüstü)

Uygulama mağazası olmayan ortamlarda `purchase`, konsolda bağladığınız ödeme sağlayıcısının (Stripe, Paddle, iyzico)
ödeme sayfasını açar (sözleşme 3.11). Kart bilgisi yalnız sağlayıcının sayfasında girilir; SDK ve Monaryo görmez.

> **iOS ve Android:** SDK bu platformlarda web ödemesini hiçbir ayarla başlatmaz. Mağaza kuralları gereği uygulama içi
> dijital ürünler App Store ve Google Play satın almasıyla satılır; mevcut akış değişmez.

> **Gizli anahtar:** Uygulamaya yalnız `mpk_` konur. `msk_` anahtarını web, masaüstü ya da mobil uygulamaya **koymayın**.

```dart
// runApp'ten önce çağırın: dönüş parametresi yönlendirici adresi değiştirmeden okunur.
await Monaryo.configure(
  apiKey: 'mpk_...',
  checkout: CheckoutMode.redirect,                    // web: redirect (varsayılan) | popup
  successUrl: 'https://app.acme.com/odeme/tamam',     // web: verilmezse bulunulan sayfa
  cancelUrl: 'https://app.acme.com/fiyatlar',
  openCheckoutUrl: (Uri url) => launchUrl(url),       // masaüstü: isteğe bağlı (url_launcher)
);

// Web: ödeme sayfasından dönüşün sonucu (configure sırasında kendiliğinden başlar)
final ResumeCheckoutResult? result = await Monaryo.instance.resumeCheckout();
if (result?.status == ResumeCheckoutStatus.completed) {
  print(result!.customerInfo!.isEntitled('premium'));
}

// Satın alma; masaüstünde ve popup kipinde sonuç burada beklenir
final CheckoutCancellation cancellation = CheckoutCancellation();
try {
  await Monaryo.instance.purchase(
    package,
    options: PurchaseOptions(
      cancellation: cancellation,                     // "Vazgeç" düğmesi: cancellation.cancel()
      buyer: const CheckoutBuyer(email: 'ada@example.com'),
    ),
  );
} on MonaryoPurchaseCancelled {
  // vazgeçildi ya da oturumun süresi doldu
}
```

| Platform | Varsayılan | Açılış |
|---|---|---|
| Flutter web | Web ödemesi | Aynı sekme ya da `CheckoutMode.popup`. Popup engellenirse aynı sekmeye düşülür. |
| Windows, Linux | Web ödemesi | Sistem tarayıcısı; SDK sonucu bekler, `CheckoutCancellation` ile iptal edilir. |
| macOS | App Store (StoreKit) | Mac App Store dışında dağıtıyorsanız `webCheckout: true` verin; sistem tarayıcısı açılır. |
| iOS, Android | Mağaza | Web ödemesi yoktur. |

- **Kapatma**: `webCheckout: false` ile web ödemesi kapanır. `useTestStore: true` ya da özel `store` verildiğinde de
  kapalıdır; Test Store davranışı değişmez. Durum `Monaryo.usesWebCheckout` ile okunur.
- **Fiyat**: `getOfferings` yalnız web fiyatı olan paketleri `WebProductDetails` ile döndürür (`Package.webProduct`: dönem,
  deneme süresi, sağlayıcı). `MonaryoPaywall` bu fiyatı, aylık karşılığı ve deneme gününü gösterir.
- **Dönüş adresleri**: `successUrl` ve `cancelUrl` `https` olmalı, kökenleri konsoldaki **izinli dönüş adresleri**
  listesinde bulunmalıdır; yoksa `return_url_not_allowed`. Sandbox uygulamada `http://localhost` da kabul edilir.
  Masaüstünde dönüş adresi gönderilmez; ödeme sonunda Monaryo'nun "uygulamaya dönebilirsiniz" sayfası açılır.
- **Sonuç her zaman sunucudan okunur**: adresteki `monaryo_checkout` ödeme kanıtı değildir. SDK durumu 2 saniyede bir, en
  çok 10 dakika sorar; kesinleşince dönüş parametrelerini adresten kaldırır.
- **Popup**: `purchase` doğrudan dokunma işleyicisinde, öncesinde `await` olmadan çağrılmalıdır; yoksa tarayıcı engeller.
- **Çift ödeme önlemi**: `Idempotency-Key` istekten önce cihazda saklanır; ağ hatasında ve uygulama yeniden açılınca aynı
  ödeme için aynı anahtar gider, açık oturum yeniden kullanılır. `logOut` bu kaydı siler.
- **Alıcı bilgisi**: iyzico `name`, `surname`, `email`, `phone`, `identityNumber`, `address`, `city`, `country` ister;
  eksikse `buyer_required` döner ve `fields` eksikleri sayar. `CheckoutBuyer` cihazda saklanmaz.
- **Masaüstünde tarayıcı**: `openCheckoutUrl` verilmezse işletim sisteminin varsayılan tarayıcısı açılır; açılamazsa
  `store_not_available`. Sandbox'lı macOS uygulamasında `openCheckoutUrl` verin; ağ isteği için
  `com.apple.security.network.client` yetkisi gerekir.
- **Hatalar**: web fiyatı yoksa `store_not_available`, ödeme 10 dakikada sonuçlanmazsa `payment_pending`, başarısızsa
  `store_error`, başka bir ödeme sürüyorsa `purchase_in_progress`; sunucudan `already_subscribed`,
  `web_payments_not_configured`, `return_url_not_allowed`, `buyer_required`.

### Web aboneliğini yönetme

Yönetim oturumu yalnız sunucunuzda, gizli anahtarla açılır: sunucunuz oturumu doğrulanmış kullanıcı için
`POST /sdk/v1/subscribers/{appUserId}/management-session` çağırır ve dönen `url` değerini uygulamaya verir.

```dart
MonaryoCustomerCenter(
  onOpenUrl: (Uri url) => launchUrl(url),
  getWebManagementUrl: () => myBackend.createManagementUrl(), // kendi sunucunuz; https adres döndürür
);
```

Verilmezse Customer Center web aboneliği için App Store ya da Google Play sayfası açmaz; aboneliğin web üzerinden
alındığını ve nereden yönetileceğini açıklar.

## Uygulamadan web ödemesi (1.5.0)

Paketi mağaza yerine kendi ödeme sağlayıcınızda (Stripe, Paddle, iyzico) satarak mağaza komisyonunu ödemezsiniz. Konsolda
**Web ödemeleri → Ayarlar → Uygulamadan web ödemesi**'ni açın ve sunulacak ülkeleri seçin (boş liste: her ülke).

```dart
if (await Monaryo.instance.isWebPurchaseAvailable(package)) {
  // "Web ile satın al" düğmesini gösterin
  final CustomerInfo info = await Monaryo.instance.purchaseOnWeb(package);
}
```

- Sayfa uygulama içinde açılır (iOS'ta Safari görünümü, Android'de Custom Tab); ödeme tamamlanınca güncel `CustomerInfo` döner.
- Kupon: `purchaseOnWeb(package, couponCode: 'BAHAR20')` (Flutter web ve masaüstünde `purchase(package, options: PurchaseOptions(couponCode: 'BAHAR20'))`).
  Kod konsolda tanımlı olmalıdır; boşluklar kırpılır, büyük harfe çevrilmez, boşsa gönderilmez. Kupon uygulanamazsa oturum
  açılmaz ve sunucunun `coupon_…` koduyla (`coupon_provider_unsupported`, `coupon_duration_unsupported`, `coupon_trial_unsupported`…)
  `MonaryoException` fırlatılır.
- Ödemeden kapatılırsa `purchase_cancelled`; ayar kapalıysa `web_checkout_not_allowed`; mağaza ülkesi seçilmemişse
  `web_checkout_country_not_allowed`; sağlayıcı ödemeyi tamamlamazsa `checkout_failed`.
- Mağaza kuralları ülkeye göre değişir (ör. ABD'de App Store dış bağlantıya izin verir). Hangi ülkelerde sunacağınız sizin
  sorumluluğunuzdadır.

## Web satın alma bağlantısı (kullanma kodu)

Satın alma bağlantısından kimliksiz ödeyen alıcı, ödeme sonuç sayfasında tek kullanımlık bir kod ve uygulamanızı açan bir düğme görür.
Düğmenin adresi kodu `monaryo_code` parametresiyle taşır. Adresi ya da kodu `redeemWebPurchase` ile verin; satın alma o anki kullanıcıya bağlanır:

```dart
// `link`: uygulamayı açan adres ya da alıcının elle yazdığı kod
final info = await Monaryo.instance.redeemWebPurchase(link);
```

- Kod 60 dakika geçerlidir; süresi dolarsa (`redemption_code_expired`) alıcı ödeme sonuç sayfasını yenileyip yeni kod alır.
- Yanlış kod `redemption_code_invalid`, başka bir kullanıcıya bağlanmış satın alma `redemption_code_used`, art arda deneme `rate_limited`
  verir. Kod içermeyen değer istek gönderilmeden `validation_failed` ile reddedilir.
- Aynı kodu aynı kullanıcıyla yeniden göndermek zararsızdır. Giriş yaptırıyorsanız önce `logIn`, sonra `redeemWebPurchase` çağırın.

Ayrıntı: [sözleşme 3.16](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

## Oyun cüzdanı (sanal para)

```dart
final Wallet wallet = await monaryo.getWallet();
for (final WalletBalance b in wallet.balances) {
  print('${b.name}: ${b.balance}');
}

try {
  final WalletOperation result = await monaryo.spendCurrency(
    currency: 'gems',
    amount: 50,
    reference: 'sword_of_dawn',
  );
  print(result.balance); // harcamadan sonraki bakiye
} on MonaryoException catch (e) {
  if (e.code == MonaryoErrorCode.insufficientBalance) {
    openGemStore();
  } else {
    pendingKey = e.idempotencyKey; // sonuç belirsizse aynı anahtarla yineleyin
  }
}

WalletTransactionPage page = await monaryo.getWalletTransactions(currency: 'gems', limit: 50);
if (page.nextCursor != null) {
  page = await monaryo.getWalletTransactions(currency: 'gems', limit: 50, cursor: page.nextCursor);
}
```

- Bakiyeler önbelleğe alınmaz; ağ yoksa hata döner. Satın almadan sonra `getWallet()` çağrısını satın alma sonucunda ya da `CustomerInfo` dinleyicisinde yineleyin.
- `spendCurrency` her çağrıda bir `Idempotency-Key` üretir ve `429`/`502`/`503`/`504` ile ağ hatalarındaki otomatik denemelerde aynısını gönderir. Harcama çevrimdışı kuyruğa alınmaz; gösterilecek bakiye yalnız sunucu yanıtıdır.
- Sonuç belirsiz kalırsa aynı girdiyi `MonaryoException.idempotencyKey` ile ve **kimlik değişmeden** yineleyin (anahtar sunucuda abone kimliğine bağlıdır); harcama en çok bir kez uygulanır.
- Tutar 1–1.000.000.000 arası tamsayıdır; geçersiz girdi istek gönderilmeden `validation_failed` ile reddedilir. Sunucu kodları: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`, `balance_limit_exceeded`.
- `reason` açık bir kümedir: `purchase`, `grant`, `spend`, `refund`, `adjustment`, `expire`; bilinmeyen değer ham haliyle korunur. Yanıt imzasının sonucu `verification` alanındadır.

## Yerel paywall

Konsolda yayınlanan paywall belgesi (`contracts/paywall-v1.json`) `getOfferings` yanıtındaki teklifte
`offering.paywall` olarak gelir ve `MonaryoPaywall` widget'ıyla yerel Flutter bileşenleriyle çizilir
(web görünümü yok). Paywall yoksa alan `null` olur; mevcut akış değişmez.

```dart
await Monaryo.configure(apiKey: 'mpk_...', appVersion: '1.4.0'); // appVersion isteğe bağlı

final Offerings offerings = await Monaryo.instance.getOfferings();
final Offering offering = offerings.current!;
if (offering.paywall?.isRenderable ?? false) {
  await Navigator.of(context).push(MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (BuildContext context) => MonaryoPaywall(
      offering: offering,
      onPurchaseCompleted: (CustomerInfo info) => Navigator.of(context).pop(),
      onRestoreCompleted: (CustomerInfo info) => Navigator.of(context).pop(),
      onDismiss: () => Navigator.of(context).pop(),
      // SDK bağlantı açmaz; örn. url_launcher ile:
      onOpenUrl: (Uri url) => launchUrl(url, mode: LaunchMode.externalApplication),
      onError: (MonaryoException e) => debugPrint(e.toString()),
    ),
  ));
}
```

- **Yerel ayar**: cihazın tam etiketi (`pt-BR`) → dil (`pt`) → `defaultLocale`; eksik anahtar `defaultLocale`
  metninden tamamlanır. Uygulama içi dil seçimi için `locale:` parametresi verilebilir.
- **RTL**: seçilen yerel ayarın dili `ar, fa, he, ur, ps, sd, yi, dv, ug` ise düzen sağdan sola çizilir.
- **Tema**: cihaz koyu temadaysa `theme.dark`, değilse `theme.light` paleti.
- **Yer tutucular**: `{{price}}`, `{{period}}`, `{{pricePerMonth}}`, `{{trialDays}}`, `{{productName}}` seçili
  paketin mağaza ürününden doldurulur. Ücretsiz deneme varsa CTA `trialTextKey` metnini kullanır.
  Dönem adları ve hata mesajları SDK'da 30 dilde vardır (listede olmayan dilde İngilizce).
- **Paketler**: mağazada bulunmayan paket atlanır; hiç paket kalmazsa paywall çizilmez (`paywall_no_packages`).
- **Satın alma**: CTA `purchase`, "Satın alımları geri yükle" `restorePurchases` çağırır; işlem sürerken düğmeler
  kapalıdır ve ilerleme gösterilir. İptal sessizdir; diğer hatalarda kısa bir mesaj gösterilir ve `onError` çağrılır.
  Paywall satın alma sonrası kendiliğinden kapanmaz.
- **Bağlantılar**: `onOpenUrl` verilmezse Koşullar/Gizlilik bağlantıları metin olarak görünür ama dokunulamaz;
  mağaza yönergeleri gereği üretimde verilmelidir. `onDismiss` verilmezse kapatma `Navigator.maybePop` çağırır.
- **Erişilebilirlik**: metinler sistem yazı boyutunu izler (içerik kaydırılabilir), paket seçenekleri seçili
  durumunu ekran okuyucuya bildirir, `altKey` olmayan görseller dekoratif sayılır. Yüklenemeyen görsel yer kaplamaz.
- **Şema**: `schemaVersion` 1'den büyükse paywall çizilmez; `offering.paywall.documentError.code` =
  `paywall_unsupported_schema`. Çizim mantığı widget'tan bağımsız `PaywallRenderModel` içindedir.

### Geri sayım, video, sekmeler ve çıkış teklifi (1.4.0)

- **Geri sayım**: süreli sayaç kullanıcının cihazında ilk gösterimde başlar ve saklanır; biten sayaç yeniden başlamaz. Bitince
  gizlenir, metin değiştirir ya da paketleri belgede seçilen başka bir teklife geçirir (satın alma ve olaylar da o teklifle yapılır).
- **Sekmeler ve koşullar**: paket listesi seçili sekmeye göre süzülür. Bileşenler deneme uygunluğu, paket, sekme, platform, dil,
  ülke, sayaç ve özel değişkene göre gizlenebilir.
- **Özel değişkenler**: metinlerdeki `{{custom.ad}}` değerini paywall'u çizmeden önce verin. Değer yalnız bellekte tutulur,
  sunucuya gönderilmez ve `logOut` ile silinir; verilmezse belgedeki varsayılan yazılır.

```dart
Monaryo.instance.setPaywallVariables(<String, String>{'firstName': 'Ada'});
```

- **Video**: Flutter web'de tarayıcının oynatıcısıyla gösterilir. iOS, Android ve masaüstünde SDK ek bağımlılık getirmemek için
  video oynatmaz; `videoBuilder` ile kendi oynatıcınızı verin, yoksa kapak görseli gösterilir. `video.autoplay` `false` ise
  (sesli video ya da hareket azaltma) oynatmayı kullanıcı başlatmalıdır. Cihazın veri tasarrufu ayarı SDK'dan okunamaz;
  uygulamanız biliyorsa ayrıca dikkate alın.

```dart
MonaryoPaywall(
  offering: offering,
  // AppVideo: uygulamanızın oynatıcı widget'ı (ör. video_player paketiyle).
  videoBuilder: (BuildContext context, PaywallVideo video) => AppVideo(
    url: video.url,
    poster: video.posterUrl,
    muted: video.muted,
    loop: video.loop,
    autoplay: video.autoplay,
  ),
)
```

- **Yana kaydırılan sayfalar**: kullanıcı dokununca, hareket azaltma ya da ekran okuyucu açıkken kendiliğinden ilerlemez.
- **Çıkış teklifi**: kullanıcı satın almadan kapatınca (kapatma düğmesi; Android'de geri tuşu da) ikinci ekran paywall'un yerinde,
  konsolda seçilen sıklık içinde bir kez gösterilir. `onDismiss` ikinci ekran kapanınca çağrılır. iOS'ta kaydırarak geri dönme
  hareketi durdurulmaz; o yolla kapatılan paywall'da çıkış teklifi gösterilmez.
- **Çıkış anketi** (1.5.0): belgede `exitSurvey` varsa kullanıcı satın almadan kapatınca "neden?" sorusu alt sayfada
  (`showModalBottomSheet`) sorulur. Çıkış teklifi sırası geldiyse önce o gösterilir; anket ancak o da satın alınmadan kapanınca gelir.
  Sıklık (`session`: uygulama açıldığından beri bir kez; `days`: cihazda o kadar günde bir kez) ve örnekleme oranı (`sampleRate`,
  verilmezse yüzde 100) cihazda uygulanır. Seçilen yanıt `paywall_survey_response` olayıyla (`surveyOption`) gönderilir; "Geç"
  olay üretmez. `onDismiss` anket kapanınca bir kez çağrılır. Soru ve seçenekler belgenin metinlerinden, "Geç" SDK'nın 30 dilinden
  gelir; sağdan sola dillerde sayfa aynalanır.

### Paywall olayları

`MonaryoPaywall` görününce `paywall_impression`, CTA'da `purchase_started`, satın almadan kapatılınca (kapatma
düğmesi ya da geri hareketiyle kaldırılma) `paywall_close` olayını `POST /sdk/v1/events` ile gönderir. Kendi
paywall'unu çizen uygulamalar `Monaryo.instance.trackPaywallEvent(PaywallEventType.paywallImpression, offering: …)`
kullanabilir. Olaylar UUID v4 kimlikle cihazda kalıcı kuyruğa alınır (en çok 100), başarıda silinir, `429` dışındaki
`4xx` yanıtlarında düşürülür, ağ hatası/`429`/`5xx` durumunda aynı kimlikle yeniden gönderilir (açılışta da denenir).

### Satın alma denemesi olayları (1.4.0)

SDK her satın alma ve geri yükleme denemesinin sonucunu aynı kuyruğa **kendisi** yazar (sözleşme 3.6.1); uygulamanın bir şey
çağırması gerekmez. Başarısız ve yarıda kalan denemeler panelde bu olaylardan görünür.

| Olay | Ne zaman |
|---|---|
| `purchase_completed` | Mağaza satın alması başarılı oldu ve Monaryo doğruladı |
| `purchase_cancelled` | Kullanıcı mağaza ekranını satın almadan kapattı |
| `purchase_pending` | Ödeme onay bekliyor; onaylanınca ayrıca `purchase_completed` gönderilir |
| `purchase_failed` | Mağaza hata verdi ya da Monaryo satın almayı doğrulamadı (`errorCode`, varsa `storeCode`) |
| `restore_completed`, `restore_failed` | `restorePurchases()` bitti ya da hata verdi |

- Kapsam: `purchase` (teklifli satın alma dahil), `changeSubscription`, `MonaryoPaywall`, web/masaüstü ödemesi ve
  `restorePurchases`. Her denemede tam bir sonuç olayı vardır.
- `store`: `apple`, `google`, `amazon` (`monaryo_flutter_amazon`), web ödemesinde sağlayıcı (`stripe`, `paddle`, `iyzico`),
  Test Store'da `test`.
- `errorCode`: mağaza hatasında aşağıdaki [hata nedeni](#satın-alma-hata-nedenleri-1-4-0), Monaryo'nun reddinde sunucunun kodu
  (ör. `store_verification_failed`), Monaryo'ya ulaşılamadıysa `network_error`.
- Paket bağlamı (`offeringId`, `packageId`) her zaman, paywall bağlamı (`paywallId`, sürüm, deney, yerleşim, dil) satın alma
  `MonaryoPaywall`'dan ya da `trackPaywallEvent(PaywallEventType.purchaseStarted, …)` çağrısından sonraki bir dakika içinde
  başladıysa eklenir.
- Gözlemci kipinde satın almayı uygulama yaptığı için gönderilmez. Olay gönderilemese de satın almanın sonucu ve fırlatılan
  hata değişmez; olay kuyrukta kalır (`Monaryo.instance.pendingPurchaseEvents`).
- Web ödemesinde `restorePurchases` olay göndermez: geri yüklemenin sağlayıcısı belli değildir.

## Plan değişimi (yükseltme ve düşürme)

```dart
await Monaryo.instance.changeSubscription(annual);
// Kipi kendiniz seçin; birden fazla etkin abonelik varsa eskisini de bildirin:
await Monaryo.instance.changeSubscription(
  annual,
  replacementMode: SubscriptionReplacementMode.deferred,
  oldProductId: 'premium_monthly',
);
```

- **Google Play:** eski satın alma jetonu cihazdan otomatik bulunur. Sunucu eski aboneliği kapatır, haklar çakışmaz. Dönem
  sonuna ertelenen değişimde dönen `CustomerInfo` o ana dek eski ürünü gösterir. Değiştirilecek abonelik yoksa
  `no_active_subscription`, birden fazlaysa ve eski ürün verilmediyse `validation_failed` döner.
- **App Store:** değişimi abonelik grubu yönetir: yükseltme hemen, düşürme dönem sonunda geçerli olur; farklı gruplarda iki
  abonelik birlikte sürer. Değişim kipi ve eski ürün yok sayılır.
- **Web ödemesi:** `unsupported_platform`; plan, ödeme sağlayıcısının yönetim sayfasından değiştirilir.
- **Test Store:** olağan test satın alması yapılır.

| Kip | Ne olur |
|---|---|
| `automatic` (varsayılan) | Birim zamandaki fiyat artıyorsa `chargeProratedPrice`, düşüyorsa `deferred`, karşılaştırılamıyorsa `withTimeProration`, ön ödemeli plana geçişte `chargeFullPrice`. Aynı aboneliğin temel planları arasında Play Console'daki ayar geçerlidir |
| `withTimeProration` | Hemen geçer; kalan değer yeni planın süresine eklenir |
| `chargeProratedPrice` | Hemen geçer; fiyat farkı alınır, yenileme tarihi değişmez (yalnız yükseltme) |
| `withoutProration` | Hemen geçer; yeni fiyat sonraki yenilemede alınır |
| `chargeFullPrice` | Hemen geçer ve tam fiyat alınır; kalan değer süre olarak eklenir |
| `deferred` | Yeni plan dönem sonunda başlar |

## Gözlemci kipi

Kendi satın alma kodunuzu koruyup Monaryo'yu yalnız kayıt, hak ve raporlama için kullanmak isterseniz:

```dart
await Monaryo.configure(apiKey: 'mpk_…', observerMode: true);

// in_app_purchase akışı kendiliğinden dinlenir. Başka bir satın alma kitaplığı kullanıyorsanız:
await Monaryo.instance.recordPurchase(
  productId: 'com.acme.premium.annual',
  transactionId: transactionId, // iOS
  purchaseToken: purchaseToken, // Android
);
```

- SDK işlemi bitirmez, onaylamaz (acknowledge) ve tüketmez; sunucu da Play onayını size bırakır. Play, üç gün içinde
  onaylanmayan satın almayı iade eder.
- Tüketilebilir ürünü `recordPurchase` başarıyla döndükten **sonra** bitirin ya da tüketin; bitirilen ürün cihazda bulunamaz.
- Bu sürümün ilk açılışında bir kez `syncPurchases()` çağırarak var olan aboneleri aktarın.
- Satın alma, plan değişimi ve hazır paywall `observer_mode_enabled` verir. `recordPurchase` kip kapalıyken `observer_mode_required`
  verir. `observerMode`, `useTestStore` ile birlikte kullanılamaz.
- Web ödemesi kullanılan platformlarda karşılığı yoktur: ödemeyi Monaryo başlatır ve kaydeder. `observerMode` yok sayılır, `recordPurchase`
  `unsupported_platform` verir.

## Yerleşimler (placement)

Aynı uygulamanın farklı yerlerinde (ör. ilk açılış, ayarlar) hangi teklifin ve paywall'un gösterileceğini konsoldan seçin:

```dart
final Offerings offerings = await Monaryo.instance.getOfferings(placement: 'onboarding');

// ya da doğrudan:
MonaryoPlacementPaywall(placement: 'onboarding', onOpenUrl: (Uri url) => launchUrl(url))
```

Geçerli teklif, konsolda bu yerleşime atanmış tekliftir. Son başarılı yanıt yerleşim başına saklanır (en çok 20) ve ağ yoksa
kullanılır; önbelleği olmayan yerleşim genel teklife düşmez. Paywall olayları yerleşimle birlikte raporlanır. Yerleşimsiz
çağrılar eskisi gibi çalışır.

## Karşılama akışları (onboarding flows)

Konsolda yayınlanan karşılama akışını (`contracts/flow-v1.json`) en üstteki `Navigator` üzerinde tam ekran gösterir (1.3.0):

```dart
try {
  final FlowResult result = await Monaryo.instance.presentFlow(
    context,
    'onboarding',
    onRequestNotifications: requestNotificationPermission, // Future<bool> döndüren kendi izin isteğiniz
    onOpenUrl: (Uri url) => launchUrl(url),                // ör. url_launcher
  );
  if (result.status == FlowResultStatus.completed) print(result.answers); // {goal: [fitness]}
} on MonaryoException {
  // flow_not_found, network_error …: uygulama kendi ilk ekranıyla sürer
}

// Widget ağacında çizmek için:
final MonaryoFlow flow = await Monaryo.instance.getFlow('onboarding');
MonaryoFlowView(flow: flow, onFinished: (FlowResult result) => setState(() => _onboarded = true));
```

Ekran ve yanıt olaylarını (`flow_viewed`, `flow_screen_viewed`, `flow_answer`, `flow_completed`, `flow_dismissed`) SDK gönderir.
Bir soru öznitelik anahtarı tanımlıyorsa yanıtı sunucu abone özniteliği olarak yazar; ayrı `setAttributes` çağrısı gerekmez.
SDK bildirim izni istemez: akıştaki `requestNotifications` eyleminde `onRequestNotifications` çağrılır, verilmezse akış hemen sürer.
SDK'nın tanımadığı bileşen türleri atlanır; `showPaywall` eylemi yerleşimin paywall'unu açar.
İndirme ve çizim hataları `MonaryoException` olarak fırlatılır (`flow_not_found`, `network_error`; `Navigator` yoksa
`presentation_unavailable`). iOS ve Android'de bağlantı düğmeleri için `onOpenUrl` verin; web ve masaüstünde verilmezse sistem
tarayıcısı açılır.

## Amazon Appstore

Fire tablet, Fire TV ve Amazon Appstore'dan dağıtılan Android yapıları için isteğe bağlı destek (Amazon Appstore SDK 3.0.9).
Varsayılan mağaza Google Play'dir. Amazon ve Google Play için ayrı yapı çıkarın; mağaza yapılandırmayla seçilir, cihazdan tahmin
edilmez. **iOS'ta ve web'de Amazon Appstore yoktur.** Öteki platformlarda `AmazonAppstore()` ve `recordAmazonPurchase` `unsupported_platform` verir.

1. İsteğe bağlı paketi ekleyin:

   ```yaml
   dependencies:
     monaryo_flutter_amazon: ^1.5.0
   ```
2. `android/gradle.properties` dosyasına ekleyin. Ayar yokken pakete Amazon'dan hiçbir şey girmez:

   ```properties
   monaryoAmazon=true
   ```
3. `AppstoreAuthenticationKey.pem` dosyasını indirin (Amazon Developer Console > My Apps > uygulama > Additional information > **View public key**) ve `android/app/src/main/assets/` altına koyun. Dosya yoksa Amazon satın almayı başlatmaz; logcat `DATA_AUTH_KEY_LOAD_FAILURE` yazar.
4. Monaryo konsolunda Amazon SKU'larını ürün olarak ekleyip paketlere bağlayın (abonelikte dönem SKU'su) ve paylaşılan anahtarı girin: `docs/amazon-appstore.md`.
5. Mağazayı yapılandırmada seçin:

```dart
import 'package:flutter/foundation.dart';
import 'package:monaryo_flutter_amazon/monaryo_flutter_amazon.dart';

final bool android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
await Monaryo.configure(apiKey: 'mpk_…', store: android ? AmazonAppstore() : null);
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
  Amazon temsilcisi üzerinden açar; açık değilse `store_not_available`.
- **Teklifler:** deneme ve tanıtım fiyatı uygun kullanıcıya kendiliğinden uygulanır. Teklif seçerek satın alma ve teklif kodu
  `offer_not_supported` verir.
- **Gözlemci kipi:** Amazon SDK'sı ve dinleyicisi uygulamanındır, `monaryoAmazon` ayarı gerekmez. Fişi
  `recordAmazonPurchase(receiptId:, amazonUserId:, priceMicros:, currency:)` ile bildirin, `notifyFulfillment`'ı başarılı yanıttan sonra
  kendiniz çağırın. Geri yükleme ve `syncPurchases` bu kipte `observer_mode_enabled` verir; paketler fiyatsız gelir.
- **Yönetim:** Amazon abonelik yönetim adresi vermez. Customer Center, aboneliğin Amazon hesabından yönetildiğini yazar.

Sınama: cihaza Amazon App Tester kurun, Developer Console'dan indirdiğiniz `amazon.sdktester.json` dosyasını `/sdcard/` altına kopyalayın
ve sandbox kipini açın. App Tester fişini yalnız Monaryo'daki **sandbox** uygulaması kabul eder.

```bash
adb push amazon.sdktester.json /sdcard/amazon.sdktester.json
adb shell setprop debug.amazon.sandboxmode debug   # kapatmak için: none
```

## İmzalı yanıt doğrulama (1.1.0)

Monaryo `/sdk/v1/*` yanıtlarını Ed25519 ile imzalar (sözleşme 3.7). SDK her istekte 16 baytlık rastgele
`X-Monaryo-Nonce` gönderir; yanıttaki imzayı, nonce'u, zaman damgasını (±5 dk) ve gövde özetini doğrular.

```dart
final CustomerInfo info = await Monaryo.instance.getCustomerInfo();
switch (info.verification) {
  case VerificationResult.verified:     // imza geçerli
  case VerificationResult.failed:       // informational kipte haklar yine döner
  case VerificationResult.notRequested: // disabled kip ya da eski önbellek kaydı
}
```

- `disabled`: doğrulama ve nonce yok. `informational` (varsayılan): sonuç `CustomerInfo.verification` alanına yazılır.
  `enforced`: güvenilmez yanıtta `signature_verification_failed` hatası; önbellek (CustomerInfo, teklifler) güncellenmez.
  Yalnız doğrulanamayan `429`/`5xx` yanıtları gövdesi okunmadan geçici sunucu hatası olur.
- Anahtar: `signingPublicKeys` verilirse yalnız bu anahtarlar kullanılır. Verilmezse `GET /sdk/v1/keys` ilk ihtiyaçta
  okunur ve `shared_preferences` içinde saklanır (TOFU); bilinmeyen `keyId` gelirse (anahtar döndürme) uç yeniden okunur
  (aynı `keyId` için en çok dakikada bir).
- Ed25519 için saf Dart [`cryptography`](https://pub.dev/packages/cryptography) paketi, SHA-256 için
  [`crypto`](https://pub.dev/packages/crypto) kullanılır.

## Sunucuya ulaşılamazken geçici hak

Satın alma tamamlandığında Monaryo sunucusuna ulaşılamıyorsa (ağ hatası ya da `5xx`) SDK, App Store ya da Google Play işlemini cihazda doğrulayıp hakkı
geçici olarak açar. `purchase` hata vermez ve dönen hakta `isProvisional` `true` olur: cihazda doğrulandı, sunucu henüz onaylamadı.

```dart
await Monaryo.configure(apiKey: 'mpk_...', offlinePurchaseAccess: true); // false: kapalı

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
- Amazon Appstore, web ve masaüstünde yoktur: cihazda doğrulanabilen mağaza işlemi bulunmaz.
- Kendi `MonaryoStore` uygulamanızı yazdıysanız mağazanın doğruladığı işlemde `isDeviceVerified` değerini `true` verin; verilmezse hak açılmaz.

Kuralların tamamı: [sözleşme 7.7](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

## Apple Ads kaynağı

İndirmenin hangi Apple Ads kampanyasından geldiğini müşteri kaydına yazar. Yalnız siz çağırınca çalışır; SDK kendiliğinden jeton toplamaz.

```dart
final AppleAdsAttributionStatus status =
    await Monaryo.instance.collectAppleAdsAttribution(); // pending, attributed, notAttributed, unknown
```

- İlk açılışta bir kez çağırın. Sonuç genellikle birkaç saniyede sunucuda yazılır; sonucu bilinen müşteride yeni istek Apple'a gitmez.
- Müşterinin `$appleAds…` özniteliklerinde kampanya, reklam grubu, anahtar kelime ve reklam **kimlikleri** görünür; kitlelerde ve kaynak
  kırılımında kullanılır. Adlar Apple Ads hesabının bağlanmasını ister ve bu sürümde yoktur.
- App Tracking Transparency izni gerekmez; izin verilmişse Apple etkileşim tarihini de gönderir. Verinin kullanımını App Privacy
  yanıtlarınızda siz bildirirsiniz.
- iOS 14.3 ve macOS 11.1 gerekir. Jeton alınamazsa `apple_ads_unavailable` döner. iOS ve macOS dışında `unsupported_platform` döner.

Ayrıntı: [sözleşme 3.15](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

## Teklifler (1.1.0)

```dart
final List<StoreOffer> offers =
    await monaryo.getOffers(productId: 'com.acme.premium.annual');
final StoreOffer offer = offers.firstWhere((StoreOffer o) => o.isEligible);

switch (offer.kind) {
  case StoreOfferKind.promotional:    // Apple: SDK önce /sdk/v1/offers/sign çağırır
  case StoreOfferKind.winBack:        // Apple: StoreKit 2 win-back (iOS 18+)
  case StoreOfferKind.developerOffer: // Google: temel plan teklifi (offerToken)
    await monaryo.purchase(offerings.current!.annual!, offer: offer);
  case StoreOfferKind.offerCode:      // satın alma değil: kod kullanma
    await monaryo.redeemOfferCode(offer: offer, onOpenUrl: (Uri url) => launchUrl(url));
  case StoreOfferKind.unknown:
    break;
}
```

- Apple promosyon teklifinde her satın alma için küçük harf UUID `appAccountToken` üretilir; imza isteğine ve satın almaya
  aynı değer girer. İmza önbelleğe alınmaz. `in_app_purchase_storekit` imza parametreleriyle (keyID, nonce, timestamp,
  signature) satın alır; compact JWS seçeneği eklentide yoktur.
- iOS'ta `redeemOfferCode` App Store teklif kodu ekranını açar. Android'de `redemptionUrl` (yoksa
  `https://play.google.com/redeem?code=…`) döner ve `onOpenUrl` ile açılır.

## Test Store (1.1.0)

`configure(..., useTestStore: true)` iken gerçek mağaza hiç çağrılmaz:

- `getOfferings` paketleri fiyatsız `TestStoreProductDetails` ile döner (`Package.isTestStoreProduct == true`,
  `hasPrice == false`, başlık = ürün kimliği; Apple'da Apple kimliği, Android'de Google kimliğinin `:` öncesi).
- `purchase(package)` → `POST /sdk/v1/test-store/purchases` (`$annual` → `P1Y`, `$monthly` → `P1M` …); dönen
  `CustomerInfo` önbelleğe yazılır ve `customerInfoStream` yayın yapar. Paywall CTA'sı da aynı akışı kullanır.
- `restorePurchases()` `CustomerInfo`'yu sunucudan zorla yeniler. Yenileme/iptal/iade konsoldan simüle edilir.
- Test Store konsolda kapalıysa `test_store_disabled` hatası döner. Teklifli satın alma ve teklif kodu desteklenmez.

## Customer Center (1.1.0)

```dart
await showMonaryoCustomerCenter(
  context,
  options: const CustomerCenterOptions(
    supportEmail: 'destek@acme.com',      // ya da supportUrl: Uri.parse('https://acme.com/destek')
    androidPackageName: 'com.acme.app',   // Google Play yönetim bağlantısı için (isteğe bağlı)
  ),
  onOpenUrl: (Uri url) => launchUrl(url, mode: LaunchMode.externalApplication),
);
// ya da bir sayfa olarak: MonaryoCustomerCenter(options: ..., onOpenUrl: ...)
```

- **İade ekranı** (1.5.0): iOS'ta Apple satın alımının iadesi StoreKit'in uygulama içi iade ekranıyla (`beginRefundRequest`,
  iOS 15+) istenir; ekran açılamazsa (macOS, iOS 15 öncesi, işlem bulunamadı, StoreKit hatası) Apple'ın iade sayfası
  (`https://reportaproblem.apple.com/`) açılır. Aynı ekran `Monaryo.beginRefundRequest(productId)` ile de açılabilir.
- **İptal ve iade akışı** (1.4.0): konsolda (Satın Alma Kurulumu → Müşteri merkezi) açıldığında **Aboneliği iptal et** ve **İade iste** eylemleri isteğe bağlı neden anketini, nedene uygun teklifi ve mağazanın ekranını gösterir. Kullanıcı her adımda doğrudan mağazaya geçebilir; ayar 3 saniyede okunamazsa mağaza beklemeden açılır. Sayfaların açılması için `onOpenUrl` gerekir. Google teklifi yalnız kullanıcının kendi ürününde, Google'da plan değişikliği yalnız temel plan yazılıysa (`ürün:temelPlan`) gösterilir.
- Etkin ve geçmiş abonelikler (durum, yenilenme/bitiş tarihi, mağaza, Sandbox/Test rozeti), boş durum, yükleniyor ve
  hata (yeniden dene) durumları. Metinler 30 dilde (listede olmayan dilde İngilizce; `CustomerCenterStrings.copyWith` ile geçersiz kılınabilir);
  açık/koyu tema cihazı izler; ekran okuyucu etiketleri vardır. Çizim mantığı test edilebilir
  `CustomerCenterRenderModel` içindedir.
- Aboneliği yönet: Apple'da `managementUrl`, yoksa `https://apps.apple.com/account/subscriptions`; Google'da
  `androidPackageName` verildiyse `https://play.google.com/store/account/subscriptions?sku=…&package=…`, yoksa
  `managementUrl` ya da Play abonelik sayfası. Test Store aboneliklerinde gösterilmez.
- Destekle iletişim: `mailto:` (konu satırında `appUserId`) ya da destek adresi; ikisi de yoksa satır gizlidir.
- SDK bağlantı açmaz (paywall'daki gibi ek bağımlılık yok): `onOpenUrl` verilmezse yönetim ve destek satırları gizlenir.

## Davranış

| Konu | Davranış |
|---|---|
| Anahtar | `mpk_` zorunlu; `msk_` `secret_key_not_allowed` hatasıyla reddedilir. |
| Başlıklar | `Authorization: Bearer`, `X-Monaryo-SDK: flutter/1.5.0`, `X-Monaryo-Platform: ios\|android\|web\|macos\|windows\|linux`; `POST` isteklerinde `Idempotency-Key`. |
| Yeniden deneme | `429`, `502`, `503`, `504` ve ağ hatalarında üstel geri çekilmeyle en çok 3 deneme; diğer `4xx` yanıtları yeniden denenmez. Zaman aşımı 15 sn. |
| Anonim kimlik | `$anon:<uuid-v4>` `shared_preferences` içinde kalıcı saklanır. |
| Önbellek | `CustomerInfo` kullanıcı başına cihazda saklanır; 5 dk geçerlidir. Ağ hatası, `429` ve `5xx` durumlarında süresi geçmiş önbellek döner. |
| iOS satın alma | StoreKit 2 JWS `POST /sdk/v1/purchases` ile gönderilir; `completePurchase` (`Transaction.finish`) yalnız Monaryo `200` döndükten sonra çağrılır. |
| Android satın alma | `purchaseToken`, `productId` ve `isSubscription` gönderilir. Onay (acknowledge) sunucuda yapılır; `consumableProductIds` içindeki ürünler `200` sonrası tüketilir. |
| Arka plan işlemleri | `purchaseStream` sürekli dinlenir; yenileme, aile paylaşımı ve onaylanan bekleyen ödemeler sunucuya bildirilir ve `customerInfoStream` yayın yapar. |
| İptal | `MonaryoPurchaseCancelled` (`purchase_cancelled`). Bekleyen ödeme `payment_pending` hatası döndürür; onaylandığında akıştan işlenir. |
| Aboneye bağlama (1.4.0) | Her satın almada iOS'ta `appAccountToken` (`appUserId` SHA-256 özetinin ilk 16 baytından UUID, sürüm 5), Android'de `obfuscatedAccountId` (SHA-256, 64 onaltılık karakter) gönderilir; uygulama dışında tamamlanan satın alma doğru aboneye yazılır. `logIn` sonrası yeni kimliğin özeti kullanılır. Apple promosyon teklifinde imzalanan `appAccountToken` korunur. |
| İmza | `disabled` dışında `/sdk/v1/*` isteklerinde (`/keys` hariç) her denemede yeni `X-Monaryo-Nonce`; sonuç `CustomerInfo.verification`. |
| Teklifler | `getOfferings` `country` (cihaz bölgesi) ve verildiyse `appVersion` gönderir. Son başarılı yanıt paywall belgesiyle cihazda saklanır; ağ hatası ve `429`/`5xx` durumunda önbellekten döner. |

## Hatalar

`MonaryoException` alanları: `code`, `status`, `traceId`, `title`, `message`, `fields`, `failureReason`, `storeCode`.
Sunucu kodları `MonaryoErrorCode` sabitlerinde (ör. `invalid_api_key`, `store_verification_failed`,
`product_not_configured`) bulunur. `isRetryable` ağ hatalarında, `429` ve bütün `5xx` yanıtlarında `true` döner.

### Satın alma hata nedenleri (1.4.0)

Mağaza kaynaklı hatalarda `code` değişmez (`store_error`, `purchase_cancelled`, `payment_pending`, `offer_not_eligible`, …);
iki ek alan gelir: `failureReason` (bütün platformlarda aynı; `MonaryoFailureReason` sabitleri) ve `storeCode` (mağazanın ham
kodu, ör. `SERVICE_UNAVAILABLE(2)`, `StoreKitError.networkError`, `SKErrorDomain(2)`; kişisel veri ve ileti içermez). Mağaza
dışı hatalarda ikisi de `null` kalır.

```dart
try {
  await Monaryo.instance.purchase(package);
} on MonaryoException catch (e) {
  switch (e.failureReason) {
    case MonaryoFailureReason.cancelled:
      break; // hata gösterme
    case MonaryoFailureReason.pending:
      showInfo('Ödeme onay bekliyor'); // hak sonra açılır
    case MonaryoFailureReason.productAlreadyOwned:
      await Monaryo.instance.restorePurchases();
    default:
      showError(e.code, e.storeCode);
  }
}
```

| `failureReason` | App Store (StoreKit 2) | Google Play | Uygulama ne yapmalı |
|---|---|---|---|
| `cancelled` | `userCancelled` | `USER_CANCELED` | Hata gösterme |
| `pending` | onay bekleyen satın alma | bekleyen satın alma | "Ödeme onay bekliyor" de; hak sonra açılır |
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
| `store_problem` | `StoreKitError.systemError`, `.unknown`, bilinmeyen | `ERROR`, bilinmeyen kod | Sonra yeniden dene; `storeCode` değerini destek için sakla |

Amazon Appstore ve web ödemesi aynı nedenlerin uyanlarını kullanır (`cancelled`, `pending`, `product_not_available`,
`product_already_owned`, `store_problem`). Eşlenemeyen her mağaza hatası `store_problem` olur.

## Günlük düzeyi (1.4.0)

SDK günlüğü `dart:developer` ile `Monaryo` adıyla yazar. Düzey `configure(logLevel: …)` ya da sonradan
`Monaryo.logLevel = MonaryoLogLevel.debug` ile seçilir: `none`, `error`, `warn` (varsayılan), `info`, `debug`. Seçilen düzey ve
ondan önemli satırlar yazılır. Günlükte `appUserId`, jeton ve anahtar bulunmaz.

## Test edilebilirlik

`configure` içine `httpClient` (`package:http` `Client`, ör. `MockClient`) ve `store`
(`MonaryoStore` arayüzü) verilebilir; testler `InAppPurchase` olmadan çalışır.
Ayrıntılı örnekler için `test/` klasörüne bakın.

```bash
flutter test
```

## Örnek uygulama

```bash
cd example
flutter run --dart-define=MONARYO_API_KEY=mpk_xxx
```

## Gizlilik bildirimi (iOS)

Paketin iOS kodu yalnız Apple Ads jetonunu okur ve kendi bildirim dosyasını taşımaz. `UserDefaults` kullanımı `shared_preferences_foundation` eklentisinin kendi
`PrivacyInfo.xcprivacy` dosyasında bildirilir; SDK'nın **topladığı veriyi ise uygulamanızın** `ios/Runner/PrivacyInfo.xcprivacy`
dosyasında (Xcode'da Runner hedefine ekli) ve App Privacy yanıtlarınızda siz bildirirsiniz:

| Veri türü (Apple adı) | Ne zaman | Amaç | Kullanıcıya bağlı | Takip |
|---|---|---|---|---|
| Purchase History | Satın alma, geri yükleme ve işlem bildirimleri | App Functionality, Analytics | Evet | Hayır |
| User ID | Her istekte `appUserId` (anonim kimlik dahil) | App Functionality, Analytics | Evet | Hayır |
| Product Interaction | Paywall gösterim, kapatma, satın alma başlatma ve satın alma sonucu olayları | Analytics | Evet | Hayır |
| Other Data Types | Cihaz bölge kodu, dili ve uygulama sürümü | App Functionality, Analytics | Evet | Hayır |

Uygulama sürümü yalnız `configure(appVersion: …)` verilirse gönderilir. Hazır XML için
[MonaryoSwift bildirimi](https://github.com/monaryo/monaryo/blob/main/sdks/swift/Sources/MonaryoSwift/PrivacyInfo.xcprivacy) içindeki `NSPrivacyCollectedDataTypes` bölümünü
kopyalayın.

SDK kendiliğinden e-posta, ad, telefon, push jetonu ya da reklam kimliği toplamaz. `setEmail`, `setDisplayName`,
`setPhoneNumber`, `setPushToken`, `setAdvertisingId` ya da `setAttributes` ile gönderdiğiniz verileri App Store Connect
**App Privacy** yanıtlarınıza ve uygulamanızın kendi `PrivacyInfo.xcprivacy` dosyasına siz eklersiniz. Reklam kimliği için
ayrıca App Tracking Transparency izni gerekir.

## Bilinen sınırlamalar

- Hata nedenleri (`failureReason`) `in_app_purchase` eklentisinin ilettiği bilgiyle sınırlıdır. Android'de satın alma ekranı
  hiç açılamazsa eklenti yalnız `false` döndürür; neden `store_problem` olur ve `storeCode` boş kalır. iOS'ta StoreKit 2
  vazgeçmeyi ve bekleyen ödemeyi kod vermeden iletir (`storeCode` boş). Amazon vazgeçmeyi başarısız satın almadan ayırmaz
  (`cancelled`, `storeCode: FAILED`).
- iOS 15 altında StoreKit 2 olmadığından satın almalar `storekit2_required` hatasıyla reddedilir.
- iOS geri yüklemesinde StoreKit eklentisi işlemleri ayrı bir görevde ilettiği için SDK, son bildirimden
  sonra 500 ms sessizlik (en çok 3 sn) bekler. Bu sürede gelmeyen işlemler yine akış üzerinden
  sunucuya bildirilir ve `customerInfoStream` ile yayınlanır.
- Abonelik yükseltme/düşürme `changeSubscription` ile yapılır ([Plan değişimi](#plan-değişimi-yükseltme-ve-düşürme)); `purchase`
  Google Play'de var olan aboneliği değiştirmez. `purchase(package)` teklifsiz taban planı seçer; temel plan teklifi için `purchase(package, offer: …)` kullanılır.
- Apple promosyon teklifleri iOS 17.4+ / macOS 14.4+ gerektirir: `in_app_purchase_storekit` 0.4.13 teklifi daha eski
  sürümlerde StoreKit'e iletmez, bu yüzden SDK `offer_not_supported` döndürür (teklif sessizce atlanıp tam fiyat
  alınmasın diye). Win-back teklifleri iOS 18+ gerektirir.
- StoreKit'in uygulama içi iade ekranı (`beginRefundRequest`) 1.5.0'dan beri Monaryo eklentisinin iOS koduyla açılır (iOS 15+);
  macOS'ta ve eski iOS'ta iade Apple'ın web sayfasında istenir.
- Play'in uygulama içi iletileri 1.5.0'dan beri `Monaryo.showInAppMessages()` ile gösterilir: eklentinin Android kodu Play Billing'in
  `showInAppMessages` çağrısını işlemsel iletiler için geçerli etkinlikte yapar. Kullanıcı ödeme yöntemini düzeltirse sonuç
  `subscriptionStatusUpdated: true` döner ve abone bilgisi arka planda yenilenir. Etkinlik yoksa `presentation_unavailable`,
  Play'e bağlanılamazsa `store_error` fırlatılır; web'de, masaüstünde, Test Store ve Amazon'da bir şey yapmaz. iOS'ta aynı yöntem
  bekletilen App Store iletilerini gösterir. iOS'ta StoreKit iletilerini kendisi gösterir;
  1.4.2'den beri `Monaryo.deferStoreMessages()` iletileri bekletir, `Monaryo.showStoreMessages()` uygun anda gösterir (iOS 16+,
  `configure` beklenmez; iOS dışında bir şey yapmaz).
  Uygulama içi App Store abonelik yönetim ekranı (`showManageSubscriptions`) eklentinin 0.4.14 sürümüyle gelir ve
  Flutter 3.41 gerektirir; SDK Flutter 3.38 desteğini koruduğu için bu sürümde App Store abonelik sayfası bağlantısı açılır.
- Paywall deneme süresi: iOS'ta tanıtım teklifinin varlığına bakılır, kullanıcının uygunluğu (daha önce deneme
  kullanmış olması) bilinmez; Google Play'de taban plan seçildiğinden yalnız seçili teklifin ücretsiz aşamaları sayılır.
- `{{pricePerMonth}}` mağaza fiyat metninin biçimi (simge konumu, ayırıcılar) korunarak hesaplanır; Latin dışı rakamlı
  fiyat metinlerinde `<simge><tutar>` biçimine düşer.
- Tüketilmiş Google ürünleri Play tarafından geri yüklenemez; bunlar sunucudaki `nonSubscriptions`
  kaydından okunmalıdır.
