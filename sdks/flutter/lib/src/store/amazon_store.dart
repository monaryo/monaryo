import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';

import 'monaryo_store.dart';

/// Amazon Appstore'dan satın alan mağaza katmanlarının arayüzü (sözleşme 3.12).
///
/// Uygulaması isteğe bağlı `monaryo_flutter_amazon` paketindeki
/// `AmazonAppstore`'dur; Google Play kullanan uygulamanın paketine Amazon
/// bağımlılığı girmez. `Monaryo.configure(store: AmazonAppstore())` ile seçilir.
///
/// [buy], Amazon'un sonucunu bekler: iptal, onay bekleyen ödeme ve hata
/// `MonaryoException` olarak fırlatılır, tamamlanan satın alma [transactions]
/// akışına satın alınan ürünün kimliğiyle düşer. [finish] teslimi bildirir
/// (`notifyFulfillment`) ve yalnız makbuz Monaryo'da doğrulandıktan sonra
/// çağrılır.
abstract interface class MonaryoAmazonStore implements MonaryoStore {
  /// Etkin Amazon aboneliğini [product] planına geçirir. [immediate] `false`
  /// ise değişim dönem sonunda uygulanır.
  Future<AmazonSubscriptionChange> modifySubscription(
    ProductDetails product, {
    required bool immediate,
  });
}

/// Amazon plan değişiminin sonucu.
class AmazonSubscriptionChange {
  /// Yeni bir [AmazonSubscriptionChange] oluşturur.
  const AmazonSubscriptionChange({
    required this.current,
    this.ended = const <StoreTransaction>[],
  });

  /// Geçerli makbuz. Dönem sonundaki değişimde yenilemeye dek eski plana
  /// aittir.
  final StoreTransaction current;

  /// Hemen yapılan değişimde kapanan eski makbuzlar.
  final List<StoreTransaction> ended;
}

/// Amazon Appstore ürünü.
///
/// Amazon yalnız biçimlendirilmiş fiyat verir. Tutar ve para birimi metinden
/// kesin çıkarılamıyorsa [rawPrice] `0`, [currencyCode] boştur ve fiyat
/// Monaryo'ya bildirilmez; [price] yine doğru gösterilir.
class AmazonProductDetails extends ProductDetails {
  /// Yeni bir [AmazonProductDetails] oluşturur.
  AmazonProductDetails({
    required super.id,
    required super.title,
    required super.description,
    required super.price,
    required super.rawPrice,
    required super.currencyCode,
    super.currencySymbol,
    this.subscriptionPeriod,
    this.freeTrialPeriod,
  });

  /// Abonelik dönemi (ISO 8601); tek seferlik üründe `null`.
  final String? subscriptionPeriod;

  /// Ücretsiz deneme (ISO 8601); müşteri uygun değilse Amazon döndürmez.
  final String? freeTrialPeriod;

  /// [rawPrice] ve [currencyCode] biliniyor mu.
  bool get hasRawPrice => rawPrice > 0 && currencyCode.isNotEmpty;
}
