import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:in_app_purchase_platform_interface/in_app_purchase_platform_interface.dart';
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_2_wrappers.dart';

import '../models/checkout.dart';
import '../store/amazon_store.dart';

/// Abonelik dönemi birimi.
enum PeriodUnit {
  /// Gün.
  day,

  /// Hafta.
  week,

  /// Ay.
  month,

  /// Yıl.
  year,
}

/// Abonelik dönemi (ör. 1 yıl, 3 ay).
class SubscriptionPeriod {
  /// Yeni bir [SubscriptionPeriod] oluşturur.
  const SubscriptionPeriod(this.count, this.unit);

  /// Birim sayısı.
  final int count;

  /// Birim.
  final PeriodUnit unit;

  /// ISO 8601 süresini (`P1M`, `P1Y`, `P3D`, `P1W`) çözer.
  static SubscriptionPeriod? parseIso8601(String value) {
    final RegExpMatch? match = RegExp(
      r'^P(\d+)([DWMY])$',
    ).firstMatch(value.trim().toUpperCase());
    if (match == null) return null;
    final int count = int.parse(match.group(1)!);
    if (count <= 0) return null;
    return SubscriptionPeriod(count, switch (match.group(2)!) {
      'D' => PeriodUnit.day,
      'W' => PeriodUnit.week,
      'M' => PeriodUnit.month,
      _ => PeriodUnit.year,
    });
  }

  /// Dönemin ay cinsinden karşılığı (gün ve haftalar yaklaşık).
  double get months => switch (unit) {
    PeriodUnit.day => count / 30.0,
    PeriodUnit.week => count * 7 / 30.0,
    PeriodUnit.month => count.toDouble(),
    PeriodUnit.year => count * 12.0,
  };

  /// Dönemin gün cinsinden karşılığı (ay 30, yıl 365 gün sayılır).
  int get days => switch (unit) {
    PeriodUnit.day => count,
    PeriodUnit.week => count * 7,
    PeriodUnit.month => count * 30,
    PeriodUnit.year => count * 365,
  };

  @override
  bool operator ==(Object other) =>
      other is SubscriptionPeriod && other.count == count && other.unit == unit;

  @override
  int get hashCode => Object.hash(count, unit);

  @override
  String toString() => 'SubscriptionPeriod($count ${unit.name})';
}

/// Paywall yer tutucuları için mağaza ürününden çıkarılan koşullar.
class StoreProductTerms {
  /// Yeni bir [StoreProductTerms] oluşturur.
  const StoreProductTerms({this.period, this.trialDays});

  /// Abonelik dönemi; tek seferlik üründe `null`.
  final SubscriptionPeriod? period;

  /// Ücretsiz deneme süresi (gün); deneme yoksa `null`.
  final int? trialDays;

  /// Ücretsiz deneme varsa `true`.
  bool get hasTrial => trialDays != null && trialDays! > 0;

  /// Mağaza ürününden koşulları çıkarır.
  ///
  /// StoreKit 2 ürünlerinde dönem `subscription.subscriptionPeriod`, deneme
  /// `freeTrial` ödeme biçimli tanıtım teklifinden; Google Play ürünlerinde
  /// seçili teklifin fiyat aşamalarından, Amazon ürünlerinde Amazon'un
  /// bildirdiği dönemlerden, web ürünlerinde sunucudan gelen
  /// `period` ve `trialPeriod` alanlarından okunur. Platform bilgisi yoksa dönem
  /// hazır paket kimliğinden ([packageIdentifier], ör. `$annual`) türetilir.
  static StoreProductTerms of(
    ProductDetails product, {
    String? packageIdentifier,
  }) {
    // Web ürününün dönemi sunucudan kesin gelir; paket kimliğinden türetilmez.
    if (product is WebProductDetails) return _fromWeb(product.webProduct);
    final StoreProductTerms? platformTerms = switch (product) {
      final AppStoreProduct2Details p => _fromStoreKit2(p),
      final GooglePlayProductDetails p => _fromGooglePlay(p),
      final AmazonProductDetails p => _fromAmazon(p),
      _ => null,
    };
    final SubscriptionPeriod? fallback = packageIdentifier == null
        ? null
        : periodForPackageIdentifier(packageIdentifier);
    if (platformTerms == null) return StoreProductTerms(period: fallback);
    return StoreProductTerms(
      period: platformTerms.period ?? fallback,
      trialDays: platformTerms.trialDays,
    );
  }

