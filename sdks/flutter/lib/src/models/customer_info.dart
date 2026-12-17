import 'dart:convert';

import '../signing/response_verifier.dart';
import 'json.dart';

/// Satın almanın yapıldığı mağaza.
enum Store {
  /// Apple App Store.
  apple,

  /// Google Play.
  google,

  /// Amazon Appstore (sözleşme 3.12); yalnız Android uygulamalarında satın
  /// alınır.
  amazon,

  /// Stripe (web ödemesi, sözleşme 3.11).
  stripe,

  /// Paddle (web ödemesi).
  paddle,

  /// iyzico (web ödemesi).
  iyzico,

  /// Monaryo Test Store (sözleşme 3.9); her zaman sandbox.
  test,

  /// SDK'nın bu sürümünün tanımadığı bir değer.
  unknown;

  /// Sözleşmedeki mağaza adından çözer; tanınmayan değer [unknown] olur.
  static Store parse(String? value) => switch (value) {
    'apple' => Store.apple,
    'google' => Store.google,
    'amazon' => Store.amazon,
    'stripe' => Store.stripe,
    'paddle' => Store.paddle,
    'iyzico' => Store.iyzico,
    'test' => Store.test,
    _ => Store.unknown,
  };

  static Store _parse(String? value) => parse(value);

  /// İşlem bir web ödeme sağlayıcısından mı geldi.
  bool get isWeb =>
      this == Store.stripe || this == Store.paddle || this == Store.iyzico;
}

/// Abonelik döneminin türü.
enum PeriodType {
  /// Normal ücretli dönem.
  normal,

  /// Ücretsiz deneme.
  trial,

  /// Tanıtım fiyatlı dönem.
  intro,

  /// SDK'nın bu sürümünün tanımadığı bir değer.
  unknown;

  static PeriodType _parse(String? value) => switch (value) {
    'normal' => PeriodType.normal,
    'trial' => PeriodType.trial,
    'intro' => PeriodType.intro,
    _ => PeriodType.unknown,
  };
}

/// Aboneliğin mağazadaki durumu.
enum SubscriptionStatus {
  /// Etkin.
  active,

  /// Ödeme sorunu var ama ek süre içinde; hak etkin kalır.
  inGracePeriod,

  /// Mağaza ödemeyi yeniden deniyor.
  inBillingRetry,

  /// Duraklatılmış (Google Play).
  paused,

  /// Süresi dolmuş.
  expired,

  /// İade ya da iptal nedeniyle geri alınmış.
  revoked,

  /// SDK'nın bu sürümünün tanımadığı bir değer.
  unknown;

  static SubscriptionStatus _parse(String? value) => switch (value) {
    'active' => SubscriptionStatus.active,
    'in_grace_period' => SubscriptionStatus.inGracePeriod,
    'in_billing_retry' => SubscriptionStatus.inBillingRetry,
    'paused' => SubscriptionStatus.paused,
    'expired' => SubscriptionStatus.expired,
    'revoked' => SubscriptionStatus.revoked,
    _ => SubscriptionStatus.unknown,
  };
}

/// Abonenin tek bir hakkı (entitlement).
class EntitlementInfo {
  /// Yeni bir [EntitlementInfo] oluşturur.
  const EntitlementInfo({
    required this.identifier,
    required this.isActive,
    required this.productId,
    required this.store,
    required this.periodType,
    required this.purchasedAt,
    required this.expiresAt,
    required this.willRenew,
    required this.isSandbox,
    required this.billingIssueDetectedAt,
    required this.unsubscribeDetectedAt,
    this.isProvisional = false,
  });

  /// JSON'dan çözer.
  factory EntitlementInfo.fromJson(Map<String, dynamic> json) {
    return EntitlementInfo(
      identifier: Json.string(json, 'identifier'),
      isActive: Json.boolean(json, 'isActive'),
      productId: Json.string(json, 'productId'),
      store: Store._parse(Json.stringOrNull(json, 'store')),
      periodType: PeriodType._parse(Json.stringOrNull(json, 'periodType')),
      purchasedAt: Json.dateOrNull(json, 'purchasedAt'),
      expiresAt: Json.dateOrNull(json, 'expiresAt'),
      willRenew: Json.boolean(json, 'willRenew'),
      isSandbox: Json.boolean(json, 'isSandbox'),
      billingIssueDetectedAt: Json.dateOrNull(json, 'billingIssueDetectedAt'),
      unsubscribeDetectedAt: Json.dateOrNull(json, 'unsubscribeDetectedAt'),
      isProvisional: json['isProvisional'] == true,
    );
  }

  /// Hak kimliği (ör. `premium`).
  final String identifier;

  /// Hak şu anda etkin mi.
  final bool isActive;

