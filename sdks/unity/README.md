# Monaryo Unity SDK (`com.monaryo.unity`)

English: [README.en.md](README.en.md)

Monaryo abonelik ve hak (entitlement) yönetimi için Unity paketi (UPM). Cihazda Monaryo'nun kendi yerel
SDK'larını kullanır: iOS'ta **MonaryoSwift** (StoreKit 2), Android'de **com.monaryo** (Google Play Billing 8.3.0).
Unity Editor'de mağaza olmadığı için satın almalar Monaryo **Test Store**'a (sandbox) yazılır; böylece paywall,
satın alma, hak açılması ve dinleyiciler Editor'den çıkmadan gerçek sunucu akışıyla denenir.

## Sürüm uyumluluğu

| Bileşen | Sürüm |
|---|---|
| Unity | 6000.3 LTS (Unity 6.3) ve üzeri. Doğrulanan sürüm: 6000.3.26f1 |
| C# | .NET Standard 2.1, C# 9 (Unity varsayılanı); IL2CPP ve Mono |
| iOS | 15.0+ (MonaryoSwift alt sınırı), Swift 5, StoreKit 2 |
| Android | Minimum API Level 24, compileSdk 36, Unity'nin Gradle'ı (AGP 9.1.1, yerleşik Kotlin 2.2.10) |
| Play Billing | 8.3.0, kotlinx-coroutines 1.9.0, Jetpack Compose BOM 2025.06.01 ve activity-compose 1.8.2 (yerel paywall / Customer Center), Tink 1.24.0 (imza doğrulama) |
| Editor / masaüstü / WebGL | Monaryo API'si (UnityWebRequest); satın alma Test Store ya da web ödemesi (Stripe, Paddle, iyzico) ile |
| Bağımlılık | Yok (External Dependency Manager gerekmez) |

## Kurulum

Package Manager > **Add package from git URL…**:

```
https://github.com/monaryo/monaryo.git?path=/sdks/unity#v1.5.0
```

ya da `Packages/manifest.json`:

```json
{ "dependencies": { "com.monaryo.unity": "https://github.com/monaryo/monaryo.git?path=/sdks/unity#v1.5.0" } }
```

Ardından Player Settings'te **iOS > Target minimum iOS Version ≥ 15.0** ve **Android > Minimum API Level ≥ 24**
olmalıdır; değilse derleme düzeltme yolunu söyleyen açık bir hatayla durur (`MonaryoBuildValidator`).
iOS dışa aktarımında Swift sürümü ve StoreKit bağlantısı otomatik ayarlanır (`MonaryoIosPostProcess`).

## Yapılandırma

```csharp
using MonaryoSdk;

// ÖRNEK anahtar — gerçek değildir. Konsoldaki herkese açık (mpk_) anahtarınızı kullanın.
Monaryo.Configure(new MonaryoConfiguration("mpk_ornek_anahtar")
{
    AppUserId = "user_42",                 // isteğe bağlı; verilmezse kalıcı anonim kimlik ($anon:<uuid>)
    // BaseUrl = "http://localhost:8080",  // isteğe bağlı; varsayılan https://api.monaryo.com
    AndroidConsumableProductIds = { "coins_100" }, // isteğe bağlı: tüketilecek tek seferlik Play ürünleri
    // UseTestStore = true,                // isteğe bağlı: cihazda da Test Store (QA derlemeleri)
    // CheckoutMode = CheckoutMode.Popup,  // isteğe bağlı: WebGL'de ödeme yeni pencerede (varsayılan Redirect)
    // SuccessUrl = "https://oyun.ornek.com/tamam", CancelUrl = "…", // isteğe bağlı: web ödemesinin dönüş adresleri
    // EntitlementVerification = EntitlementVerificationMode.Enforced, // varsayılan Informational
    // SigningPublicKeys = { "<konsoldaki Ed25519 açık anahtarı, base64>" }, // isteğe bağlı gömülü anahtar
});
```

- `Configure` bir kez, ana iş parçacığından çağrılır. Gizli anahtar (`msk_`) hemen `secret_key_not_allowed` ile
  **reddedilir** ve yerel katmana hiç iletilmez.