  /// Hazır paket kimliklerinin dönemleri.
  static SubscriptionPeriod? periodForPackageIdentifier(String identifier) =>
      switch (identifier) {
        r'$annual' => const SubscriptionPeriod(1, PeriodUnit.year),
        r'$six_month' => const SubscriptionPeriod(6, PeriodUnit.month),
        r'$three_month' => const SubscriptionPeriod(3, PeriodUnit.month),
        r'$two_month' => const SubscriptionPeriod(2, PeriodUnit.month),
        r'$monthly' => const SubscriptionPeriod(1, PeriodUnit.month),
        r'$weekly' => const SubscriptionPeriod(1, PeriodUnit.week),
        _ => null,
      };

  static StoreProductTerms _fromWeb(WebProduct product) => StoreProductTerms(
    period: SubscriptionPeriod.parseIso8601(product.period ?? ''),
    trialDays: SubscriptionPeriod.parseIso8601(product.trialPeriod ?? '')?.days,
  );

  static StoreProductTerms _fromAmazon(AmazonProductDetails product) =>
      StoreProductTerms(
        period: SubscriptionPeriod.parseIso8601(
          product.subscriptionPeriod ?? '',
        ),
        trialDays: SubscriptionPeriod.parseIso8601(
          product.freeTrialPeriod ?? '',
        )?.days,
      );

  static StoreProductTerms _fromStoreKit2(AppStoreProduct2Details details) {
    final SK2SubscriptionInfo? subscription = details.sk2Product.subscription;
    if (subscription == null) return const StoreProductTerms();
    final SK2SubscriptionPeriod sk = subscription.subscriptionPeriod;
    int? trialDays;
    for (final SK2SubscriptionOffer offer in subscription.promotionalOffers) {
      // Eklenti tanıtım teklifini de bu listeye ekler; uygunluk (daha önce
      // deneme kullanılmış mı) mağaza tarafından satın almada uygulanır.
      if (offer.type == SK2SubscriptionOfferType.introductory &&
          offer.paymentMode == SK2SubscriptionOfferPaymentMode.freeTrial) {
        trialDays = SubscriptionPeriod(
          offer.period.value * offer.periodCount,
          _unitFromStoreKit(offer.period.unit),
        ).days;
        break;
      }
    }
    return StoreProductTerms(
      period: sk.value > 0
          ? SubscriptionPeriod(sk.value, _unitFromStoreKit(sk.unit))
          : null,
      trialDays: trialDays,
    );
  }

  static PeriodUnit _unitFromStoreKit(SK2SubscriptionPeriodUnit unit) =>
      switch (unit) {
        SK2SubscriptionPeriodUnit.day => PeriodUnit.day,
        SK2SubscriptionPeriodUnit.week => PeriodUnit.week,
        SK2SubscriptionPeriodUnit.month => PeriodUnit.month,
        SK2SubscriptionPeriodUnit.year => PeriodUnit.year,
      };

  static StoreProductTerms _fromGooglePlay(GooglePlayProductDetails details) {
    final int? index = details.subscriptionIndex;
    final List<SubscriptionOfferDetailsWrapper>? offers =
        details.productDetails.subscriptionOfferDetails;
    if (index == null || offers == null || index >= offers.length) {
      return const StoreProductTerms();
    }
    final List<PricingPhaseWrapper> phases = offers[index].pricingPhases;
    if (phases.isEmpty) return const StoreProductTerms();
    // Son aşama yinelenen taban fiyattır; öncesindeki ücretsiz aşamalar
    // denemedir. Satın alınan teklif yalnız bu aşamaları uygular.
    final SubscriptionPeriod? period = SubscriptionPeriod.parseIso8601(
      phases.last.billingPeriod,
    );
    int trialDays = 0;
    for (final PricingPhaseWrapper phase in phases) {
      if (phase.priceAmountMicros != 0) continue;
      final SubscriptionPeriod? p = SubscriptionPeriod.parseIso8601(
        phase.billingPeriod,
      );
      if (p == null) continue;
      final int cycles = phase.billingCycleCount > 0
          ? phase.billingCycleCount
          : 1;
      trialDays += p.days * cycles;
    }
    return StoreProductTerms(
      period: period,
      trialDays: trialDays > 0 ? trialDays : null,
    );
  }
}