  /// Hakkı açan son ürünün kimliği.
  final String productId;

  /// Satın almanın yapıldığı mağaza.
  final Store store;

  /// Dönem türü.
  final PeriodType periodType;

  /// Satın alma zamanı (UTC).
  final DateTime? purchasedAt;

  /// Bitiş zamanı (UTC); tek seferlik ürünlerde `null`.
  final DateTime? expiresAt;

  /// Abonelik yenilenecek mi.
  final bool willRenew;

  /// Sandbox işlemi mi.
  final bool isSandbox;

  /// Ödeme sorununun tespit edildiği zaman.
  final DateTime? billingIssueDetectedAt;

  /// Aboneliğin iptal edildiğinin tespit edildiği zaman.
  final DateTime? unsubscribeDetectedAt;

  /// `true` ise satın almayı yalnız cihazdaki mağaza doğruladı, Monaryo
  /// sunucusu henüz onaylamadı (sözleşme 7.7). Erişim geçicidir ve en geç
  /// [expiresAt] anında biter; sunucuya ulaşılınca yerini sunucunun yanıtı alır.
  final bool isProvisional;
}

/// Abonenin bir abonelik kaydı.
class SubscriptionInfo {
  /// Yeni bir [SubscriptionInfo] oluşturur.
  const SubscriptionInfo({
    required this.productId,
    required this.store,
    required this.status,
    required this.periodType,
    required this.purchasedAt,
    required this.originalPurchasedAt,
    required this.expiresAt,
    required this.willRenew,
    required this.isSandbox,
    required this.priceMicros,
    required this.currency,
  });

  /// JSON'dan çözer.
  factory SubscriptionInfo.fromJson(Map<String, dynamic> json) {
    return SubscriptionInfo(
      productId: Json.string(json, 'productId'),
      store: Store._parse(Json.stringOrNull(json, 'store')),
      status: SubscriptionStatus._parse(Json.stringOrNull(json, 'status')),
      periodType: PeriodType._parse(Json.stringOrNull(json, 'periodType')),
      purchasedAt: Json.dateOrNull(json, 'purchasedAt'),
      originalPurchasedAt: Json.dateOrNull(json, 'originalPurchasedAt'),
      expiresAt: Json.dateOrNull(json, 'expiresAt'),
      willRenew: Json.boolean(json, 'willRenew'),
      isSandbox: Json.boolean(json, 'isSandbox'),
      priceMicros: Json.intOrNull(json, 'priceMicros'),
      currency: Json.stringOrNull(json, 'currency'),
    );
  }

  /// Ürün kimliği.
  final String productId;

  /// Mağaza.
  final Store store;

  /// Abonelik durumu.
  final SubscriptionStatus status;

  /// Dönem türü.
  final PeriodType periodType;

  /// Son satın alma/yenileme zamanı.
  final DateTime? purchasedAt;

  /// İlk satın alma zamanı.
  final DateTime? originalPurchasedAt;

  /// Bitiş zamanı.
  final DateTime? expiresAt;

  /// Yenilenecek mi.
  final bool willRenew;

  /// Sandbox işlemi mi.
  final bool isSandbox;

  /// Fiyat (birim × 1.000.000).
  final int? priceMicros;

  /// ISO 4217 para birimi.
  final String? currency;
}

/// Abonelik dışı (tek seferlik) bir satın alma.
class NonSubscriptionTransaction {
  /// Yeni bir [NonSubscriptionTransaction] oluşturur.
  const NonSubscriptionTransaction({
    required this.productId,
    required this.store,
    required this.purchasedAt,
    required this.transactionId,
    required this.isSandbox,
  });

  /// JSON'dan çözer.
  factory NonSubscriptionTransaction.fromJson(Map<String, dynamic> json) {
    return NonSubscriptionTransaction(
      productId: Json.string(json, 'productId'),
      store: Store._parse(Json.stringOrNull(json, 'store')),
      purchasedAt: Json.dateOrNull(json, 'purchasedAt'),
      transactionId: Json.stringOrNull(json, 'transactionId'),
      isSandbox: Json.boolean(json, 'isSandbox'),
    );
  }

  /// Ürün kimliği.
  final String productId;

  /// Mağaza.
  final Store store;

  /// Satın alma zamanı.
  final DateTime? purchasedAt;

  /// Mağaza işlem kimliği.
  final String? transactionId;

  /// Sandbox işlemi mi.
  final bool isSandbox;
}

/// Abonenin güncel hakları ve satın almaları.
class CustomerInfo {
  /// Yeni bir [CustomerInfo] oluşturur.
  const CustomerInfo({
    required this.appUserId,
    required this.originalAppUserId,
    required this.firstSeenAt,
    required this.requestedAt,
    required this.managementUrl,
    required this.entitlements,
    required this.subscriptions,
    required this.nonSubscriptions,
    required this.rawSubscriber,
    this.verification = VerificationResult.notRequested,
  });