- Yerel başlatma arka planda sürer; diğer çağrılar onun bitmesini bekler (dönen `Task`'i beklemek gerekmez).

## Kullanım

```csharp
using MonaryoSdk;
using UnityEngine;

public sealed class Store : MonoBehaviour
{
    private void OnEnable() => Monaryo.CustomerInfoUpdated += OnCustomerInfo;
    private void OnDisable() => Monaryo.CustomerInfoUpdated -= OnCustomerInfo;

    // Ana iş parçacığında çağrılır; aynı içerik tekrar bildirilmez.
    private void OnCustomerInfo(CustomerInfo info) => premiumBadge.SetActive(info.IsEntitlementActive("premium"));

    public async void Buy()
    {
        try
        {
            var offerings = await Monaryo.GetOfferingsAsync();
            var annual = offerings.Current?.Annual;
            if (annual == null) return;
            priceLabel.text = annual.Product.PriceString;           // StoreKit / Play yerel fiyatı
            var result = await Monaryo.PurchasePackageAsync(annual);
            Debug.Log("Etkin haklar: " + string.Join(", ", result.CustomerInfo.ActiveEntitlements.Keys));
        }
        catch (MonaryoException error) when (error.UserCancelled)
        {
            // kullanıcı vazgeçti; hata gösterilmez
        }
        catch (MonaryoException error) when (error.Code == MonaryoErrorCode.PaymentPending)
        {
            // ödeme onay bekliyor; tamamlanınca CustomerInfoUpdated tetiklenir
        }
        catch (MonaryoException error)
        {
            Debug.LogWarning($"{error.Code}: {error.Message} (trace_id: {error.TraceId})");
        }
    }

    [SerializeField] private GameObject premiumBadge;
    [SerializeField] private UnityEngine.UI.Text priceLabel;
}
```

| Yöntem | Açıklama |
|---|---|
| `Monaryo.Configure(MonaryoConfiguration)` | SDK'yı yapılandırır |
| `GetCustomerInfoAsync(forceRefresh = false)` | Haklar ve satın almalar (5 dk önbellek; ağ yoksa son değer) |
| `CachedCustomerInfo` | Son bilinen değer (ağ çağrısı yok) |
| `event CustomerInfoUpdated` | Değişiklik bildirimi; abone olununca bilinen değer bir kez hemen gelir |
| `GetOfferingsAsync()` | Teklifler, yerel mağaza fiyatlarıyla; mağazada bulunmayan paketler atlanır |
| `PurchasePackageAsync(Package)` | Mağaza satın alması → Monaryo doğrulaması → tamamlama; eşzamanlı ikinci satın alma `purchase_in_progress` |
| `PurchasePackageAsync(Package, PurchaseOptions, CancellationToken)` | Aynı satın alma; web ödemesinin seçenekleri (kip, dönüş adresleri, dil, alıcı) ve iptali |
| `ResumeCheckoutAsync()` → `ResumeCheckoutResult` | Web ödemesinden dönüşün sonucu; ödemeden dönülmediyse `null` |
| `RestorePurchasesAsync()` / `SyncPurchasesAsync()` | Cihazdaki geçerli işlemleri Monaryo'ya gönderir |
| `RestorePurchasesAsync(syncWithAppStore)` (1.4.0) | Geri yükleme; `true` ise iOS'ta önce `AppStore.sync()` (parola sorabilir) |
| `ShowInAppMessages()` (1.4.0) | Android: Play'in uygulama içi iletileri (ör. reddedilen ödeme); iOS (1.4.2): bekletilen App Store iletileri; hata fırlatmaz |
| `DeferStoreMessages()` (1.4.2) | iOS 16+: App Store iletilerini `ShowInAppMessages()` çağrılana kadar bekletir; başka yerde bir şey yapmaz |
| `MonaryoConfiguration.OnPurchaseIntent`, `PurchaseIntentAsync(StorePurchaseIntent)` (1.4.0) | iOS: App Store'dan başlatılan satın almayı erteleyip uygun anda tamamlama |
| `Monaryo.LogLevel` (1.4.0) | SDK günlük düzeyi: `None`, `Error`, `Warn` (varsayılan), `Info`, `Debug` |
| `AppAccountToken(appUserId)`, `ObfuscatedAccountId(appUserId)` (1.4.0) | Gözlemci kipi için mağaza hesap kimlikleri (saf işlevler) |
| `LogInAsync(appUserId)` / `LogOutAsync()` | Kimlik değiştirme (`/identify`) / yeni anonim kimlik |
| `GetAppUserIdAsync()` / `IsAnonymousAsync()` | Geçerli kimlik |
| `SetAttributesAsync(dict)`, `SetEmailAsync`, `SetDisplayNameAsync`, `SetPhoneNumberAsync`, `SetPushTokenAsync`, `SetAdvertisingIdAsync`, `SetAttConsentStatusAsync` | Abone öznitelikleri (sözleşme 3.5); `null` siler. Rezerve `$refundDataConsent` anahtarı (1.3.0) Apple iade incelemesi için bilgi paylaşma iznini taşır |
| `GetWalletAsync()`, `GetWalletTransactionsAsync(currency, limit, cursor)` | Sanal para bakiyeleri ve hareketleri (sözleşme 3.10) |
| `SpendCurrencyAsync(currency, amount, reference, idempotencyKey)` | Cüzdandan harcama |
| `IsConfigured`, `PlatformName` | Durum: `ios`, `android` ya da `managed` (Editor, masaüstü, WebGL) |
| `GetOffersAsync(productId = null)` | Konsoldaki mağaza teklifleri ve abonenin uygunluğu (`StoreOffer`, sözleşme 3.8) |
| `PurchasePackageAsync(Package, StoreOffer)` | Teklifle satın alma: Apple promosyon (sunucu imzalı) / win-back (iOS 18+), Google temel plan teklifi |
| `PresentOfferCodeRedemptionAsync(StoreOffer = null)` | Teklif kodu: iOS'ta App Store kod ekranı; Android ve Editor'de teklifin kullanım adresi açılır |
| `PresentPaywallAsync(offeringId = null)` → `PaywallResult` | Konsolda tasarlanan paywall'u yerel modal olarak gösterir; `Purchased` / `Restored` / `Cancelled` / `Error` |
| `SetPaywallVariablesAsync(dict)` | Paywall metinlerindeki `{{custom.ad}}` değerleri (1.4.0) |
| `GetFlowAsync(flowId)` → `MonaryoFlow` (1.4.2) | Yayındaki akışı `Id`, `Version`, `DocumentJson` (sunucunun gönderdiği belge) olarak indirir; Editor/masaüstü/WebGL'de de çalışır |
| `PresentFlowAsync(flowId, FlowOptions = null)` → `FlowResult` | Karşılama akışını tam ekran gösterir; `Completed` / `Dismissed` / `Error` |
| `PresentCustomerCenterAsync(CustomerCenterOptions = null)` → `CustomerCenterResult` | Hazır abonelik yönetim ekranı; `Dismissed` / `Restored` / `Error` |
| `event PaywallClosed`, `event CustomerCenterClosed` | Ekran kapandığında ana iş parçacığında sonuç bildirimi |

Paket yalnız `GetOfferingsAsync()` sonucundan gelir; yerel taraf paketi kendi listesinden yeniden bulur, C#'tan
ürün kimliği ya da fiyat kabul edilmez. Apple'da `Transaction.finish()` yalnız Monaryo `200` döndükten sonra çağrılır.
Örnek bir paywall `Samples~/Paywall` altındadır (Package Manager > Samples > Import).

## Uygulamadan web ödemesi (1.5.0)

Paketi mağaza yerine kendi ödeme sağlayıcınızda (Stripe, Paddle, iyzico) satarak mağaza komisyonunu ödemezsiniz. Konsolda
**Web ödemeleri → Ayarlar → Uygulamadan web ödemesi**'ni açın ve sunulacak ülkeleri seçin (boş liste: her ülke).

```csharp
if (await Monaryo.IsWebPurchaseAvailableAsync(package))
{
    // "Web ile satın al" düğmesini gösterin
    var info = await Monaryo.PurchaseOnWebAsync(package);
    // Kuponla (1.5.0): await Monaryo.PurchaseOnWebAsync(package, "YAZ25");
}
```

- `couponCode` (1.5.0) isteğe bağlıdır: konsolda tanımlı kupon kodu; boşluklar kırpılır, boşsa gönderilmez. Uygulanamayan kupon ödeme sayfasını
  açmaz ve `coupon_…` kodlu `MonaryoException` döner (ör. `MonaryoErrorCode.CouponInvalid`, `CouponExpired`, `CouponNotApplicable`).
- Sayfa uygulama içinde açılır (iOS'ta Safari görünümü, Android'de Custom Tab); ödeme tamamlanınca güncel `CustomerInfo` döner.
- Ödemeden kapatılırsa `purchase_cancelled`; ayar kapalıysa `web_checkout_not_allowed`; mağaza ülkesi seçilmemişse
  `web_checkout_country_not_allowed`; sağlayıcı ödemeyi tamamlamazsa `checkout_failed`.
- Mağaza kuralları ülkeye göre değişir (ör. ABD'de App Store dış bağlantıya izin verir). Hangi ülkelerde sunacağınız sizin
  sorumluluğunuzdadır.

## Web satın alma bağlantısı (kullanma kodu)

Satın alma bağlantısından kimliksiz ödeyen alıcı, ödeme sonuç sayfasında tek kullanımlık bir kod ve uygulamanızı açan bir düğme görür.
Düğmenin adresi kodu `monaryo_code` parametresiyle taşır. Adresi ya da kodu `RedeemWebPurchaseAsync` ile verin; satın alma o anki kullanıcıya bağlanır:

```csharp
async void Redeem(string url)
{
    if (!string.IsNullOrEmpty(url) && url.Contains("monaryo_code=")) await Monaryo.RedeemWebPurchaseAsync(url);
}
Application.deepLinkActivated += Redeem;
Redeem(Application.absoluteURL); // Uygulama kapalıyken açıldıysa adres buradan okunur

// Alıcının elle yazdığı kod
var info = await Monaryo.RedeemWebPurchaseAsync("ABCD-EFGH-JKMN-PQRS");
```

- Kod 60 dakika geçerlidir; süresi dolarsa (`redemption_code_expired`) alıcı ödeme sonuç sayfasını yenileyip yeni kod alır.
- Yanlış kod `redemption_code_invalid`, başka bir kullanıcıya bağlanmış satın alma `redemption_code_used`, art arda deneme `rate_limited`
  verir. Kod içermeyen değer istek gönderilmeden `validation_failed` ile reddedilir.
- Aynı kodu aynı kullanıcıyla yeniden göndermek zararsızdır. Giriş yaptırıyorsanız önce `LogInAsync`, sonra `RedeemWebPurchaseAsync` çağırın.

Ayrıntı: [sözleşme 3.16](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

## Oyun cüzdanı (sanal para)

```csharp
var wallet = await Monaryo.GetWalletAsync();
foreach (var item in wallet.Balances) Debug.Log($"{item.Name}: {item.Balance}");

try
{
    var result = await Monaryo.SpendCurrencyAsync("gems", 50, reference: "sword_of_dawn");
    balanceLabel.text = result.Balance.ToString();          // harcamadan sonraki bakiye
}
catch (MonaryoException error) when (error.Code == MonaryoErrorCode.InsufficientBalance)
{
    OpenGemStore();
}
catch (MonaryoException error)
{
    pendingKey = error.IdempotencyKey;                      // sonuç belirsizse aynı anahtarla yineleyin
}

var page = await Monaryo.GetWalletTransactionsAsync("gems", limit: 50);
if (page.NextCursor != null) page = await Monaryo.GetWalletTransactionsAsync("gems", 50, page.NextCursor);
```

- Bakiyeler önbelleğe alınmaz; ağ yoksa hata döner. Satın almadan sonra `GetWalletAsync()` çağrısını satın alma sonucunda ya da `CustomerInfoUpdated` bildiriminde yineleyin.
- `SpendCurrencyAsync` her çağrıda bir `Idempotency-Key` üretir ve `429`/`502`/`503`/`504` ile ağ hatalarındaki otomatik denemelerde aynısını gönderir. Harcama çevrimdışı kuyruğa alınmaz; gösterilecek bakiye yalnız sunucu yanıtıdır.
- Sonuç belirsiz kalırsa aynı girdiyi `MonaryoException.IdempotencyKey` ile ve **kimlik değişmeden** yineleyin (anahtar sunucuda abone kimliğine bağlıdır); harcama en çok bir kez uygulanır.
- Tutar 1–1.000.000.000 arası tamsayıdır; geçersiz girdi istek gönderilmeden `validation_failed` ile reddedilir. Sunucu kodları: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`, `idempotency_key_reused`, `balance_limit_exceeded`.
- `Reason` açık bir kümedir: `purchase`, `grant`, `spend`, `refund`, `adjustment`, `expire`; bilinmeyen değer ham haliyle korunur. Yanıt imzasının sonucu `Verification` alanındadır.

## Yerel paywall ve Customer Center

```csharp
var result = await Monaryo.PresentPaywallAsync();          // geçerli teklifin paywall'u
switch (result.Type)
{
    case PaywallResultType.Purchased:
    case PaywallResultType.Restored:
        premiumBadge.SetActive(result.CustomerInfo.IsEntitlementActive("premium"));
        break;
    case PaywallResultType.Error:
        Debug.LogWarning(result.Error.Code);                // ör. paywall_not_available
        break;
}

await Monaryo.PresentCustomerCenterAsync(new CustomerCenterOptions { SupportEmail = "destek@ornek.com" });
```

- iOS'ta MonaryoSwift `PaywallViewController` (tam ekran) ve `CustomerCenterViewController` (sayfa), Android'de
  `Monaryo.presentPaywall` / `presentCustomerCenter` (tam ekran etkinlik) kullanılır. Satın alma ve geri yükleme
  ekranın içinden yapılır; sonuç `CustomerInfoUpdated` dinleyicilerine de yansır.
- 1.4.0 ile konsolda (Satın Alma Kurulumu → Müşteri merkezi) açılan iptal ve iade akışı da bu ekranda çalışır: neden anketi, uygun teklif, mağazanın ekranı. Ek kod gerekmez.
- Sunum hataları fırlatılmaz, `Error` sonucu olur: teklif ya da yayınlanmış paywall yoksa `paywall_not_available`,
  şema desteklenmiyorsa `unsupported_paywall_schema`, etkin pencere/Activity yoksa `presentation_unavailable`.
- **Unity Editor, masaüstü ve WebGL'de yerel arayüz yoktur**; iki çağrı da `presentation_unavailable` hatası taşıyan
  `Error` sonucu döndürür. Bu ortamlarda paywall'u Unity arayüzüyle çizin (`Samples~/Paywall`).

Geri sayım, video, karusel, plan sekmeleri, koşullu görünürlük ve çıkış teklifi (1.4.0) konsolda ayarlanır; uygulamada kod gerekmez.
Çıkış teklifi gösterilirse sonuç ikinci ekran kapanınca döner. Çıkış anketi (1.5.0) de konsolda ayarlanır: belgede `exitSurvey` varsa
iOS ve Android'deki yerel paywall satın almadan kapatılınca "neden?" sorusunu alt sayfa olarak sorar ve `paywall_survey_response` olayını
gönderir; sonuç anket kapanınca bir kez döner. Metinlerde `{{custom.ad}}` kullanıyorsanız değerlerini
paywall'u göstermeden önce verin; verilmeyende belgenin varsayılan metni yazılır. Değerler düz metindir (en çok 200 karakter),
yalnız bellekte tutulur, sunucuya gönderilmez ve `LogOutAsync` ile silinir:

```csharp
await Monaryo.SetPaywallVariablesAsync(new Dictionary<string, string> { { "firstName", "Ada" }, { "plan", "pro" } });
```

## Plan değişimi (yükseltme ve düşürme)

```csharp
await Monaryo.ChangeSubscriptionAsync(annual);
// Kipi kendiniz seçin; birden fazla etkin abonelik varsa eskisini de bildirin:
await Monaryo.ChangeSubscriptionAsync(annual, SubscriptionReplacementMode.Deferred, oldProductId: "premium_monthly");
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
| `Automatic` (varsayılan) | Birim zamandaki fiyat artıyorsa `ChargeProratedPrice`, düşüyorsa `Deferred`, karşılaştırılamıyorsa `WithTimeProration`, ön ödemeli plana geçişte `ChargeFullPrice`. Aynı aboneliğin temel planları arasında Play Console'daki ayar geçerlidir |
| `WithTimeProration` | Hemen geçer; kalan değer yeni planın süresine eklenir |
| `ChargeProratedPrice` | Hemen geçer; fiyat farkı alınır, yenileme tarihi değişmez (yalnız yükseltme) |
| `WithoutProration` | Hemen geçer; yeni fiyat sonraki yenilemede alınır |
| `ChargeFullPrice` | Hemen geçer ve tam fiyat alınır; kalan değer süre olarak eklenir |
| `Deferred` | Yeni plan dönem sonunda başlar |

## Gözlemci kipi

Kendi satın alma kodunuzu koruyup Monaryo'yu yalnız kayıt, hak ve raporlama için kullanmak isterseniz:

```csharp
Monaryo.Configure(new MonaryoConfiguration("mpk_…") { ObserverMode = true });

// Unity IAP ile alınan ürünü, ConfirmPendingPurchase çağırmadan önce bildirin:
await Monaryo.RecordPurchaseAsync(new RecordPurchaseRequest("com.acme.premium.annual")
{
    TransactionId = transactionId, // iOS
    PurchaseToken = purchaseToken, // Android
});
```

- SDK işlemi bitirmez, onaylamaz (acknowledge) ve tüketmez; sunucu da Play onayını size bırakır. Play, üç gün içinde
  onaylanmayan satın almayı iade eder.
- Tüketilebilir ürünü `RecordPurchaseAsync` başarıyla döndükten **sonra** bitirin ya da tüketin; bitirilen ürün cihazda bulunamaz.
- Bu sürümün ilk açılışında bir kez `SyncPurchasesAsync()` çağırarak var olan aboneleri aktarın.
- Satın alma, plan değişimi ve hazır paywall `observer_mode_enabled` verir. `RecordPurchaseAsync` kip kapalıyken `observer_mode_required`
  verir. `ObserverMode`, `UseTestStore` ile birlikte kullanılamaz.
- Web ödemesi kullanılan platformlarda karşılığı yoktur: ödemeyi Monaryo başlatır ve kaydeder. `ObserverMode` yok sayılır, `RecordPurchaseAsync`
  `unsupported_platform` verir.

## Yerleşimler (placement)

Aynı uygulamanın farklı yerlerinde (ör. ilk açılış, ayarlar) hangi teklifin ve paywall'un gösterileceğini konsoldan seçin:

```csharp
var offerings = await Monaryo.GetOfferingsAsync("onboarding");
await Monaryo.PresentPaywallForPlacementAsync("onboarding");
```

Geçerli teklif, konsolda bu yerleşime atanmış tekliftir. Son başarılı yanıt yerleşim başına saklanır (en çok 20) ve ağ yoksa
kullanılır; önbelleği olmayan yerleşim genel teklife düşmez. Paywall olayları yerleşimle birlikte raporlanır. Yerleşimsiz
çağrılar eskisi gibi çalışır.

## Karşılama akışları (onboarding flows)

Konsolda yayınlanan karşılama akışını tam ekran gösterir (1.3.0; iOS MonaryoSwift `presentFlow`, Android `Monaryo.presentFlow`):

```csharp
var result = await Monaryo.PresentFlowAsync("onboarding", new FlowOptions
{
    OnRequestNotifications = () => RequestNotificationPermissionAsync(), // kendi izin isteğiniz; Task<bool> döndürür
});
switch (result.Type)
{
    case FlowResultType.Completed:
        Save(result.Answers);                 // goal -> [fitness]
        break;
    case FlowResultType.Error:
        Debug.LogWarning(result.Error.Code);  // ör. flow_not_found; oyun kendi ilk ekranıyla sürer
        break;
}
```

Ekran ve yanıt olaylarını (`flow_viewed`, `flow_screen_viewed`, `flow_answer`, `flow_completed`, `flow_dismissed`) SDK gönderir.
Bir soru öznitelik anahtarı tanımlıyorsa yanıtı sunucu abone özniteliği olarak yazar; ayrı `SetAttributesAsync` çağrısı gerekmez.
SDK bildirim izni istemez: akıştaki `requestNotifications` eyleminde `FlowOptions.OnRequestNotifications` çağrılır, verilmezse akış hemen sürer.
SDK'nın tanımadığı bileşen türleri atlanır; `showPaywall` eylemi yerleşimin paywall'unu açar.
İndirme ve gösterim hataları fırlatılmaz, `Error` sonucu olur; sonuç `Monaryo.FlowClosed` olayıyla da bildirilir. Geçersiz kimlik
`validation_failed` fırlatır. **Unity Editor, masaüstü ve WebGL'de yerel arayüz yoktur**: çağrı `presentation_unavailable` hatası
taşıyan `Error` sonucu döndürür. Bağlantılar sistem tarayıcısında açılır.

Akışı kendi Unity arayüzünüzle çizmek ya da göstermeden önce yayında olduğunu denetlemek için yalnız belgeyi indirin (1.4.2):

```csharp
MonaryoFlow flow = await Monaryo.GetFlowAsync("onboarding"); // flow.DocumentJson: sunucunun gönderdiği belge
```

`GetFlowAsync` önbelleğe almaz; akış yayında değilse `flow_not_found`, ağ yoksa `network_error` ile `MonaryoException` fırlatır.

## Amazon Appstore

Fire tablet, Fire TV ve Amazon Appstore'dan dağıtılan Android yapıları için isteğe bağlı destek (Amazon Appstore SDK 3.0.9).
Varsayılan mağaza Google Play'dir. Amazon ve Google Play için ayrı yapı çıkarın; mağaza yapılandırmayla seçilir, cihazdan tahmin
edilmez. **iOS'ta ve web'de Amazon Appstore yoktur.** Öteki platformlarda `AndroidStore` yok sayılır, `RecordAmazonPurchaseAsync` `unsupported_platform` verir.

1. Player Settings > Publishing Settings > **Custom Gradle Properties Template** seçeneğini açın ve `Assets/Plugins/Android/gradleTemplate.properties` dosyasına ekleyin. Ayar yokken pakete Amazon'dan hiçbir şey girmez:

   ```properties
   monaryoAmazon=true
   ```
2. `AppstoreAuthenticationKey.pem` dosyasını indirin (Amazon Developer Console > My Apps > uygulama > Additional information > **View public key**) ve `Assets/StreamingAssets/` altına koyun. Dosya yoksa Amazon satın almayı başlatmaz; logcat `DATA_AUTH_KEY_LOAD_FAILURE` yazar.
3. Monaryo konsolunda Amazon SKU'larını ürün olarak ekleyip paketlere bağlayın (abonelikte dönem SKU'su) ve paylaşılan anahtarı girin: `docs/amazon-appstore.md`.
4. Mağazayı yapılandırmada seçin:

```csharp
await Monaryo.Configure(new MonaryoConfiguration("mpk_…") { AndroidStore = AndroidStore.Amazon });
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
- **Plan değişimi:** yalnız `Automatic` (hemen) ve `Deferred` (dönem sonunda); öteki kipler `validation_failed`. Amazon bu özelliği seçilmiş iş ortaklarına
  Amazon temsilcisi üzerinden açar; açık değilse `billing_unavailable`.
- **Teklifler:** deneme ve tanıtım fiyatı uygun kullanıcıya kendiliğinden uygulanır. Teklif seçerek satın alma ve teklif kodu
  `offer_not_supported` verir.
- **Gözlemci kipi:** Amazon SDK'sı ve dinleyicisi uygulamanındır, `monaryoAmazon` ayarı gerekmez. Fişi
  `Monaryo.RecordAmazonPurchaseAsync(new RecordAmazonPurchaseRequest(receiptId, amazonUserId))` ile bildirin, `notifyFulfillment`'ı başarılı yanıttan sonra
  kendiniz çağırın. Geri yükleme ve `syncPurchases` bu kipte `observer_mode_enabled` verir; paketler fiyatsız gelir.
- **Yönetim:** Amazon abonelik yönetim adresi vermez. Customer Center, aboneliğin Amazon hesabından yönetildiğini yazar.

Sınama: cihaza Amazon App Tester kurun, Developer Console'dan indirdiğiniz `amazon.sdktester.json` dosyasını `/sdcard/` altına kopyalayın
ve sandbox kipini açın. App Tester fişini yalnız Monaryo'daki **sandbox** uygulaması kabul eder.

```bash
adb push amazon.sdktester.json /sdcard/amazon.sdktester.json
adb shell setprop debug.amazon.sandboxmode debug   # kapatmak için: none
```

## Mağaza teklifleri

```csharp
var offers = await Monaryo.GetOffersAsync("com.acme.premium.annual");
var winBack = offers.FirstOrDefault(o => o.Kind == StoreOfferKind.WinBack && o.IsEligible);
if (winBack != null) await Monaryo.PurchasePackageAsync(annualPackage, winBack);
```

Teklif kodları (`StoreOfferKind.OfferCode`) satın alınmaz: `PresentOfferCodeRedemptionAsync(offer)` iOS'ta App Store kod
ekranını açar (teklif gerekmez); Android'de ve Editor/masaüstünde teklifin `RedemptionUrl` adresini (Google'da yoksa
`https://play.google.com/redeem?code=…`) açar. Teklif bu platformda kullanılamıyorsa `offer_not_supported`, abone uygun
değilse `offer_not_eligible` döner. Test Store teklifle satın almayı desteklemez (`offer_not_supported`).

## İmzalı yanıtlar (trusted entitlements)

Sunucu `/sdk/v1/*` yanıtlarını Ed25519 ile imzalar (sözleşme 3.7). `CustomerInfo.Verification` sonucu taşır:
`Verified`, `Failed` ya da `NotRequested`.

| `EntitlementVerification` | Davranış |
|---|---|
| `Disabled` | Nonce gönderilmez, doğrulama yapılmaz; sonuç `NotRequested` |
| `Informational` (varsayılan) | Yanıt doğrulanır, sonuç `Verification`'a yazılır; doğrulanamayan yanıttaki haklar yine döner |
| `Enforced` | Doğrulanamayan yanıt (hata yanıtları dahil) `signature_verification_failed` olur, önbellek güncellenmez; yalnız doğrulanamayan `429`/`5xx`, gövdesi okunmadan geçici sunucu hatası olur |

`SigningPublicKeys` verilirse yalnız bu anahtarlara güvenilir; verilmezse anahtarlar `GET /sdk/v1/keys` ile ilk
kullanımda alınıp cihazda saklanır (bilinmeyen anahtar kimliğinde en çok dakikada bir yeniden okunur). Cihazda doğrulamayı
yerel SDK yapar. Editor, masaüstü ve WebGL'de .NET Standard 2.1'de Ed25519 olmadığından paket RFC 8032 doğrulamasının
küçük, saf C# uygulamasını (`System.Numerics.BigInteger`) içerir; masaüstü/WebGL üretim derlemeleri de aynı korumayı alır.

## Sunucuya ulaşılamazken geçici hak

Satın alma tamamlandığında Monaryo sunucusuna ulaşılamıyorsa (ağ hatası ya da `5xx`) SDK, App Store ya da Google Play işlemini cihazda doğrulayıp hakkı
geçici olarak açar. `purchase` hata vermez ve dönen hakta `IsProvisional` `true` olur: cihazda doğrulandı, sunucu henüz onaylamadı.

```csharp
Monaryo.Configure(new MonaryoConfiguration("mpk_ornek_anahtar") { OfflinePurchaseAccess = true }); // false: kapalı

if (info.HasProvisionalEntitlements) ShowPendingNote(); // "satın almanız onaylanıyor" notu
```

- **Süre:** en çok 3 gün; ürünün süresi ya da mağazadaki bitiş daha erkense o an. `ExpiresAt` bu anı gösterir.
- **Sunucu dönünce** işlem kendiliğinden gönderilir ve sunucunun yanıtı geçerli olur. Sunucu reddederse ya da mağaza iade bildirirse
  hak hemen kapanır.
- **Açılmadığı durumlar:** sunucunun açık reddi (`4xx`), bekleyen ödeme, iade, tüketilebilir ürün, başka kullanıcının işlemi, test/canlı
  ortam karışması ve ürün-hak eşlemesi cihaza hiç inmemiş uygulama. Eşleme teklifler okununca imzalı olarak gelir.
- **Varsayılan:** `informational` kipinde açık, `enforced` kipinde kapalı. `enforced` yalnız sunucunun imzaladığı hakka güvenir; geçici hakkı
  isterseniz `true` verin. `disabled` kipinde, gözlemci kipinde ve Test Store'da her zaman kapalıdır.
- Geçici hak varken `Verification` `verified` olmaz. Sunucunuzda açtığınız içerik için hakkı sunucudan doğrulayın: geçici hak sunucuda görünmez.
- Geri yükleme ve cüzdan bakiyesi kapsam dışıdır; ikisi de sunucu yanıtı ister.
- Amazon Appstore, WebGL, masaüstü ve Editor'de yoktur: cihazda doğrulanabilen mağaza işlemi bulunmaz.

Kuralların tamamı: [sözleşme 7.7](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

## Apple Ads kaynağı

İndirmenin hangi Apple Ads kampanyasından geldiğini müşteri kaydına yazar. Yalnız siz çağırınca çalışır; SDK kendiliğinden jeton toplamaz.

```csharp
AppleAdsAttributionStatus status = await Monaryo.CollectAppleAdsAttributionAsync(); // Pending, Attributed, NotAttributed, Unknown
```

- İlk açılışta bir kez çağırın. Sonuç genellikle birkaç saniyede sunucuda yazılır; sonucu bilinen müşteride yeni istek Apple'a gitmez.
- Müşterinin `$appleAds…` özniteliklerinde kampanya, reklam grubu, anahtar kelime ve reklam **kimlikleri** görünür; kitlelerde ve kaynak
  kırılımında kullanılır. Adlar Apple Ads hesabının bağlanmasını ister ve bu sürümde yoktur.
- App Tracking Transparency izni gerekmez; izin verilmişse Apple etkileşim tarihini de gönderir. Verinin kullanımını App Privacy
  yanıtlarınızda siz bildirirsiniz.
- iOS 14.3 ve macOS 11.1 gerekir. Jeton alınamazsa `apple_ads_unavailable` döner. iOS dışında `unsupported_platform` döner.

Ayrıntı: [sözleşme 3.15](https://github.com/monaryo/monaryo/blob/main/contracts/sdk-v1.md).

## Neden `Task` (callback değil)?

- `async`/`await` Unity 6'da birinci sınıftır; `await` ana iş parçacığından çağrıldığında devam kodu
  `UnitySynchronizationContext` sayesinde yine **ana iş parçacığında** çalışır, sonuçla doğrudan UI güncellenir.
- Hatalar tek tip `MonaryoException` olarak `try/catch` ile yakalanır; callback'lerde unutulan hata parametresi
  ve iç içe geri çağrı sorunları ortadan kalkar. `catch … when (error.UserCancelled)` iptali ayrı ele alır.
- `Task` standart .NET türüdür: çekirdek katman Unity'siz `dotnet test` ile doğrulanabilir. Unity'nin `Awaitable`
  türü yalnız Unity içinde çalışır ve sınanamazdı. Yerel geri çağrılar (Swift/Kotlin iş parçacıkları) çekirdekte
  `TaskCompletionSource` ile `Task`'e çevrilir; `CustomerInfoUpdated` dinleyicileri `Configure` anındaki bağlama
  (ana iş parçacığı) gönderilir.

## Web ödemesi (WebGL, masaüstü, Editor)

Uygulama mağazası olmayan ortamlarda paketler, konsolda bağladığınız ödeme sağlayıcısından (Stripe, Paddle, iyzico) satın
alınır (sözleşme 3.11). Kart bilgisi yalnız sağlayıcının sayfasında girilir. Test Store açıkken (Editor'de varsayılan)
kullanılmaz; Editor'de denemek için `UseTestStore = false` verin ve sandbox uygulamanızın anahtarını kullanın.

```csharp
var offerings = await Monaryo.GetOfferingsAsync();
var monthly = offerings.Current?.Monthly;
priceLabel.text = monthly.Product.PriceString;              // sağlayıcıdaki fiyat, ör. ₺399,99
// monthly.WebProduct: Provider ("stripe" | "paddle" | "iyzico"), PriceMicros, Currency, Period ("P1M"), TrialPeriod ("P7D")

try
{
    var result = await Monaryo.PurchasePackageAsync(monthly, new PurchaseOptions { Locale = "tr" }, destroyCancellationToken);
    premiumBadge.SetActive(result.CustomerInfo.IsEntitlementActive("premium"));
}
catch (MonaryoException error) when (error.UserCancelled)
{
    // vazgeçti, beklemeyi iptal etti ya da oturumun süresi doldu
}
catch (MonaryoException error) when (error.Code == MonaryoErrorCode.PaymentPending)
{
    // 10 dakikada sonuçlanmadı; sonucu daha sonra ResumeCheckoutAsync ile sorun
}
catch (MonaryoException error) when (error.Code == MonaryoErrorCode.BuyerRequired)
{
    ShowBuyerForm(error.Fields.Keys);                       // iyzico: eksik alanlar (phone, identityNumber …)
}
```

Açılışta (özellikle WebGL'de) ödemeden dönüşü işleyin:

```csharp
var resumed = await Monaryo.ResumeCheckoutAsync();          // ödemeden dönülmediyse null
if (resumed?.Status == ResumeCheckoutStatus.Completed) Debug.Log("Satın alındı: " + resumed.Purchase.ProductIdentifier);
```

| Ortam | Davranış |
|---|---|
| Masaüstü, Editor | Sistem tarayıcısı açılır; `PurchasePackageAsync` sonucu sunucudan sorarak bekler ve `CancellationToken` ile iptal edilir |
| WebGL, `CheckoutMode.Redirect` (varsayılan) | Aynı sekmede sağlayıcı sayfasına gidilir, oyun kapanır; dönüşte sonucu `ResumeCheckoutAsync` verir |
| WebGL, `CheckoutMode.Popup` | Yeni pencere açılır, oyun açık kalır ve sonuç aynı sayfada beklenir; pencere engellenirse `Redirect` ile sürer |
| iOS, Android | Web ödemesi **başlatılmaz**; mağazanın kendi satın alması çalışır, `WebProduct` ve `ResumeCheckoutAsync` sonucu `null` olur |

Kip `MonaryoConfiguration.CheckoutMode` ya da `PurchaseOptions.CheckoutMode` ile seçilir. Unity tıklamayı C#'a tarayıcı
olayından sonra ilettiği için bazı tarayıcılar pencereyi engelleyebilir. Oyununuz başka bir sitede `iframe` içinde
çalışıyorsa sağlayıcılar sayfalarını orada göstermez; `Popup` kullanın.

- **İzinli dönüş adresleri:** WebGL'de dönüş adresi varsayılan olarak bulunulan sayfadır; `SuccessUrl` / `CancelUrl` ile
  değiştirilir. Adres `https` olmalı ve kökeni konsoldaki *izinli dönüş adresleri* listesinde bulunmalıdır, yoksa
  `return_url_not_allowed` döner (sandbox uygulamada `http://localhost` kabul edilir). Masaüstünde adres verilmezse
  Monaryo'nun "uygulamaya dönebilirsiniz" sayfası açılır.
- **Dönüş adresi ödeme kanıtı değildir.** SDK `monaryo_checkout` parametresini yalnız hangi oturumun sorulacağını bilmek için
  okur, sonucu `GET /sdk/v1/checkouts/{id}` ile sunucudan alır ve parametreyi adres çubuğundan kaldırır.
- **Çift ödeme koruması:** açık oturum cihazda (`PlayerPrefs`) tutulur; ağ kesilse ya da uygulama kapansa da aynı ödeme için
  ikinci oturum açılmaz. `LogOutAsync` bu kaydı siler.
- **Alıcı bilgisi (iyzico):** `PurchaseOptions.Buyer` yalnız sağlayıcıya iletilir, cihazda ve Monaryo'da saklanmaz. Eksikse
  `buyer_required` hatasının `Fields` alanı eksikleri sayar.
- **Kupon (1.5.0):** `new PurchaseOptions { CouponCode = "YAZ25" }` kodu ödeme oturumu isteğine ekler (kırpılır, boşsa gönderilmez); uygulanamayan
  kupon oturum açmaz ve `coupon_…` kodlu hata verir.
- **Mağaza kuralı:** iOS ve Android uygulamalarında dijital ürünler mağazanın satın almasıyla satılmalıdır; Mac App Store'a
  gönderilen derlemeler de bu kurala tabidir. SDK iOS ve Android oyuncularında web ödemesini hiçbir ayarla başlatmaz.
- **Abonelik yönetimi:** web aboneliğinin iptal ve kart güncelleme adresini **sunucunuz** açar
  (`POST /sdk/v1/subscribers/{appUserId}/management-session`, gizli anahtarla); oyun adresi sunucunuzdan alıp
  `Application.OpenURL` ile açar. **Gizli anahtarı (`msk_`) hiçbir zaman oyuna koymayın**: WebGL ve masaüstü derlemelerinin
  içeriği herkesçe okunabilir.
- `RestorePurchasesAsync` mağaza işlemleri içindir ve bu ortamlarda `store_not_available` döner; web satın almaları sunucudadır,
  güncel hakları `GetCustomerInfoAsync(true)` ile okuyun.
- Ödeme sonuçlandığında `CustomerInfoUpdated` tetiklenir. `ResumeCheckoutAsync` aynı oturumda aynı sonucu yeniden verebilir;
  tek seferlik ürünü iki kez teslim etmemek için `Checkout.Id` değerini denetleyin.

## Editor ve Test Store

| Ortam | Abone bilgisi, kimlik, öznitelikler | Teklifler | Satın alma / geri yükleme |
|---|---|---|---|
| iOS cihaz | MonaryoSwift | StoreKit fiyatları | StoreKit 2 |
| Android cihaz | com.monaryo | Play fiyatları | Play Billing |
| Unity Editor (varsayılan) | Monaryo API'si | Fiyatsız Test Store ürünleri (`IsTestStoreProduct`) | Test Store: `POST /sdk/v1/test-store/purchases` |
| Editor, `UseTestStore = false`; masaüstü, WebGL | Monaryo API'si | Web fiyatı olan paketler, sağlayıcının fiyatıyla | [Web ödemesi](#web-ödemesi-webgl-masaüstü-editor); geri yükleme `store_not_available` |
| Cihaz, `UseTestStore = true` | Yerel SDK, Test Store kipinde | Fiyatsız Test Store ürünleri | Test Store (yerel paywall ve Customer Center da çalışır) |

Test Store konsolda uygulama için açılmalıdır; kapalıysa `test_store_disabled` döner. Test Store işlemleri
`store: "test"`, sandbox ortamı olarak yazılır, gelir göstergelerine girmez; aynı ürün kimliğiyle tanımlı Apple/Google
ürününün haklarını açar. Yenileme, iptal, faturalama sorunu, süre bitimi ve iade konsoldan simüle edilir. Ürün kimliği
paketin Apple kimliğidir, yoksa Google kimliğinin `productId` kısmı; abonelik dönemi paket tipinden (`$annual` → `P1Y`,
`$monthly` → `P1M` …) gelir.

## 1.4.0

Bu bölümdeki API'ler 1.4.0 ile gelir. Var olan çağrıların ve hata kodlarının davranışı değişmedi.

### Hata nedeni: `FailureReason` ve `StoreCode`

Mağaza kaynaklı satın alma hatalarında `MonaryoException` iki alan daha taşır. `Code` değerleri aynıdır; var olan `catch`
blokları olduğu gibi çalışır.

| Alan | İçerik |
|---|---|
| `FailureReason` | Platformdan bağımsız neden (`PurchaseFailureReason` sabitleri, sözleşme 7.5); mağaza hatası değilse `null` |
| `StoreCode` | Mağazanın ham kodu (ör. `SERVICE_UNAVAILABLE(2)`, `StoreKitError.networkError`); destek ve hata ayıklama içindir, bilinmiyorsa `null` |

`PurchaseFailureReason` sabitleri: `Cancelled`, `Pending`, `NetworkError`, `StoreUnavailable`, `BillingUnavailable`, `InsufficientFunds`,
`FeatureNotSupported`, `ProductNotAvailable`, `ProductAlreadyOwned`, `ProductNotOwned`, `OfferNotEligible`, `OfferInvalid`,
`NotEntitled`, `DeveloperError`, `StoreProblem`.

```csharp
catch (MonaryoException error) when (error.FailureReason == PurchaseFailureReason.BillingUnavailable)
{
    // Aynı store_not_available kodunun altındaki neden: kullanıcıyı Play Store'u güncellemeye yönlendirin
    Debug.LogWarning($"{error.Code} / {error.FailureReason} / {error.StoreCode}");
}
```

iOS ve Android'de alanları yerel SDK doldurur. Web ödemesinde vazgeçilen ödeme `cancelled`, sonuçlanmayan ödeme `pending`,
başarısız ödeme `store_problem` nedenini taşır; `StoreCode` boştur.

### Günlük düzeyi

```csharp
Monaryo.LogLevel = LogLevel.Debug; // None, Error, Warn (varsayılan), Info, Debug
```

`Configure` öncesinde de sonrasında da atanabilir; her düzey kendinden önemli olanları da yazar. iOS'ta MonaryoSwift'in
(`os.Logger`, alt sistem `com.monaryo.sdk`), Android'de com.monaryo'nun (Logcat, `Monaryo` etiketi) günlük düzeyini belirler.
Editor, masaüstü ve WebGL'de aynı düzey C# istemcisinin Unity Console'a (`Debug.LogError` / `LogWarning` / `Log`) yazdıklarını
süzer. Günlük iletileri anahtar, jeton ya da kişisel veri içermez.

### Geri yükleme: `syncWithAppStore`

```csharp
await Monaryo.RestorePurchasesAsync(syncWithAppStore: true);
```

iOS'ta geri yüklemeden önce `AppStore.sync()` çağrılır. Bu çağrı kullanıcıdan App Store parolasını isteyebilir; yalnız
kullanıcı "Satın alımları geri yükle" düğmesine bastığında ve beklenen satın alma görünmüyorsa kullanın. Kullanıcı parola
ekranını kapatırsa `purchase_cancelled` fırlatılır. Varsayılan `false`'tur (`RestorePurchasesAsync()` ile aynı). Android,
Editor, masaüstü ve WebGL'de değer yok sayılır.

### Play uygulama içi iletileri

```csharp
private void OnApplicationPause(bool paused)
{
    if (!paused) Monaryo.ShowInAppMessages();
}
```

Aboneliğin ödemesi reddedildiğinde Play, kullanıcının ödeme yöntemini oyundan çıkmadan düzeltebileceği bir şerit gösterir;
gösterilecek ileti yoksa hiçbir şey olmaz. Kullanıcı ödemeyi düzeltirse abonelik yeniden eşitlenir ve `CustomerInfoUpdated`
tetiklenir. Çağrı etkin Activity'yi kendisi bulur ve **hiçbir zaman hata fırlatmaz** (sorunlar günlüğe yazılır). Yalnız
Android'de Google Play ile iş yapar; Editor, masaüstü, WebGL, Test Store ve Amazon kipinde ve `Configure` öncesinde
hiçbir şey yapmaz. Açılışta `Configure` sonrasında da bir kez çağırabilirsiniz.

**App Store iletileri (iOS 16+, 1.4.2).** StoreKit ödeme sorunu, fiyat artışı onayı ve win-back iletilerini uygulama öne gelince
kendisi gösterir. İletinin oyun sırasında açılmasını önlemek için `Configure` sonrasında bir kez `Monaryo.DeferStoreMessages()`
çağırın; iletiler bekletilir ve iOS'ta `Monaryo.ShowInAppMessages()` bekleyenleri gösterir (yukarıdaki `OnApplicationPause` örneği
iki platformda da çalışır).

### App Store'dan başlatılan satın alma (purchase intent)

Kullanıcı App Store ürün sayfasındaki tanıtılan bir ürüne ya da win-back teklifine dokunduğunda oyun açılır ve bir satın alma
niyeti gelir (iOS 16.4+; win-back iOS 18+). Unity paketi bunu **"ertele + olay"** modeliyle sunar:

```csharp
Monaryo.Configure(new MonaryoConfiguration("mpk_…")
{
    // Ana iş parçacığında çağrılır. Dinleyici verildiğinde satın alma yerel tarafta hemen ertelenir.
    OnPurchaseIntent = intent => pendingIntent = intent,
});

// Uygun anda (oturum açıldıktan, karşılama bittikten sonra) tamamlayın:
PurchaseResult result = await Monaryo.PurchaseIntentAsync(pendingIntent);
```

- **Dinleyici yoksa** hiçbir şey değişmez: yerel SDK'nın varsayılanı geçerlidir ve satın alma hemen tamamlanır
  (`CustomerInfoUpdated` tetiklenir).
- **Dinleyici varsa** her niyet ertelenir ve `StorePurchaseIntent` (`ProductIdentifier`, `WinBackOfferIdentifier`) olarak
  dinleyiciye gelir. Satın almayı `PurchaseIntentAsync(intent)` başlatır; sonuç ve hatalar `PurchasePackageAsync` ile aynıdır,
  win-back teklifi varsa uygulanır. Hemen satın almak isteyen oyun dinleyicinin içinde doğrudan `PurchaseIntentAsync`
  çağırır.
- **Neden bu model?** Yerel işleyici kararı bekleyerek alır. Karar C#'tan beklenseydi oyun döngüsü duraklamışken, sahne
  yüklenirken ya da dinleyici hata verdiğinde App Store satın alması askıda kalırdı. Bu modelde yerel işleyici yönetilen
  kodu hiç beklemez; karar anı tümüyle oyundadır.
- Niyet başarılı satın almaya dek yerel tarafta saklanır (iptal ya da hata sonrası aynı niyet yeniden denenebilir) ve
  yeniden `Configure` çağrısında silinir; geçersiz niyet `product_not_available` verir. Niyet bellektedir: oyun kapanırsa
  kullanıcı satın almayı App Store'dan yeniden başlatır.
- Niyet oyun açılırken gelebileceği için dinleyici olay olarak değil, `Configure` ile verilir.
- Android, Editor, masaüstü ve WebGL'de dinleyici hiç çağrılmaz; `PurchaseIntentAsync` `unsupported_platform` verir.
  Gözlemci kipinde ve Test Store'da yerel SDK bu satın almaları dinlemez.

### Hesap kimliği yardımcıları (gözlemci kipi)

```csharp
string token = Monaryo.AppAccountToken("user_42");         // 573baabb-5ca4-5a23-b3a1-18d027eadd8d
string accountId = Monaryo.ObfuscatedAccountId("user_42"); // 573baabb5ca42a23f3a118d027eadd8dc9bed70e40708a1b1ed9410b00feed0e
```

Sözleşme 7.6'daki değerleri üretir: kullanıcı kimliğinin SHA-256 özetinden Apple `appAccountToken` (UUID) ve Google Play
`obfuscatedAccountId` (64 onaltılık karakter). SDK kendi satın almalarında bunları zaten gönderir. Gözlemci kipinde kendi
StoreKit / Play Billing kodunuz aynı değerleri verirse oyun dışında tamamlanan satın almalar (ör. sonradan onaylanan ödeme)
da doğru aboneye yazılır. İşlevler saftır: ağ çağrısı yapmaz, `Configure` gerektirmez, her platformda aynı sonucu verir.

### Satın alma denemesi olayları

Monaryo her satın alma ve geri yükleme denemesinin sonucunu (tamamlandı, vazgeçildi, beklemede, başarısız) huni ve hata
raporları için toplar (sözleşme 3.6.1). Bunun için kod yazmanız gerekmez:

| Ortam | Olayı gönderen | `store` |
|---|---|---|
| iOS / Android cihaz | Yerel SDK (MonaryoSwift, com.monaryo); C# katmanı ayrıca olay göndermez | `apple`, `google`, `amazon`, `test` |
| Editor (Test Store) | C# istemcisi: satın alma ve geri yükleme | `test` |
| Editor, masaüstü, WebGL (web ödemesi) | C# istemcisi: satın alma (dönüşte ya da yeniden açılışta okunan sonuç dahil, oturum başına bir kez) | `stripe`, `paddle`, `iyzico` |

- Olaylar cihazda kalıcı bir kuyruğa (en çok 100 olay) yazılır ve `POST /sdk/v1/events` ile gönderilir. Ağ yoksa sonraki
  olayda ya da sonraki `Configure` çağrısında aynı kimlikle yeniden denenir; sunucu aynı olayı iki kez yazmaz. 30 günü geçen
  ve sunucunun kalıcı olarak reddettiği olaylar düşürülür.
- Gönderim satın almayı bekletmez ve sonucunu ya da fırlatılan hatayı değiştirmez.
- Başarısız denemenin `errorCode` değeri `FailureReason`'dır; Monaryo'nun reddettiği istekte sunucunun kendi kodu, Monaryo'ya
  ulaşılamadığında `network_error`.
- Deneme başlamadan dönen hatalar (`purchase_in_progress`, geçersiz adres, satılamayan paket) olay üretmez.
- `ObserverMode` açıkken olay gönderilmez: satın almayı sizin kodunuz yapar.

## Hata kodları

Bütün hatalar `MonaryoException` tipindedir: `Code`, `Status` (yalnız sunucu hatalarında), `TraceId`, `Detail`,
`Fields`, `NativeCode` (eşleme öncesi yerel kod), `UserCancelled`, `IsRetryable`. Kodlar `MonaryoErrorCode`
sabitleridir. Mağaza kaynaklı hatalarda `FailureReason` ve `StoreCode` da doludur
([1.4.0](#hata-nedeni-failurereason-ve-storecode)).

Sunucu kodları (sözleşmeyle birebir): `invalid_api_key`, `public_key_not_allowed`,
`validation_failed`, `subscriber_not_found`, `store_verification_failed`, `store_not_configured`, `store_unavailable`,
`product_not_configured`, `environment_mismatch`, `rate_limited`, `transaction_not_found`, `entitlement_not_found`,
`store_action_unsupported`, `subscription_not_active`, `approval_required`, `test_store_disabled`, `invalid_nonce`,
`offer_not_found`, `offer_not_eligible`, `insufficient_balance`, `idempotency_key_reused`, `client_spend_disabled`,
`currency_not_found`, `balance_limit_exceeded`, `redemption_code_invalid`,
`redemption_code_expired`, `redemption_code_used`, `return_url_not_allowed`, `buyer_required`, `already_subscribed`,
`web_payments_not_configured`, `checkout_not_found`,
`checkout_in_progress`, `checkout_rejected`, `secret_key_only`, `no_web_subscription`.

| Kod | Anlamı | Birleştirilen yerel kodlar |
|---|---|---|
| `purchase_cancelled` | Kullanıcı satın almayı iptal etti, web ödemesinden vazgeçti ya da ödeme oturumunun süresi doldu | Swift/Kotlin `purchase_cancelled` |
| `payment_pending` | Ödeme onay bekliyor ya da web ödemesi 10 dakikada sonuçlanmadı | Swift `payment_pending`, Kotlin `purchase_pending` |
| `purchase_in_progress` | Başka bir satın alma sürüyor | — |
| `product_not_available` | Paket/ürün mağazada yok | Swift/Kotlin `product_not_available` |
| `product_already_owned` | Ürün zaten sahipli (Android) | Kotlin `product_already_owned` |
| `store_error` | Mağaza hatası ya da başarısız web ödemesi | Swift `store_error`, Kotlin `store_problem` |
| `store_not_available` | Mağaza yok / Billing kullanılamıyor | Kotlin `billing_unavailable`; Editor, masaüstü ve WebGL'de web fiyatı olmayan paket |
| `network_error` | Ağ hatası / zaman aşımı | Swift/Kotlin `network_error`, `timeout` |
| `unexpected_response` | Yanıt çözülemedi | Swift `decoding_failed`, Kotlin `invalid_response`, `http_error` |
| `configuration_error` | Geçersiz yapılandırma | Swift `invalid_configuration` |
| `secret_key_not_allowed` | `msk_` anahtarı verildi | — |
| `invalid_app_user_id` | `appUserId` biçimi geçersiz | Swift/Kotlin `invalid_app_user_id` |
| `not_configured` | `Configure` çağrılmadı | — |
| `native_module_unavailable` | Yerel eklenti derlemeye girmedi | — |
| `unsupported_platform` | İşlem bu platformda yok (ör. Android'de ATT) | — |
| `observer_mode_enabled` | SDK gözlemci kipinde; satın almayı kendi kodunuzla yapıp bildirin | — |
| `observer_mode_required` | Satın alma bildirimi yalnız gözlemci kipinde kullanılır | — |
| `no_active_subscription` | Android: değiştirilecek etkin abonelik yok | — |
| `signature_verification_failed` | Yanıt imzası doğrulanamadı (`Enforced`) | Swift/Kotlin aynı kod |
| `offer_not_supported` | Teklif bu platformda / bu yolla kullanılamaz | Swift/Kotlin aynı kod |
| `flow_not_found` | Akış yayında değil ya da bulunamadı (`PresentFlowAsync` sonucunda `Error`) | Sunucu, Swift, Kotlin aynı kod |
| `presentation_unavailable` | Yerel ekran gösterilemedi (pencere/Activity yok, Editor/masaüstü) | Swift aynı kod |
| `paywall_not_available` | Teklif ya da yayınlanmış paywall yok | Swift `paywall_unavailable`, Kotlin `paywall_not_available` |
| `paywall_no_packages` | Paywall'da satın alınabilir paket yok | Kotlin aynı kod |
| `unsupported_paywall_schema` | Paywall şema sürümü desteklenmiyor | Swift/Kotlin aynı kod |
| `invalid_paywall` | Paywall belgesi bozuk | Swift/Kotlin aynı kod |
| `unknown_error` | Sınıflandırılamayan hata | Kotlin `unknown_error` |

Sözleşmede olmayan yeni bir sunucu kodu `unexpected_response` (429 için `rate_limited`) olarak genelleştirilir; ham kod
`NativeCode`'da kalır.

## Gizlilik bildirimi (iOS)

Unity, paketteki `Plugins/iOS/MonaryoSwift/PrivacyInfo.xcprivacy` dosyasını dışa aktarılan Xcode projesinin
`UnityFramework/PrivacyInfo.xcprivacy` bildirimiyle birleştirir. Bildirilen veri türleri ve sizin eklemeniz gereken isteğe
bağlı öznitelikler [MonaryoSwift README](https://github.com/monaryo/monaryo/blob/main/sdks/swift/README.md#gizlilik-bildirimi-privacy-manifest) tablosundadır.

## Mimari

```
Runtime/Core/     Unity'siz C# çekirdeği: Monaryo (statik cephe), MonaryoClient, modeller, JSON, doğrulama,
                  hata kodları, köprü protokolü (NativeBridgePlatform) Editor/masaüstü/WebGL istemcisi
                  (ManagedPlatform), web ödemesi (CheckoutController) ve satın alma denemesi olayları
                  (PurchaseAttemptEvents)
Runtime/Unity/    Unity bağlantısı: platform seçimi, UnityWebRequest, PlayerPrefs, iOS (DllImport) ve
                  Android (AndroidJavaProxy) kanalları
Plugins/iOS/      MonaryoUnity (Swift @_cdecl köprüsü) + MonaryoSwift aynası
Plugins/WebGL/    MonaryoBrowser.jslib: web ödemesinin tarayıcı yüzeyi
Plugins/Android/  MonaryoBridge.androidlib: Kotlin köprüsü + com.monaryo aynası (vendor/kotlin), kendi build.gradle'ı
Editor/           Derleme denetimi ve iOS Xcode sonrası işlemi
Tests/Editor/     NUnit testleri (Unity Test Framework ve dotnet ortak)
Tools~/           Ayna betiği ve dotnet test projeleri (Unity içe aktarmaz)
```

**External Dependency Manager neden yok?** Android köprüsü Unity'nin kendi Gradle derlemesine `.androidlib` modülü
olarak girer ve bağımlılıklarını (Play Billing, coroutines, Compose) kendi `build.gradle` dosyasında Maven'dan çözer.
iOS tarafında harici pod yoktur; MonaryoSwift kaynakları UnityFramework hedefinde derlenir. EDM4U eklemek yalnız
ek bir paket ve çözümleme adımı getirirdi.

## Geliştirme

```sh
# Yerel SDK kaynaklarını (sdks/swift, sdks/android) aynala / birebir aynılığını SHA-256 ile denetle
node "Tools~/sync-native-sources.mjs"
node "Tools~/sync-native-sources.mjs" --check

# Unity'siz çekirdek: derleme (netstandard2.1, C# 9) ve NUnit testleri
dotnet test "Tools~/CoreTests/Tests/Monaryo.Core.Tests.csproj"
```

Sürüm geçmişi: [CHANGELOG.md](CHANGELOG.md).

Unity içindeki testler: test projesinin `Packages/manifest.json` dosyasına `"testables": ["com.monaryo.unity"]`
ekleyip Test Runner > EditMode ile ya da `Unity -batchmode -runTests -testPlatform EditMode` ile çalıştırın.
