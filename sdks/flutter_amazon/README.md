# monaryo_flutter_amazon

> English: [README.en.md](README.en.md)

`monaryo_flutter` için isteğe bağlı Amazon Appstore mağaza katmanı. Yalnız Android. API belgesi: [Monaryo Flutter SDK](https://pub.dev/packages/monaryo_flutter).

Fire tablet, Fire TV ve Amazon Appstore'dan dağıtılan Android yapıları için isteğe bağlı destek (Amazon Appstore SDK 3.0.9).
Varsayılan mağaza Google Play'dir. Amazon ve Google Play için ayrı yapı çıkarın; mağaza yapılandırmayla seçilir, cihazdan tahmin
edilmez. **iOS'ta ve web'de Amazon Appstore yoktur.** Öteki platformlarda `AmazonAppstore()` ve `recordAmazonPurchase` `unsupported_platform` verir.

1. İsteğe bağlı paketi ekleyin:

   ```yaml
   dependencies:
     monaryo_flutter_amazon: ^1.4.2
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
import 'package:monaryo_flutter/monaryo_flutter.dart';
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
- **Hata nedeni (1.4.0):** `MonaryoException.failureReason` ve ham Amazon durumu `storeCode`: `FAILED` → `cancelled`, `PENDING` →
  `pending`, `INVALID_SKU` → `product_not_available`, `ALREADY_PURCHASED` → `product_already_owned`, `NOT_SUPPORTED`,
  `INVALID_REQUEST` ve `INACTIVE_BASE_SUBSCRIPTION` → `store_problem`. Var olan `code` değerleri değişmedi. Amazon ağ hatasını
  ayrı bildirmez.
- **Satın alma denemesi olayları (1.4.0):** `monaryo_flutter` satın alma ve geri yükleme sonucunu `store: amazon` ile kendisi
  gönderir; bu pakette çağrılacak bir şey yoktur.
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

## Geliştirme

Android kaynakları `sdks/android` klasöründen aynalanır:

```bash
node tool/sync-native-sources.mjs          # aynayı yeniler
node tool/sync-native-sources.mjs --check  # güncel mi denetler
flutter analyze
flutter test
```