  /// `{ "subscriber": … }` yanıtındaki `subscriber` nesnesinden çözer.
  ///
  /// [verification], yanıtın imza doğrulama sonucudur (sözleşme 3.7).
  factory CustomerInfo.fromSubscriberJson(
    Map<String, dynamic> json, {
    VerificationResult verification = VerificationResult.notRequested,
  }) {
    final Map<String, dynamic> entitlementsJson =
        Json.objectOrNull(json, 'entitlements') ?? const <String, dynamic>{};
    final Map<String, EntitlementInfo> entitlements =
        <String, EntitlementInfo>{};
    for (final String key in entitlementsJson.keys) {
      entitlements[key] = EntitlementInfo.fromJson(
        Json.object(entitlementsJson, key),
      );
    }
    return CustomerInfo(
      appUserId: Json.string(json, 'appUserId'),
      originalAppUserId:
          Json.stringOrNull(json, 'originalAppUserId') ??
          Json.string(json, 'appUserId'),
      firstSeenAt: Json.dateOrNull(json, 'firstSeenAt'),
      requestedAt: Json.dateOrNull(json, 'requestedAt'),
      managementUrl: Json.stringOrNull(json, 'managementUrl'),
      entitlements: Map<String, EntitlementInfo>.unmodifiable(entitlements),
      subscriptions: List<SubscriptionInfo>.unmodifiable(
        Json.objectList(json, 'subscriptions').map(SubscriptionInfo.fromJson),
      ),
      nonSubscriptions: List<NonSubscriptionTransaction>.unmodifiable(
        Json.objectList(
          json,
          'nonSubscriptions',
        ).map(NonSubscriptionTransaction.fromJson),
      ),
      rawSubscriber: Map<String, dynamic>.unmodifiable(json),
      verification: verification,
    );
  }

  /// Tam yanıt gövdesinden (`{ "subscriber": … }`) çözer.
  factory CustomerInfo.fromResponseJson(
    Map<String, dynamic> json, {
    VerificationResult verification = VerificationResult.notRequested,
  }) => CustomerInfo.fromSubscriberJson(
    Json.object(json, 'subscriber'),
    verification: verification,
  );

  /// Geçerli kullanıcı kimliği.
  final String appUserId;

  /// İlk kullanıcı kimliği (genellikle anonim kimlik).
  final String originalAppUserId;

  /// Abonenin ilk görüldüğü zaman.
  final DateTime? firstSeenAt;

  /// Sunucunun yanıtı ürettiği zaman.
  final DateTime? requestedAt;

  /// Aboneliği yönetme sayfasının adresi.
  final String? managementUrl;

  /// Uygulamada tanımlı ve en az bir kez açılmış tüm haklar.
  final Map<String, EntitlementInfo> entitlements;

  /// Abonelik kayıtları.
  final List<SubscriptionInfo> subscriptions;

  /// Tek seferlik satın almalar.
  final List<NonSubscriptionTransaction> nonSubscriptions;

  /// Sunucudan gelen ham `subscriber` nesnesi (önbellek için saklanır).
  final Map<String, dynamic> rawSubscriber;

  /// Yanıtın imza doğrulama sonucu (sözleşme 3.7). Önbellekten dönen değer,
  /// kaydedildiği andaki sonucu taşır; eski önbellek kayıtlarında
  /// [VerificationResult.notRequested] olur.
  final VerificationResult verification;

  /// Yalnız etkin haklar.
  Map<String, EntitlementInfo> get activeEntitlements =>
      Map<String, EntitlementInfo>.fromEntries(
        entitlements.entries.where(
          (MapEntry<String, EntitlementInfo> e) => e.value.isActive,
        ),
      );

  /// Etkin haklardan en az biri geçici mi: mağaza cihazda doğruladı, sunucu
  /// henüz onaylamadı (sözleşme 7.7)?
  bool get hasProvisionalEntitlements => entitlements.values.any(
    (EntitlementInfo e) => e.isActive && e.isProvisional,
  );

  /// [identifier] hakkı etkinse `true` döner.
  bool isEntitled(String identifier) =>
      entitlements[identifier]?.isActive ?? false;

  /// İçerik karşılaştırması için `requestedAt` dışındaki alanların ve
  /// doğrulama sonucunun özeti.
  String get contentFingerprint {
    final Map<String, dynamic> copy = Map<String, dynamic>.of(rawSubscriber)
      ..remove('requestedAt');
    return '${verification.name}|${jsonEncode(copy)}';
  }
}
