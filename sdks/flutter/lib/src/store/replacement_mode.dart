import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';

import '../paywall/product_terms.dart';

/// Google Play'de abonelik planı değişiminde eski dönemin kalan değerinin
/// nasıl ele alınacağı (`Monaryo.changeSubscription`). App Store'da değişimi
/// abonelik grubu yönetir; değer yok sayılır.
enum SubscriptionReplacementMode {
  /// Play'in önerisine göre SDK seçer (varsayılan): birim zamandaki fiyat
  /// artıyorsa [chargeProratedPrice], düşüyorsa [deferred],
  /// karşılaştırılamıyorsa Play'in varsayılanı [withTimeProration]; ön ödemeli
  /// plana geçişte [chargeFullPrice]. Aynı aboneliğin temel planları arasındaki
  /// geçişte Play Console'da seçilen mod uygulanır.
  automatic,

  /// Hemen geçer; kalan değer yeni planın süresine eklenir, yeni fiyat sonraki
  /// yenilemede alınır.
  withTimeProration,

  /// Hemen geçer; aradaki fark alınır, yenileme tarihi değişmez. Yalnız birim
  /// zamandaki fiyat artıyorsa geçerlidir.
  chargeProratedPrice,

  /// Hemen geçer; yeni fiyat sonraki yenilemede alınır. Süren ücretsiz
  /// denemeyi korur.
  withoutProration,

  /// Hemen geçer ve yeni planın tam fiyatı alınır; kalan değer yeni dönemin
  /// süresine eklenir.
  chargeFullPrice,

  /// Eski plan dönem sonuna dek sürer, yeni plan yenilemede başlar. O ana dek
  /// haklar eski plandan gelir.
  deferred,
}

/// [SubscriptionReplacementMode.automatic] için Play'in önerdiği modu seçer.
///
/// Play, sahip olunan temel planı bildirmez. Bu yüzden eski ürünün
/// ([oldProducts]) bütün temel planları [target] ile karşılaştırılır ve yalnız
/// hepsi aynı yönü gösteriyorsa yükseltme ya da düşürme sayılır.
SubscriptionReplacementMode selectReplacementMode(
  GooglePlayProductDetails target,
  Iterable<GooglePlayProductDetails> oldProducts,
) {
  final PricingPhaseWrapper? next = _offerOf(target)?.pricingPhases.lastOrNull;
  if (next?.recurrenceMode == RecurrenceMode.nonRecurring) {
    return SubscriptionReplacementMode.chargeFullPrice;
  }
  final double? newPrice = next == null ? null : _monthlyPrice(next);
  final List<PricingPhaseWrapper> phases = <PricingPhaseWrapper>[
    for (final GooglePlayProductDetails p in oldProducts)
      if (_offerOf(p) case final SubscriptionOfferDetailsWrapper offer
          when offer.offerId == null)
        ?offer.pricingPhases.lastOrNull,
  ];
  final List<double> oldPrices = phases
      .map(_monthlyPrice)
      .nonNulls
      .toList(growable: false);
  final bool comparable =
      phases.isNotEmpty &&
      oldPrices.length == phases.length &&
      phases.every(
        (PricingPhaseWrapper p) =>
            p.priceCurrencyCode == next?.priceCurrencyCode,
      );
  if (newPrice == null || !comparable) {
    return SubscriptionReplacementMode.withTimeProration;
  }
  if (oldPrices.every((double old) => newPrice > old)) {
    return SubscriptionReplacementMode.chargeProratedPrice;
  }
  if (oldPrices.every((double old) => newPrice < old)) {
    return SubscriptionReplacementMode.deferred;
  }
  return SubscriptionReplacementMode.withTimeProration;
}

/// SDK modunun Play Billing karşılığı; `automatic` önce
/// [selectReplacementMode] ile çözülür.
ReplacementMode playReplacementMode(SubscriptionReplacementMode mode) =>
    switch (mode) {
      SubscriptionReplacementMode.automatic ||
      SubscriptionReplacementMode.withTimeProration =>
        ReplacementMode.withTimeProration,
      SubscriptionReplacementMode.chargeProratedPrice =>
        ReplacementMode.chargeProratedPrice,
      SubscriptionReplacementMode.withoutProration =>
        ReplacementMode.withoutProration,
      SubscriptionReplacementMode.chargeFullPrice =>
        ReplacementMode.chargeFullPrice,
      SubscriptionReplacementMode.deferred => ReplacementMode.deferred,
    };

SubscriptionOfferDetailsWrapper? _offerOf(GooglePlayProductDetails product) {
  final int? index = product.subscriptionIndex;
  final List<SubscriptionOfferDetailsWrapper>? offers =
      product.productDetails.subscriptionOfferDetails;
  if (index == null || offers == null || index >= offers.length) return null;
  return offers[index];
}

double? _monthlyPrice(PricingPhaseWrapper phase) {
  final double? months = SubscriptionPeriod.parseIso8601(
    phase.billingPeriod,
  )?.months;
  return months == null ? null : phase.priceAmountMicros / months;
}
